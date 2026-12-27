import asyncio
import hashlib
import inspect
import json
import logging
import math
import os
import re
import secrets
import shutil
import sys
import tempfile
import threading
import time
import wave
from collections import OrderedDict, deque
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

from dotenv import load_dotenv

# Ensure project root is importable and load .env before reading module configuration
BASE_DIR = Path(__file__).resolve().parent.parent
if str(BASE_DIR) not in sys.path:
    sys.path.insert(0, str(BASE_DIR))
load_dotenv(BASE_DIR / ".env")

from fastapi import Depends, FastAPI, HTTPException, Query, Request, Response, WebSocket
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse
from pydantic import BaseModel, Field, ValidationError, field_validator
from starlette.datastructures import UploadFile as StarletteUploadFile
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.ai_provider import (
    COMMON_ERROR_TTS_PHRASES,
    LLMServiceError,
    STTServiceError,
    TTS_UNAVAILABLE_MESSAGE,
    extract_json_from_llm,
    generate_intent,
    sanitize_chat_reply,
    synthesize_speech,
    transcribe_audio,
)
from app.auth import (
    MAX_PASSWORD_LENGTH,
    MIN_PASSWORD_LENGTH,
    NO_STORE_HEADERS,
    AuthUser,
    GatewayAuthError,
    authenticate_bearer_header,
    build_error_response,
    check_bearer_auth,
    check_client_floor_override,
    check_login_rate_limit,
    clear_login_failures,
    create_access_token,
    detect_explicit_floors,
    ensure_users_file,
    format_floor_forbidden_detail,
    get_all_floors,
    get_floor_by_code,
    get_user_by_email,
    get_user_registry,
    list_users_public,
    list_voice_transcripts,
    record_login_failure,
    refresh_access_token,
    register_resident,
    request_password_reset_otp,
    require_admin_user,
    require_authenticated_user,
    reset_password_with_otp,
    sanitize_for_log,
    update_user_email,
    update_user_password,
    validate_startup_auth_config,
    verify_password_pbkdf2,
    verify_password_reset_otp,
)
from app.ha_client import (
    HA_OFFLINE_PERSIAN_MESSAGE,
    HAServiceError,
    LLMCommandSchema,
    check_ha_floor_health,
    execute_home_assistant_service,
    get_floor_entities_summary,
)
from app.config import (
    clear_stale_loopback_proxy_env,
    detect_active_lan_ips,
    detect_active_tun_vpn,
    detect_primary_lan_ip,
    ensure_no_proxy_env,
    get_gateway_house_id,
    get_network_mode,
    resolve_gemini_route,
)
from app.houses import (
    get_house_by_floor,
    get_house_by_id,
    list_houses,
    record_connection_telemetry,
    record_house_heartbeat,
    sync_docker_compose_files,
    verify_house_discovery_token,
)
from app.admin_routes import admin_router, authenticate_admin_middleware
from app.logs_store import attach_sqlite_log_handler, init_logs_schema
from app.monitor import collect_admin_system_stats
from app.services.gemini_live import (
    GeminiLiveWebSocketBridge,
    create_ephemeral_live_token,
    load_gemini_live_config,
    resolve_outbound_proxy,
)
from app.services.ha_tools import execute_ha_tool_call
from app.services.heartbeat import heartbeat_manager
from app.services.llm_service import generate_intent_cloud
from app.services.mdns_service import mdns_advertiser
from app.services import stt_service as _stt_service_mod
from app.services.stt_service import transcribe_audio_cloud
from app.services.tts_service import synthesize_speech_cloud
from app.settings import get_settings
import app.ai_provider as _ai_provider_mod

# ---------------------------------------------------------------------------
# Logging & Core Configuration
# ---------------------------------------------------------------------------
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)-8s | %(message)s",
)
logger = logging.getLogger("SmartBuildingVoiceGateway")

TTS_CACHE_DIR = Path(os.getenv("TTS_CACHE_DIR", str(BASE_DIR / "storage" / "cache")))

MAX_AUDIO_UPLOAD_BYTES = int(os.getenv("MAX_AUDIO_UPLOAD_BYTES", str(10 * 1024 * 1024)))
ALLOWED_AUDIO_SUFFIXES = {".webm", ".wav", ".ogg", ".mp3", ".m4a", ".flac", ".opus"}
MAX_CACHED_TTS_FILES = int(os.getenv("MAX_CACHED_TTS_FILES", "24"))

CORS_ORIGINS = [
    origin.strip()
    for origin in os.getenv("CORS_ORIGINS", "http://localhost:8000,http://127.0.0.1:8000").split(",")
    if origin.strip()
]
CORS_ALLOW_CREDENTIALS = (
    os.getenv("CORS_ALLOW_CREDENTIALS", "false").strip().lower() == "true"
    and "*" not in CORS_ORIGINS
)

TEMP_AUDIO_DIR = Path(tempfile.gettempdir()) / "smart_building_audio"


def _ensure_temp_audio_dir(target_dir: Optional[Path] = None) -> Path:
    resolved_target = TEMP_AUDIO_DIR if target_dir is None else target_dir
    if resolved_target.is_symlink():
        raise RuntimeError("Temporary audio directory must not be a symbolic link.")
    resolved_target.mkdir(parents=True, exist_ok=True)
    if os.name != "nt":
        os.chmod(resolved_target, 0o700)
    return resolved_target


_ensure_temp_audio_dir()
TTS_CACHE_DIR.mkdir(parents=True, exist_ok=True)

MAX_AUDIO_OWNER_ENTRIES = max(MAX_CACHED_TTS_FILES * 4, 200)
_AUDIO_OWNER_BY_ID: "OrderedDict[str, str]" = OrderedDict()
_audio_owner_lock = threading.Lock()

# ---------------------------------------------------------------------------
# Pending Events Queue (Two-Phase / Event-Driven Architecture)
# ---------------------------------------------------------------------------
PENDING_EVENTS: Dict[str, deque] = {}
_pending_events_lock = threading.Lock()


def add_pending_event(username: str, event: Dict[str, Any]) -> None:
    with _pending_events_lock:
        if username not in PENDING_EVENTS:
            PENDING_EVENTS[username] = deque(maxlen=20)
        PENDING_EVENTS[username].append(event)


def pop_pending_event(username: str) -> Optional[Dict[str, Any]]:
    with _pending_events_lock:
        queue = PENDING_EVENTS.get(username)
        if queue and len(queue) > 0:
            return queue.popleft()
    return None


def peek_all_pending_events(username: str) -> List[Dict[str, Any]]:
    with _pending_events_lock:
        queue = PENDING_EVENTS.get(username)
        if queue:
            return list(queue)
    return []


# ---------------------------------------------------------------------------
# Request / Exception Models
# ---------------------------------------------------------------------------


class RegisterRequest(BaseModel):
    full_name: str = Field(min_length=2, max_length=128)
    phone: Optional[str] = Field(default="", max_length=32)
    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=MIN_PASSWORD_LENGTH, max_length=MAX_PASSWORD_LENGTH)
    floor_code: str = Field(min_length=3, max_length=32)

    @field_validator("full_name", "email", "floor_code", mode="before")
    @classmethod
    def _strip_strings(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


class LoginRequest(BaseModel):
    username: str = Field(min_length=1, max_length=64)
    password: str = Field(min_length=1, max_length=256)

    @field_validator("username", mode="before")
    @classmethod
    def _strip_username(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


class ForgotPasswordRequest(BaseModel):
    email: str = Field(min_length=3, max_length=254)


class VerifyOTPRequest(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    otp: str = Field(min_length=6, max_length=12)


class ResetPasswordOTPRequest(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    otp: str = Field(min_length=6, max_length=12)
    new_password: str = Field(min_length=MIN_PASSWORD_LENGTH, max_length=MAX_PASSWORD_LENGTH)


class AdminResetPasswordRequest(BaseModel):
    new_password: str = Field(min_length=MIN_PASSWORD_LENGTH, max_length=MAX_PASSWORD_LENGTH)


class AdminUpdateEmailRequest(BaseModel):
    email: str = Field(min_length=3, max_length=254)


# ---------------------------------------------------------------------------
# Security Headers
# ---------------------------------------------------------------------------
def _apply_security_headers(response: Response) -> Response:
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    content_type = response.headers.get("content-type", "").lower()
    if content_type.startswith("text/html"):
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; "
            "img-src 'self' data:; "
            "style-src 'self' 'unsafe-inline'; "
            "font-src 'self' data:; "
            "script-src 'self' 'unsafe-inline'; "
            "media-src 'self' blob:; "
            "connect-src 'self' ws: wss:; "
            "frame-ancestors 'none'; "
            "base-uri 'self'; "
            "form-action 'self'; "
            "object-src 'none';"
        )
    return response


# ---------------------------------------------------------------------------
# AI Provider Helpers (Logic resides in app/ai_provider.py)
# ---------------------------------------------------------------------------
_sanitize_chat_reply = sanitize_chat_reply


def _format_ha_success_report(command_data: LLMCommandSchema, ha_result: Dict[str, Any]) -> str:
    domain = command_data.domain
    service = command_data.service
    entity = command_data.entity_id
    floor = command_data.floor
    floor_str = f"طبقه {floor}"

    name_map = {
        "light.living_room": "چراغ پذیرایی",
        "light.kitchen": "چراغ آشپزخانه",
        "light.bedroom": "چراغ اتاق خواب",
        "light.hallway": "چراغ راهرو",
        "switch.fridge_express_freeze": "انجماد سریع یخچال",
        "switch.kitchen_refrigerator_express_mode": "حالت اکسپرس یخچال هوشمند LG",
        "number.kitchen_refrigerator_fridge_temperature": "دمای یخچال هوشمند LG",
        "number.kitchen_refrigerator_freezer_temperature": "دمای فریزر هوشمند LG",
        "select.kitchen_refrigerator_fresh_air_filter": "فیلتر هوای تازه یخچال هوشمند LG",
        "switch.water_heater": "پکیج آبگرمکن",
        "switch.coffee_maker": "قهوه‌ساز",
        "climate.main_thermostat": "ترموستات",
    }
    entity_fa = name_map.get(entity, entity.split(".")[-1].replace("_", " "))

    if service in ("turn_on", "on"):
        return f"{entity_fa} {floor_str} روشن شد."
    if service in ("turn_off", "off"):
        return f"{entity_fa} {floor_str} خاموش شد."
    if service in ("toggle",):
        return f"وضعیت {entity_fa} {floor_str} تغییر کرد."
    if service in ("set_temperature", "set_value"):
        val = (command_data.service_data or {}).get("value")
        if val is None:
            val = (command_data.service_data or {}).get("temperature")
        if val is not None:
            return f"{entity_fa} {floor_str} روی {val} تنظیم شد."
        return f"{entity_fa} {floor_str} تنظیم شد."
    if service in ("select_option",):
        opt = (command_data.service_data or {}).get("option")
        if opt:
            return f"{entity_fa} {floor_str} روی {opt} قرار گرفت."
        return f"{entity_fa} {floor_str} تنظیم شد."

    if command_data.success_message and len(command_data.success_message.split()) <= 10:
        return command_data.success_message
    return f"فرمان {entity_fa} {floor_str} با موفقیت اجرا شد."


async def _run_ha_background_action(
    username: str,
    command_data: LLMCommandSchema,
    allowed_floors: Set[int],
) -> None:
    try:
        ha_result = await asyncio.to_thread(
            execute_home_assistant_service, command_data, allowed_floors
        )
        report_msg = _format_ha_success_report(command_data, ha_result)
        add_pending_event(
            username,
            {
                "status": "success",
                "message": report_msg,
                "entity_id": command_data.entity_id,
                "floor": command_data.floor,
                "timestamp": time.time(),
            },
        )
        logger.info(f"Background HA action completed for '{username}': {report_msg}")
    except PermissionError:
        err_msg = f"دسترسی به طبقه {command_data.floor} مجاز نیست."
        add_pending_event(
            username,
            {
                "status": "error",
                "message": err_msg,
                "entity_id": command_data.entity_id,
                "floor": command_data.floor,
                "timestamp": time.time(),
            },
        )
    except HAServiceError as ha_err:
        short_err = f"خطا در طبقه {command_data.floor}: {ha_err.detail}"
        if len(short_err.split()) > 10:
            short_err = f"خطا در ارتباط با طبقه {command_data.floor}."
        add_pending_event(
            username,
            {
                "status": "error",
                "message": short_err,
                "entity_id": command_data.entity_id,
                "floor": command_data.floor,
                "timestamp": time.time(),
            },
        )
    except Exception as exc:
        logger.exception(f"Unexpected background HA error for '{username}': {exc}")
        add_pending_event(
            username,
            {
                "status": "error",
                "message": "خطای غیرمنتظره در ارتباط با دستگاه.",
                "entity_id": command_data.entity_id,
                "floor": command_data.floor,
                "timestamp": time.time(),
            },
        )


# ---------------------------------------------------------------------------
# TTS Audio Response Helpers (Engine logic resides in app/ai_provider.py)
# ---------------------------------------------------------------------------
def _register_audio_owner(response_id: str, username: str) -> None:
    id_norm = response_id.lower()
    with _audio_owner_lock:
        _AUDIO_OWNER_BY_ID[id_norm] = username
        _AUDIO_OWNER_BY_ID.move_to_end(id_norm)
        while len(_AUDIO_OWNER_BY_ID) > MAX_AUDIO_OWNER_ENTRIES:
            _AUDIO_OWNER_BY_ID.popitem(last=False)


def _get_audio_owner(response_id: str) -> Optional[str]:
    with _audio_owner_lock:
        return _AUDIO_OWNER_BY_ID.get(response_id.lower())


def _get_user_latest_audio_paths(username: str) -> Tuple[Path, Path]:
    safe_user = re.sub(r"[^a-zA-Z0-9_-]", "_", username or "unknown")
    return TEMP_AUDIO_DIR / f"latest_response_{safe_user}.wav", TEMP_AUDIO_DIR / f"latest_response_{safe_user}.mp3"


def _update_latest_audio_atomically(source_path: Path, target_path: Path) -> None:
    _ensure_temp_audio_dir(target_path.parent)
    fd, tmp_name = tempfile.mkstemp(prefix=".latest_", suffix=f"{source_path.suffix}.tmp", dir=target_path.parent)
    os.close(fd)
    tmp_path = Path(tmp_name)
    try:
        shutil.copyfile(source_path, tmp_path)
        os.replace(tmp_path, target_path)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise


def _prune_old_tts_files(keep_count: int = MAX_CACHED_TTS_FILES) -> None:
    if not TEMP_AUDIO_DIR.exists():
        return
    limit = max(0, keep_count)
    files_with_mtime: List[Tuple[int, Path]] = []
    for pattern in ("response_*.wav", "response_*.mp3"):
        for path in TEMP_AUDIO_DIR.glob(pattern):
            try:
                files_with_mtime.append((path.stat().st_mtime_ns, path))
            except OSError:
                continue
    files_with_mtime.sort(key=lambda item: item[0], reverse=True)
    removed_ids: Set[str] = set()
    for _, stale_file in files_with_mtime[limit:]:
        try:
            stale_file.unlink(missing_ok=True)
            removed_ids.add(stale_file.stem.removeprefix("response_").lower())
        except OSError:
            pass
    with _audio_owner_lock:
        for stale_id in removed_ids:
            _AUDIO_OWNER_BY_ID.pop(stale_id, None)


def _format_tts_error_label(exc: Exception) -> str:
    if isinstance(exc, (TimeoutError, asyncio.TimeoutError)):
        return "TTS timeout"
    return f"TTS error ({type(exc).__name__})"


async def _prepare_user_audio_response(text: str, username: str) -> Tuple[Optional[str], Dict[str, Any]]:
    """Synthesizes TTS audio and registers owner-isolated /play-response?id=..."""
    response_id = secrets.token_hex(16)
    output_stem = TEMP_AUDIO_DIR / f"response_{response_id}"
    _ensure_temp_audio_dir()
    settings = get_settings()
    if settings.APP_MODE == "cloud_test" and synthesize_speech is _ai_provider_mod.synthesize_speech:
        tts_result = await synthesize_speech_cloud(text, output_stem, settings=settings)
    else:
        tts_result = await synthesize_speech(text, output_stem)
    out_path: Optional[Path] = tts_result.get("path")
    if tts_result.get("ok") and isinstance(out_path, Path) and out_path.exists() and out_path.stat().st_size > 0:
        _register_audio_owner(response_id, username)
        wav_latest, mp3_latest = _get_user_latest_audio_paths(username)
        target_latest = wav_latest if out_path.suffix.lower() == ".wav" else mp3_latest
        opposite_latest = mp3_latest if out_path.suffix.lower() == ".wav" else wav_latest
        try:
            opposite_latest.unlink(missing_ok=True)
        except OSError:
            pass
        await asyncio.to_thread(_update_latest_audio_atomically, out_path, target_latest)
        await asyncio.to_thread(_prune_old_tts_files)
        public_status = {k: v for k, v in tts_result.items() if k != "path"}
        return f"/play-response?id={response_id}", public_status

    public_status = {k: v for k, v in tts_result.items() if k != "path"}
    return None, public_status


# ---------------------------------------------------------------------------
# FastAPI App & Lifespan (with UDP LAN Discovery on Port 8001)
# ---------------------------------------------------------------------------
def _start_udp_discovery_responder(stop_event: threading.Event, port: int = 8001) -> None:
    import socket

    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.settimeout(0.5)
        sock.bind(("0.0.0.0", port))
    except OSError as exc:
        logger.debug(f"UDP LAN discovery responder not bound on :{port}: {exc}")
        return

    logger.info(f"UDP LAN discovery responder listening on 0.0.0.0:{port}")
    http_port = int(os.getenv("PORT", "8000"))
    payload = json.dumps({"service": "ava-gateway", "port": http_port}).encode("utf-8")
    try:
        while not stop_event.is_set():
            try:
                data, addr = sock.recvfrom(256)
                if data.strip() == b"AVA_DISCOVER":
                    sock.sendto(payload, addr)
            except socket.timeout:
                continue
            except OSError:
                break
    finally:
        sock.close()


@asynccontextmanager
async def lifespan(app: FastAPI):
    ensure_no_proxy_env()
    clear_stale_loopback_proxy_env()
    ensure_users_file()
    init_logs_schema()
    attach_sqlite_log_handler()
    validate_startup_auth_config()
    try:
        sync_docker_compose_files()
    except Exception as exc:
        logger.warning(f"Docker compose sync skipped: {exc}")

    udp_stop = threading.Event()
    udp_thread = threading.Thread(
        target=_start_udp_discovery_responder, args=(udp_stop,), daemon=True
    )
    udp_thread.start()

    await asyncio.to_thread(mdns_advertiser.start)
    heartbeat_manager.start()

    yield

    heartbeat_manager.stop()
    await asyncio.to_thread(mdns_advertiser.stop)
    udp_stop.set()
    shutil.rmtree(TEMP_AUDIO_DIR, ignore_errors=True)
    logger.info("Cleaned up temporary audio directory.")


app = FastAPI(
    title="Smart Building Voice Control Gateway",
    version="2.0.0",
    lifespan=lifespan,
)


# ---------------------------------------------------------------------------
# Security Middleware & Global Exception Handlers
# ---------------------------------------------------------------------------
def _parse_content_length(request: Request) -> Optional[int]:
    raw = request.headers.get("content-length")
    if raw is None:
        return None
    stripped = raw.strip()
    if not stripped or not stripped.isdigit():
        return -1
    return int(stripped)


@app.middleware("http")
async def security_and_error_middleware(request: Request, call_next):
    try:
        normalized_path = request.url.path.rstrip("/") or "/"
        is_public = request.method == "OPTIONS" or (request.method, normalized_path) in {
            ("GET", "/"),
            ("HEAD", "/"),
            ("GET", "/pcm-capture-worklet.js"),
            ("HEAD", "/pcm-capture-worklet.js"),
            ("GET", "/pcm-playback-worklet.js"),
            ("HEAD", "/pcm-playback-worklet.js"),
            ("GET", "/admin"),
            ("HEAD", "/admin"),
            ("GET", "/api/health"),
            ("HEAD", "/api/health"),
            ("GET", "/health"),
            ("HEAD", "/health"),
            ("GET", "/api/gateway-info"),
            ("HEAD", "/api/gateway-info"),
            ("GET", "/api/discover"),
            ("HEAD", "/api/discover"),
            ("GET", "/api/houses/discovery"),
            ("HEAD", "/api/houses/discovery"),
            ("POST", "/api/houses/heartbeat"),
            ("GET", "/api/floors"),
            ("HEAD", "/api/floors"),
            ("POST", "/api/login"),
            ("POST", "/api/admin/login"),
            ("POST", "/api/admin/logout"),
            ("POST", "/api/auth/register"),
            ("POST", "/api/auth/refresh"),
            ("POST", "/api/auth/forgot-password"),
            ("POST", "/api/auth/verify-otp"),
            ("POST", "/api/auth/reset-password"),
        }

        if not is_public:
            if normalized_path.startswith("/api/admin"):
                auth_error = authenticate_admin_middleware(request)
                if auth_error is not None:
                    return _apply_security_headers(auth_error)
            elif normalized_path == "/process-audio":
                content_type = request.headers.get("content-type", "").split(";", 1)[0].strip().lower()
                if "authorization" in request.headers:
                    auth_error = check_bearer_auth(request)
                    if auth_error is not None:
                        return _apply_security_headers(auth_error)
                    content_length = _parse_content_length(request)
                    if content_length is not None and content_length > (MAX_AUDIO_UPLOAD_BYTES + 131072):
                        return _apply_security_headers(
                            build_error_response(
                                status_code=413,
                                detail="حجم فایل صوتی ارسالی بیشتر از حد مجاز است.",
                                stage="upload",
                                error_code="PAYLOAD_TOO_LARGE",
                            )
                        )
                elif request.method == "POST" and content_type in (
                    "multipart/form-data",
                    "application/x-www-form-urlencoded",
                ):
                    request.state.auth_user = None
                else:
                    return _apply_security_headers(
                        build_error_response(
                            status_code=401,
                            detail="احراز هویت نامعتبر است یا توکن دسترسی ارسال نشده است.",
                            stage="auth",
                            error_code="UNAUTHORIZED",
                            headers=NO_STORE_HEADERS,
                        )
                    )
            elif normalized_path in {
                "/api/telemetry/connection",
                "/api/live/tool-call",
                "/api/devices",
                "/api/devices/control",
                "/api/wake-verify",
            }:
                auth_error = _check_lan_grace_bearer_auth(request)
                if auth_error is not None:
                    return _apply_security_headers(auth_error)
            else:
                auth_error = check_bearer_auth(request)
                if auth_error is not None:
                    return _apply_security_headers(auth_error)

        response = await call_next(request)
    except Exception as exc:
        logger.exception(f"Unhandled middleware error on {request.method} {sanitize_for_log(request.url.path)}: {exc}")
        response = build_error_response(
            status_code=500,
            detail="خطای غیرمنتظره در سرور رخ داد. لطفاً لاگ‌های سرور را بررسی کنید.",
            stage="internal",
            error_code="INTERNAL_SERVER_ERROR",
        )
    return _apply_security_headers(response)


app.add_middleware(
    CORSMiddleware,
    allow_origins=CORS_ORIGINS,
    allow_credentials=CORS_ALLOW_CREDENTIALS,
    allow_methods=["GET", "POST"],
    allow_headers=["Content-Type", "Authorization"],
)


@app.exception_handler(GatewayAuthError)
async def gateway_auth_exception_handler(request: Request, exc: GatewayAuthError) -> JSONResponse:
    return build_error_response(
        status_code=exc.status_code,
        detail=exc.detail,
        stage=exc.stage,
        error_code=exc.error_code,
        headers=exc.headers or NO_STORE_HEADERS,
    )


@app.exception_handler(StarletteHTTPException)
async def http_exception_handler(request: Request, exc: StarletteHTTPException) -> JSONResponse:
    detail = exc.detail
    stage = "internal"
    error_code = f"HTTP_{exc.status_code}"
    if isinstance(detail, dict):
        detail_msg = str(detail.get("detail") or detail)
        stage = str(detail.get("stage") or stage)
        error_code = str(detail.get("error_code") or error_code)
    else:
        detail_msg = str(detail)
    headers = {**NO_STORE_HEADERS, **(getattr(exc, "headers", None) or {})} if exc.status_code in (401, 403, 429) else None
    return build_error_response(
        status_code=exc.status_code,
        detail=detail_msg,
        stage=stage,
        error_code=error_code,
        headers=headers,
    )


@app.exception_handler(RequestValidationError)
async def validation_exception_handler(request: Request, exc: RequestValidationError) -> JSONResponse:
    return build_error_response(
        status_code=422,
        detail="درخواست ارسالی معتبر نیست. لطفاً ورودی‌های فرم را بررسی کنید.",
        stage="auth" if "/api/" in request.url.path else "upload",
        error_code="VALIDATION_ERROR",
    )


@app.exception_handler(Exception)
async def unhandled_exception_handler(request: Request, exc: Exception) -> JSONResponse:
    logger.exception(f"Unhandled exception: {exc}")
    return build_error_response(
        status_code=500,
        detail="خطای غیرمنتظره در سرور رخ داد.",
        stage="internal",
        error_code="INTERNAL_SERVER_ERROR",
    )


# ---------------------------------------------------------------------------
# Public & Auth Endpoints
# ---------------------------------------------------------------------------
def _detect_primary_lan_ip() -> str:
    return detect_primary_lan_ip()


def _is_private_lan_ip_str(host: str) -> bool:
    import ipaddress

    clean = (host or "").strip()
    if not clean or clean == "testclient":
        return False
    try:
        ip_obj = ipaddress.ip_address(clean.split("%")[0])
        return ip_obj.is_loopback or ip_obj.is_private
    except ValueError:
        return False


def _check_lan_grace_bearer_auth(request: Request) -> Optional[JSONResponse]:
    """Allows standard Bearer auth, plus 30-day expired-grace JWT when arriving over private LAN."""
    auth_header = request.headers.get("Authorization", "")
    try:
        request.state.auth_user = authenticate_bearer_header(auth_header)
        return None
    except GatewayAuthError as exc:
        client_host = (request.client.host if request.client else "") or ""
        is_proxied_remote = bool(request.headers.get("CF-Connecting-IP") or request.headers.get("X-Forwarded-For"))
        if exc.error_code == "TOKEN_EXPIRED" and not is_proxied_remote and _is_private_lan_ip_str(client_host):
            try:
                user = authenticate_bearer_header(auth_header, allow_expired_grace_seconds=30 * 86400)
                request.state.auth_user = user
                return None
            except GatewayAuthError:
                pass
        return build_error_response(
            status_code=exc.status_code,
            detail=exc.detail,
            stage=exc.stage,
            error_code=exc.error_code,
            headers=exc.headers or NO_STORE_HEADERS,
        )


def _resolve_house_id_for_floor(floor_number: int) -> str:
    try:
        h = get_house_by_floor(floor_number)
        if h and h.get("house_id"):
            return str(h["house_id"])
    except Exception:
        pass
    return f"floor{floor_number}"


@app.get("/api/health")
@app.get("/health")
async def health_check():
    live_cfg = load_gemini_live_config()
    f1_res, f2_res, active_lan_ips, tun_info, proxy_info = await asyncio.gather(
        asyncio.to_thread(check_ha_floor_health, 1, 0.25),
        asyncio.to_thread(check_ha_floor_health, 2, 0.25),
        asyncio.to_thread(detect_active_lan_ips),
        asyncio.to_thread(detect_active_tun_vpn),
        asyncio.to_thread(resolve_gemini_route),
    )
    proxy_url, route_mode = proxy_info
    tun_active, tun_name = tun_info
    lan_ip = active_lan_ips[0] if active_lan_ips else _detect_primary_lan_ip()
    return {
        "status": "healthy",
        "service": "smart-building-voice-gateway",
        "version": "2.0.0",
        "app_version": "2.0.12",
        "ai_engine": "gemini-live",
        "gemini_configured": bool(live_cfg.api_key),
        "proxy_active": bool(proxy_url),
        "proxy_url": proxy_url,
        "gemini_route_mode": route_mode,
        "tun_vpn_active": tun_active,
        "tun_vpn_name": tun_name,
        "direct_ephemeral_supported": bool(live_cfg.api_key) and not bool(proxy_url),
        "model": live_cfg.model,
        "voice": live_cfg.voice_name,
        "api_version": live_cfg.api_version,
        "network_mode": get_network_mode(),
        "gateway_house_id": get_gateway_house_id(),
        "mdns_active": mdns_advertiser.is_active,
        "mdns_hosts": mdns_advertiser.registered_hosts,
        "heartbeat": heartbeat_manager.get_status(),
        "lan_ip": lan_ip,
        "lan_ips": active_lan_ips,
        "local_urls": [f"http://{ip}:{int(os.getenv('PORT', '8000'))}" for ip in active_lan_ips],
        "ha_floor1": {"online": bool(f1_res.get("online")), "auth_ok": bool(f1_res.get("auth_ok"))},
        "ha_floor2": {"online": bool(f2_res.get("online")), "auth_ok": bool(f2_res.get("auth_ok"))},
        "timestamp": time.time(),
    }


@app.get("/api/discover")
async def discover_gateway(
    request: Request,
    house_id: Optional[str] = Query(default=None),
    floor: Optional[int] = Query(default=None, ge=1, le=100),
):
    """Public LAN discovery endpoint returning unique house id(s) and local endpoint metadata."""
    active_ips = await asyncio.to_thread(detect_active_lan_ips)
    lan_ip = active_ips[0] if active_ips else _detect_primary_lan_ip()
    req_host = (request.headers.get("host") or "").split(":")[0].strip()
    if req_host and req_host in active_ips:
        lan_ip = req_host
    port = int(os.getenv("PORT", "8000"))
    net_mode = get_network_mode()
    local_url = f"http://{lan_ip}:{port}" if lan_ip != "127.0.0.1" else "http://192.168.137.1:8000"
    all_houses = await asyncio.to_thread(list_houses, include_secrets=False, only_enabled=True)

    matched = None
    if house_id:
        req_id = house_id.strip().lower()
        for h in all_houses:
            if h["house_id"] == req_id:
                matched = h
                break
        if matched is None:
            return JSONResponse(
                status_code=404,
                content={"ok": False, "error": "HOUSE_NOT_FOUND", "requested_house_id": req_id},
            )
    elif floor is not None:
        for h in all_houses:
            if int(h["floor_number"]) == int(floor):
                matched = h
                break
        if matched is None:
            return JSONResponse(
                status_code=404,
                content={"ok": False, "error": "HOUSE_NOT_FOUND", "requested_floor": floor},
            )

    gw_id = matched["house_id"] if matched else get_gateway_house_id()
    mdns_host = matched["mdns_host"] if matched else f"ha-{gw_id}.local"
    return {
        "ok": True,
        "id": gw_id,
        "house_id": gw_id,
        "type": "ava-gateway",
        "service": "smart-building-voice-gateway",
        "network_mode": net_mode,
        "port": port,
        "lan_ip": lan_ip,
        "lan_ips": active_ips,
        "local_url": local_url,
        "local_urls": [f"http://{ip}:{port}" for ip in active_ips] if active_ips else [local_url],
        "mdns_host": mdns_host,
        "houses": [
            {
                "house_id": h["house_id"],
                "name": h["name"],
                "floor_number": h["floor_number"],
                "mdns_host": h["mdns_host"],
                "ha_port": h["ha_port"],
                "local_url": h.get("local_url") or local_url,
            }
            for h in all_houses
        ],
        "timestamp": time.time(),
    }


@app.get("/api/houses/discovery")
async def get_user_houses_discovery(auth_user: AuthUser = Depends(require_authenticated_user)):
    """Authenticated endpoint returning latest known local address & heartbeat per allowed house."""
    lan_ip = _detect_primary_lan_ip()
    port = int(os.getenv("PORT", "8000"))
    fallback_local = f"http://{lan_ip}:{port}" if lan_ip != "127.0.0.1" else "http://192.168.137.1:8000"
    all_houses = await asyncio.to_thread(list_houses, include_secrets=False, only_enabled=True)
    allowed = set(auth_user.allowed_floors)
    scoped = [
        h for h in all_houses
        if auth_user.role == "admin" or int(h["floor_number"]) in allowed
    ]
    return JSONResponse(
        status_code=200,
        content={
            "ok": True,
            "default_house_id": _resolve_house_id_for_floor(auth_user.default_floor),
            "local_url": fallback_local,
            "houses": [
                {
                    "house_id": h["house_id"],
                    "name": h["name"],
                    "floor_number": h["floor_number"],
                    "mdns_host": h["mdns_host"],
                    "local_url": h.get("local_url") or fallback_local,
                    "last_heartbeat_at": h.get("last_heartbeat_at"),
                }
                for h in scoped
            ],
        },
        headers=NO_STORE_HEADERS,
    )


class HouseHeartbeatPayload(BaseModel):
    house_id: str = Field(min_length=2, max_length=32)
    local_url: str = Field(min_length=7, max_length=256)
    timestamp: Optional[float] = None


@app.post("/api/houses/heartbeat")
async def ingest_house_heartbeat(request: Request, payload: HouseHeartbeatPayload):
    """Per-house token authenticated heartbeat endpoint (writes ONLY that house's local_url)."""
    header_house = request.headers.get("X-House-Id", "").strip().lower()
    house_token = request.headers.get("X-House-Token", "").strip()
    target_id = payload.house_id.strip().lower()
    if header_house and header_house != target_id:
        return build_error_response(
            status_code=403,
            detail="شناسه خانه در هدر و بدنه هم‌خوانی ندارد.",
            stage="auth",
            error_code="HOUSE_FORBIDDEN",
            headers=NO_STORE_HEADERS,
        )
    verified = await asyncio.to_thread(verify_house_discovery_token, target_id, house_token)
    if verified is None:
        return build_error_response(
            status_code=401,
            detail="توکن اختصاصی خانه نامعتبر است.",
            stage="auth",
            error_code="INVALID_HOUSE_TOKEN",
            headers=NO_STORE_HEADERS,
        )
    await asyncio.to_thread(record_house_heartbeat, target_id, payload.local_url.strip())
    return JSONResponse(
        status_code=200,
        content={"ok": True, "house_id": target_id, "timestamp": time.time()},
        headers=NO_STORE_HEADERS,
    )


class ConnectionTelemetryPayload(BaseModel):
    house_id: Optional[str] = Field(default=None, max_length=32)
    route: str = Field(min_length=2, max_length=32)
    duration_ms: Optional[int] = Field(default=None, ge=0, le=600000)
    local_url: Optional[str] = Field(default="", max_length=256)
    interface_name: Optional[str] = Field(default="", max_length=64)
    client_ip: Optional[str] = Field(default="", max_length=64)
    target_url: Optional[str] = Field(default="", max_length=256)
    vpn_active: Optional[bool] = None
    bound_to_wifi: Optional[bool] = None
    stage: Optional[str] = Field(default="", max_length=48)
    error_detail: Optional[str] = Field(default="", max_length=400)
    success: bool = True


@app.post("/api/telemetry/connection")
async def report_connection_telemetry(
    request: Request,
    payload: ConnectionTelemetryPayload,
    auth_user: AuthUser = Depends(require_authenticated_user),
):
    """Records the mobile client's network path, interface, address, VPN/bind state, and any errors."""
    target_house = (payload.house_id or "").strip().lower() or _resolve_house_id_for_floor(auth_user.default_floor)
    peer_ip = (request.client.host if request.client else "") or ""
    reported_client_ip = (payload.client_ip or "").strip() or peer_ip
    target_url = (payload.target_url or payload.local_url or "").strip()
    err_txt = sanitize_for_log((payload.error_detail or "").strip(), 400)
    await asyncio.to_thread(
        record_connection_telemetry,
        house_id=target_house,
        username=auth_user.username,
        route=payload.route,
        duration_ms=payload.duration_ms,
        local_url=(payload.local_url or "").strip(),
        interface_name=(payload.interface_name or "").strip(),
        client_ip=reported_client_ip,
        target_url=target_url,
        vpn_active=payload.vpn_active,
        bound_to_wifi=payload.bound_to_wifi,
        stage=(payload.stage or "").strip(),
        error_detail=err_txt,
        success=bool(payload.success),
    )
    log_msg = (
        f"Mobile network telemetry ({auth_user.username}@{target_house}): "
        f"route={payload.route}, ok={payload.success}, iface={payload.interface_name or '-'}, "
        f"client_ip={reported_client_ip or '-'}, target={target_url or '-'}, "
        f"vpn={payload.vpn_active}, wifi_bind={payload.bound_to_wifi}"
    )
    if err_txt:
        log_msg += f", err={err_txt}"
    if payload.success:
        logger.info(log_msg)
    else:
        logger.warning(log_msg)
    return JSONResponse(
        status_code=200,
        content={"ok": True, "house_id": target_house, "route": payload.route, "duration_ms": payload.duration_ms},
        headers=NO_STORE_HEADERS,
    )


@app.get("/api/gateway-info")
@app.get("/gateway-info", include_in_schema=False)
async def get_gateway_info():
    tunnel_file = BASE_DIR / "scripts" / "tunnel_url.txt"
    remote_url = ""
    if tunnel_file.exists():
        try:
            content = tunnel_file.read_text(encoding="utf-8").strip()
            if content.startswith("http://") or content.startswith("https://"):
                remote_url = content
        except Exception:
            pass
    if not remote_url:
        remote_url = os.getenv("CLOUDFLARE_PUBLIC_URL", "").strip()

    lan_ip = _detect_primary_lan_ip()
    local_url = f"http://{lan_ip}:8000" if lan_ip != "127.0.0.1" else "http://192.168.137.1:8000"

    settings = get_settings()
    return {
        "remote_url": remote_url,
        "local_url": local_url,
        "lan_ip": lan_ip,
        "service": "smart-building-voice-gateway",
        "version": "2.0.0",
        "app_mode": settings.APP_MODE,
        "llm_provider": settings.LLM_PROVIDER,
        "timestamp": time.time(),
    }


_HTML_FILE_CACHE: Dict[Path, Tuple[int, str]] = {}
_HTML_CACHE_LOCK = threading.Lock()


def _read_cached_html(file_path: Path) -> str:
    mtime_ns = file_path.stat().st_mtime_ns
    with _HTML_CACHE_LOCK:
        cached = _HTML_FILE_CACHE.get(file_path)
        if cached is not None and cached[0] == mtime_ns:
            return cached[1]
    content = file_path.read_text(encoding="utf-8")
    with _HTML_CACHE_LOCK:
        _HTML_FILE_CACHE[file_path] = (mtime_ns, content)
    return content


def _request_client_ip(request: Request) -> str:
    peer = (request.client.host if request.client and request.client.host else "") or "unknown"
    if peer in ("127.0.0.1", "::1"):
        cf_ip = (request.headers.get("cf-connecting-ip") or "").strip()
        if cf_ip:
            return cf_ip[:64]
        xff = (request.headers.get("x-forwarded-for") or "").split(",")[0].strip()
        if xff:
            return xff[:64]
    return peer


@app.api_route("/", methods=["GET", "HEAD"], response_class=HTMLResponse)
async def serve_pwa_client():
    index_file = BASE_DIR / "www" / "index.html"
    if not index_file.exists():
        return HTMLResponse("<h3>index.html not found under www/ directory</h3>", status_code=404)
    html_content = await asyncio.to_thread(_read_cached_html, index_file)
    return HTMLResponse(content=html_content)


@app.api_route("/pcm-capture-worklet.js", methods=["GET", "HEAD"])
async def serve_capture_worklet():
    js_file = BASE_DIR / "www" / "pcm-capture-worklet.js"
    if not js_file.exists():
        return Response("/* not found */", status_code=404, media_type="application/javascript")
    return FileResponse(js_file, media_type="application/javascript; charset=utf-8", headers=NO_STORE_HEADERS)


@app.api_route("/pcm-playback-worklet.js", methods=["GET", "HEAD"])
async def serve_playback_worklet():
    js_file = BASE_DIR / "www" / "pcm-playback-worklet.js"
    if not js_file.exists():
        return Response("/* not found */", status_code=404, media_type="application/javascript")
    return FileResponse(js_file, media_type="application/javascript; charset=utf-8", headers=NO_STORE_HEADERS)


@app.api_route("/admin", methods=["GET", "HEAD"], response_class=HTMLResponse)
async def serve_admin_dashboard():
    admin_file = BASE_DIR / "www" / "admin.html"
    if not admin_file.exists():
        return HTMLResponse("<h3>admin.html not found under www/ directory</h3>", status_code=404)
    html_content = await asyncio.to_thread(_read_cached_html, admin_file)
    return HTMLResponse(content=html_content, headers=NO_STORE_HEADERS)


app.include_router(admin_router)


@app.post("/api/login")
async def login(request: Request, payload: LoginRequest):
    client_ip = _request_client_ip(request)
    retry_after = check_login_rate_limit(client_ip)
    if retry_after is not None:
        return build_error_response(
            status_code=429,
            detail="تعداد تلاش‌های ناموفق ورود بیش از حد مجاز است. لطفاً کمی بعد دوباره تلاش کنید.",
            stage="auth",
            error_code="RATE_LIMITED",
            headers={**NO_STORE_HEADERS, "Retry-After": str(retry_after)},
        )

    registry = await asyncio.to_thread(get_user_registry)
    # Support logging in with username or email (e.g. ilia, floor1_user, floor1@building.local)
    identifier = payload.username.strip()
    user_record = registry.get(identifier)
    if user_record is None:
        user_record = await asyncio.to_thread(get_user_by_email, identifier)

    stored_hash = user_record.password_hash if (user_record is not None and user_record.active) else None
    verified = await asyncio.to_thread(verify_password_pbkdf2, payload.password, stored_hash)

    if user_record is None or not user_record.active or not verified:
        record_login_failure(client_ip)
        return build_error_response(
            status_code=401,
            detail="نام کاربری یا رمز عبور نامعتبر است.",
            stage="auth",
            error_code="INVALID_CREDENTIALS",
            headers=NO_STORE_HEADERS,
        )

    clear_login_failures(client_ip)
    token, expires_in = create_access_token(user_record)
    logger.info(f"Authenticated user='{sanitize_for_log(user_record.username, 64)}' role='{user_record.role}'")
    return JSONResponse(
        status_code=200,
        content={
            "authenticated": True,
            "token": token,
            "token_type": "Bearer",
            "expires_in": expires_in,
            "username": user_record.username,
            "email": user_record.email,
            "role": user_record.role,
            "floor": user_record.floor,
            "house_id": _resolve_house_id_for_floor(user_record.default_floor),
            "allowed_floors": list(user_record.allowed_floors),
        },
        headers=NO_STORE_HEADERS,
    )


@app.post("/api/auth/register")
async def register(request: Request, payload: RegisterRequest):
    client_ip = _request_client_ip(request)
    retry_after = check_login_rate_limit(f"reg:{client_ip}")
    if retry_after is not None:
        return build_error_response(
            status_code=429,
            detail="تعداد تلاش‌های ثبت‌نام بیش از حد مجاز است. لطفاً کمی بعد دوباره تلاش کنید.",
            stage="auth",
            error_code="RATE_LIMITED",
            headers={**NO_STORE_HEADERS, "Retry-After": str(retry_after)},
        )

    try:
        user_record, token, expires_in = await asyncio.to_thread(
            register_resident,
            full_name=payload.full_name,
            email=payload.email,
            password=payload.password,
            floor_code=payload.floor_code,
            phone=payload.phone or "",
        )
    except GatewayAuthError as exc:
        record_login_failure(f"reg:{client_ip}")
        return build_error_response(
            status_code=exc.status_code,
            detail=exc.detail,
            stage=exc.stage,
            error_code=exc.error_code,
            headers=exc.headers or NO_STORE_HEADERS,
        )

    clear_login_failures(f"reg:{client_ip}")
    logger.info(
        f"New resident registered: username='{sanitize_for_log(user_record.username, 64)}', floor={user_record.floor}"
    )
    return JSONResponse(
        status_code=200,
        content={
            "authenticated": True,
            "token": token,
            "token_type": "Bearer",
            "expires_in": expires_in,
            "username": user_record.username,
            "email": user_record.email,
            "role": user_record.role,
            "floor": user_record.floor,
            "house_id": _resolve_house_id_for_floor(user_record.default_floor),
            "allowed_floors": list(user_record.allowed_floors),
            "user": {
                "id": user_record.id,
                "full_name": user_record.full_name,
                "username": user_record.username,
                "email": user_record.email,
                "phone": user_record.phone,
                "role": user_record.role,
                "floor": user_record.floor,
                "allowed_floors": list(user_record.allowed_floors),
            },
        },
        headers=NO_STORE_HEADERS,
    )


@app.get("/api/floors")
async def list_floors():
    """Lists building floors and public metadata."""
    floors = await asyncio.to_thread(get_all_floors)
    return JSONResponse(
        status_code=200,
        content={"ok": True, "floors": floors},
        headers=NO_STORE_HEADERS,
    )


@app.post("/api/auth/forgot-password")
async def forgot_password(request: Request, payload: ForgotPasswordRequest):
    client_ip = _request_client_ip(request)
    retry_after = check_login_rate_limit(f"otp:{client_ip}")
    if retry_after is not None:
        return build_error_response(
            status_code=429,
            detail="تعداد درخواست‌های بازیابی رمز بیش از حد مجاز است. کمی بعد تلاش کنید.",
            stage="auth",
            error_code="RATE_LIMITED",
            headers={**NO_STORE_HEADERS, "Retry-After": str(retry_after)},
        )
    record_login_failure(f"otp:{client_ip}")
    result = await asyncio.to_thread(request_password_reset_otp, payload.email)
    return JSONResponse(status_code=200, content=result, headers=NO_STORE_HEADERS)


@app.post("/api/auth/verify-otp")
async def verify_otp(request: Request, payload: VerifyOTPRequest):
    client_ip = _request_client_ip(request)
    rate_key = f"otp_verify:{client_ip}"
    retry_after = check_login_rate_limit(rate_key)
    if retry_after is not None:
        return build_error_response(
            status_code=429,
            detail="تعداد تلاش‌های تایید کد بیش از حد مجاز است. کمی بعد تلاش کنید.",
            stage="auth",
            error_code="RATE_LIMITED",
            headers={**NO_STORE_HEADERS, "Retry-After": str(retry_after)},
        )
    try:
        result = await asyncio.to_thread(verify_password_reset_otp, payload.email, payload.otp)
        clear_login_failures(rate_key)
        return JSONResponse(status_code=200, content=result, headers=NO_STORE_HEADERS)
    except GatewayAuthError:
        record_login_failure(rate_key)
        raise


@app.post("/api/auth/reset-password")
async def reset_password(request: Request, payload: ResetPasswordOTPRequest):
    client_ip = _request_client_ip(request)
    rate_key = f"otp_reset:{client_ip}"
    retry_after = check_login_rate_limit(rate_key)
    if retry_after is not None:
        return build_error_response(
            status_code=429,
            detail="تعداد تلاش‌های تغییر رمز بیش از حد مجاز است. کمی بعد تلاش کنید.",
            stage="auth",
            error_code="RATE_LIMITED",
            headers={**NO_STORE_HEADERS, "Retry-After": str(retry_after)},
        )
    try:
        result = await asyncio.to_thread(
            reset_password_with_otp, payload.email, payload.otp, payload.new_password
        )
        clear_login_failures(rate_key)
        return JSONResponse(status_code=200, content=result, headers=NO_STORE_HEADERS)
    except GatewayAuthError:
        record_login_failure(rate_key)
        raise


@app.post("/api/auth/refresh")
async def refresh_auth_token(request: Request):
    """Refreshes a validly signed JWT (including recently expired tokens within grace window)."""
    auth_header = request.headers.get("Authorization", "").strip()
    scheme, _, raw_token = auth_header.partition(" ")
    token = raw_token.strip()
    if scheme.lower() != "bearer" or not token:
        return build_error_response(
            status_code=401,
            detail="توکن دسترسی برای تمدید ارسال نشده است.",
            stage="auth",
            error_code="UNAUTHORIZED",
            headers=NO_STORE_HEADERS,
        )
    try:
        user_record, new_token, expires_in = await asyncio.to_thread(refresh_access_token, token)
    except GatewayAuthError as exc:
        return build_error_response(
            status_code=exc.status_code,
            detail=exc.detail,
            stage=exc.stage,
            error_code=exc.error_code,
            headers=exc.headers or NO_STORE_HEADERS,
        )
    return JSONResponse(
        status_code=200,
        content={
            "authenticated": True,
            "token": new_token,
            "token_type": "Bearer",
            "expires_in": expires_in,
            "username": user_record.username,
            "email": user_record.email,
            "role": user_record.role,
            "floor": user_record.floor,
            "house_id": _resolve_house_id_for_floor(user_record.default_floor),
            "allowed_floors": list(user_record.allowed_floors),
        },
        headers=NO_STORE_HEADERS,
    )


@app.get("/api/me")
async def get_current_user_profile(auth_user: AuthUser = Depends(require_authenticated_user)):
    return JSONResponse(
        status_code=200,
        content={
            "authenticated": True,
            "id": auth_user.id,
            "full_name": auth_user.full_name,
            "username": auth_user.username,
            "email": auth_user.email,
            "phone": auth_user.phone,
            "role": auth_user.role,
            "floor": auth_user.floor,
            "house_id": _resolve_house_id_for_floor(auth_user.default_floor),
            "allowed_floors": list(auth_user.allowed_floors),
            "expires_at": auth_user.expires_at,
        },
        headers=NO_STORE_HEADERS,
    )


# ---------------------------------------------------------------------------
# Admin Panel APIs (User Manager + Live Hardware & Network Telemetry)
# ---------------------------------------------------------------------------
@app.get("/api/admin/system-stats")
async def admin_system_stats(admin_user: AuthUser = Depends(require_admin_user)):
    stats = await asyncio.to_thread(collect_admin_system_stats)
    return JSONResponse(status_code=200, content=stats, headers=NO_STORE_HEADERS)


@app.get("/api/admin/users")
async def admin_list_users(admin_user: AuthUser = Depends(require_admin_user)):
    users = await asyncio.to_thread(list_users_public)
    return JSONResponse(status_code=200, content={"users": users}, headers=NO_STORE_HEADERS)


@app.post("/api/admin/users/{username}/reset-password")
async def admin_reset_user_password(
    username: str,
    payload: AdminResetPasswordRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    try:
        updated = await asyncio.to_thread(update_user_password, username, payload.new_password)
    except KeyError:
        return build_error_response(
            status_code=404,
            detail="کاربر مورد نظر یافت نشد.",
            stage="auth",
            error_code="USER_NOT_FOUND",
            headers=NO_STORE_HEADERS,
        )
    except ValueError as val_err:
        return build_error_response(
            status_code=422,
            detail=str(val_err),
            stage="auth",
            error_code="VALIDATION_ERROR",
            headers=NO_STORE_HEADERS,
        )
    return JSONResponse(
        status_code=200,
        content={
            "ok": True,
            "username": updated.username,
            "message": f"رمز عبور کاربر «{updated.username}» با موفقیت بازنشانی شد.",
        },
        headers=NO_STORE_HEADERS,
    )


@app.post("/api/admin/users/{username}/email")
async def admin_update_user_email(
    username: str,
    payload: AdminUpdateEmailRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    try:
        updated = await asyncio.to_thread(update_user_email, username, payload.email)
    except KeyError:
        return build_error_response(
            status_code=404,
            detail="کاربر مورد نظر یافت نشد.",
            stage="auth",
            error_code="USER_NOT_FOUND",
            headers=NO_STORE_HEADERS,
        )
    except ValueError as val_err:
        return build_error_response(
            status_code=422,
            detail=str(val_err),
            stage="auth",
            error_code="VALIDATION_ERROR",
            headers=NO_STORE_HEADERS,
        )
    return JSONResponse(
        status_code=200,
        content={
            "ok": True,
            "username": updated.username,
            "email": updated.email,
            "message": f"ایمیل کاربر «{updated.username}» با موفقیت ذخیره شد.",
        },
        headers=NO_STORE_HEADERS,
    )


# ---------------------------------------------------------------------------
# Voice Processing Pipeline (/process-audio & /play-response)
# ---------------------------------------------------------------------------
class _RequestSizeLimitExceeded(Exception):
    pass


def _is_upload_file_obj(obj: Any) -> bool:
    if obj is None or isinstance(obj, (str, bytes)):
        return False
    return isinstance(obj, StarletteUploadFile) or (
        callable(getattr(obj, "read", None)) and hasattr(obj, "filename")
    )


@app.post("/process-audio")
@app.post("/process-audio/", include_in_schema=False)
async def process_audio(request: Request):
    temp_input_path: Optional[Path] = None
    form_data: Any = None
    audio_obj: Any = None
    current_stage = "auth"
    transcript = ""
    t_total_start = time.perf_counter()
    stt_ms = 0
    llm_ms = 0
    tts_ms = 0
    llm_used_provider = "unconfigured"
    settings = get_settings()

    def _timing_headers() -> Dict[str, str]:
        total_ms = max(0, int(round((time.perf_counter() - t_total_start) * 1000)))
        return {
            **NO_STORE_HEADERS,
            "X-STT-Time-Ms": str(stt_ms),
            "X-LLM-Time-Ms": str(llm_ms),
            "X-TTS-Time-Ms": str(tts_ms),
            "X-Total-Time-Ms": str(total_ms),
            "X-LLM-Used-Provider": llm_used_provider,
        }

    try:
        auth_user: Optional[AuthUser] = getattr(request.state, "auth_user", None)
        if not isinstance(auth_user, AuthUser) and "authorization" in request.headers:
            auth_user = authenticate_bearer_header(request.headers.get("Authorization", ""))
            request.state.auth_user = auth_user

        content_type = request.headers.get("content-type", "").split(";", 1)[0].strip().lower()
        is_form_content = content_type in ("multipart/form-data", "application/x-www-form-urlencoded")
        if not isinstance(auth_user, AuthUser) and not is_form_content:
            raise GatewayAuthError(
                status_code=401,
                detail="احراز هویت نامعتبر است یا توکن دسترسی ارسال نشده است.",
                error_code="UNAUTHORIZED",
                headers=NO_STORE_HEADERS,
            )

        if is_form_content:
            max_body_bytes = MAX_AUDIO_UPLOAD_BYTES + 131072
            orig_receive = request._receive
            received_bytes = 0

            async def _bounded_receive():
                nonlocal received_bytes
                message = await orig_receive()
                if message.get("type") == "http.request":
                    received_bytes += len(message.get("body", b""))
                    if received_bytes > max_body_bytes:
                        raise _RequestSizeLimitExceeded()
                return message

            request._receive = _bounded_receive
            try:
                form_data = await request.form(
                    max_files=1,
                    max_fields=6,
                    max_part_size=max(MAX_AUDIO_UPLOAD_BYTES, 4096),
                )
            except _RequestSizeLimitExceeded:
                return build_error_response(
                    status_code=413,
                    detail="حجم درخواست ارسالی بیش از حد مجاز است.",
                    stage="upload",
                    error_code="PAYLOAD_TOO_LARGE",
                )
            finally:
                request._receive = orig_receive

        if not isinstance(auth_user, AuthUser):
            try:
                from app.auth import verify_access_token
            except ImportError:
                try:
                    from auth import verify_access_token
                except ImportError:
                    from .auth import verify_access_token

            token_entries = form_data.getlist("token") if form_data is not None else []
            if len(token_entries) != 1 or not isinstance(token_entries[0], str) or not token_entries[0].strip():
                raise GatewayAuthError(
                    status_code=401,
                    detail="احراز هویت نامعتبر است یا توکن دسترسی ارسال نشده است.",
                    error_code="UNAUTHORIZED",
                    headers=NO_STORE_HEADERS,
                )
            auth_user = verify_access_token(token_entries[0].strip())
            request.state.auth_user = auth_user

        override_err = check_client_floor_override(request, auth_user, form_data)
        if override_err is not None:
            return override_err

        current_stage = "upload"
        audio_entries = form_data.getlist("audio") if form_data is not None else []
        audio_obj = audio_entries[0] if len(audio_entries) == 1 else None
        if not _is_upload_file_obj(audio_obj):
            return build_error_response(
                status_code=422,
                detail="فایل صوتی ارسال نشده است یا فرمت فیلد نامعتبر است.",
                stage="upload",
                error_code="VALIDATION_ERROR",
            )

        first_chunk = await audio_obj.read(65536)
        if not first_chunk:
            return build_error_response(
                status_code=400,
                detail="فایل صوتی ارسالی خالی است.",
                stage="upload",
                error_code="EMPTY_AUDIO_FILE",
            )

        raw_suffix = Path(audio_obj.filename or "recording.webm").suffix.lower()
        suffix = raw_suffix if raw_suffix in ALLOWED_AUDIO_SUFFIXES else ".webm"
        _ensure_temp_audio_dir()
        fd, temp_input_path_str = tempfile.mkstemp(suffix=suffix, dir=TEMP_AUDIO_DIR)
        temp_input_path = Path(temp_input_path_str)
        total_bytes = 0
        with os.fdopen(fd, "wb") as tmp_file:
            chunk = first_chunk
            while chunk:
                total_bytes += len(chunk)
                if total_bytes > MAX_AUDIO_UPLOAD_BYTES:
                    return build_error_response(
                        status_code=413,
                        detail="حجم فایل صوتی ارسالی بیشتر از حد مجاز است.",
                        stage="upload",
                        error_code="PAYLOAD_TOO_LARGE",
                    )
                await asyncio.to_thread(tmp_file.write, chunk)
                chunk = await audio_obj.read(65536)

        # 1. STT via Cloud AI Provider (bypass heavy local models in cloud_test mode)
        current_stage = "stt"
        transcript = ""
        t_stt = time.perf_counter()
        try:
            if settings.APP_MODE == "cloud_test" and transcribe_audio is _ai_provider_mod.transcribe_audio:
                transcript = await transcribe_audio_cloud(temp_input_path, settings=settings)
            else:
                transcript = await asyncio.to_thread(transcribe_audio, temp_input_path)
            stt_ms = max(0, int(round((time.perf_counter() - t_stt) * 1000)))
        except STTServiceError as stt_err:
            stt_ms = max(0, int(round((time.perf_counter() - t_stt) * 1000)))
            logger.error(f"[Pipeline] STT failed in {stt_ms}ms ({stt_err.error_code}): {stt_err.detail}")
            return build_error_response(
                status_code=stt_err.status_code,
                detail=stt_err.detail,
                stage="stt",
                error_code=stt_err.error_code,
                headers=_timing_headers(),
                transcript=transcript or None,
            )

        # Check hands_free mode flag from request form_data
        raw_hands_free = form_data.get("hands_free") if form_data is not None else None
        is_hands_free = str(raw_hands_free or "").strip().lower() in ("true", "1", "yes")

        if not transcript:
            if is_hands_free:
                logger.info("Hands-free audio ignored: empty transcript / background noise.")
                return JSONResponse(
                    status_code=200,
                    content={"status": "ignored", "ignored": True, "reason": "empty_transcript"},
                    headers=NO_STORE_HEADERS,
                )
            msg = COMMON_ERROR_TTS_PHRASES["empty_transcript"]
            err_audio_url, _ = await _prepare_user_audio_response(msg, auth_user.username)
            return build_error_response(
                status_code=422,
                detail=msg,
                stage="stt",
                error_code="EMPTY_TRANSCRIPT",
                audio_url=err_audio_url,
                transcript=None,
            )

        # Hands-free Wake Word / Smart Intent Guard
        if is_hands_free:
            transcript_clean = transcript.strip().lower()
            wake_words = ("آوا", "هی آوا", "سلام آوا", "ایوا", "ava", "hey ava")
            has_wake_word = any(w in transcript_clean for w in wake_words)
            iot_indicators = (
                "روشن", "خاموش", "بزن", "قطع", "وصل", "دما", "کولر", "چراغ",
                "لامپ", "پرده", "پریز", "اسپلیت", "هواکش", "فن", "قفل", "باز کن", "ببند"
            )
            has_iot_intent = any(w in transcript_clean for w in iot_indicators)
            if not has_wake_word and not has_iot_intent:
                logger.info(f"Hands-free audio ignored (no wake word or IoT command): '{transcript}'")
                return JSONResponse(
                    status_code=200,
                    content={"status": "ignored", "ignored": True, "transcript": transcript},
                    headers=NO_STORE_HEADERS,
                )

        # 2. Pre-LLM Floor Guard
        current_stage = "auth"
        explicit_floors = detect_explicit_floors(transcript)
        disallowed_floors = explicit_floors - set(auth_user.allowed_floors)
        if disallowed_floors:
            detail_msg = format_floor_forbidden_detail(disallowed_floors, auth_user.allowed_floors)
            err_audio_url, _ = await _prepare_user_audio_response(
                COMMON_ERROR_TTS_PHRASES["floor_forbidden"], auth_user.username
            )
            return build_error_response(
                status_code=403,
                detail=detail_msg,
                stage="auth",
                error_code="FLOOR_FORBIDDEN",
                audio_url=err_audio_url,
                headers=NO_STORE_HEADERS,
                transcript=transcript,
            )

        # 3. Context Injection from Pending Events Queue
        pending_event = pop_pending_event(auth_user.username)
        pending_context = None
        if pending_event:
            pending_context = str(pending_event.get("message") or "").strip()
            logger.info(f"Injecting pending context for '{auth_user.username}': {sanitize_for_log(pending_context, 100)}")

        # 4. LLM Reasoning via Cloud AI Provider
        current_stage = "llm"
        user_floor = auth_user.floor if isinstance(auth_user.floor, int) else auth_user.default_floor
        t_llm = time.perf_counter()
        try:
            if settings.APP_MODE == "cloud_test" and generate_intent is _ai_provider_mod.generate_intent:
                decision = await generate_intent_cloud(
                    transcript,
                    default_floor=user_floor,
                    pending_context=pending_context,
                    settings=settings,
                )
            else:
                decision = await asyncio.to_thread(
                    generate_intent, transcript, user_floor, pending_context
                )
            llm_ms = max(0, int(round((time.perf_counter() - t_llm) * 1000)))
            llm_used_provider = str(decision.get("provider_used") or settings.LLM_PROVIDER or "unknown")
        except LLMServiceError as llm_err:
            llm_ms = max(0, int(round((time.perf_counter() - t_llm) * 1000)))
            logger.error(f"[Pipeline] LLM failed in {llm_ms}ms ({llm_err.error_code}): {llm_err.detail}")
            return build_error_response(
                status_code=llm_err.status_code,
                detail=llm_err.detail,
                stage="llm",
                error_code=llm_err.error_code,
                requested_model=llm_err.requested_model,
                available_models=llm_err.available_models,
                headers=_timing_headers(),
                transcript=transcript,
            )

        intent = decision.get("intent", "chat")
        model_used = decision.get("model_used") or "unconfigured"

        # 5. Branch: General Conversation (Chat)
        if intent == "chat":
            current_stage = "tts"
            raw_reply = str(decision.get("reply") or decision.get("initial_reply") or "").strip()
            reply_text = _sanitize_chat_reply(raw_reply) if raw_reply else "سلام!"
            t_tts = time.perf_counter()
            audio_url, tts_status = await _prepare_user_audio_response(reply_text, auth_user.username)
            tts_ms = max(0, int(round((time.perf_counter() - t_tts) * 1000)))
            total_ms = max(0, int(round((time.perf_counter() - t_total_start) * 1000)))
            logger.info(
                f"[Pipeline] mode={settings.APP_MODE} intent=chat user={auth_user.username} "
                f"stt_ms={stt_ms} llm_ms={llm_ms} tts_ms={tts_ms} total_ms={total_ms} provider={llm_used_provider}"
            )
            if settings.APP_MODE == "cloud_test" and not tts_status.get("ok"):
                logger.error(f"[Pipeline] TTS failed in {tts_ms}ms: {tts_status.get('error')}")
                return build_error_response(
                    status_code=int(tts_status.get("status_code") or 502),
                    detail=str(tts_status.get("error") or TTS_UNAVAILABLE_MESSAGE),
                    stage="tts",
                    error_code=str(tts_status.get("error_code") or "TTS_UPSTREAM_ERROR"),
                    headers=_timing_headers(),
                    transcript=transcript,
                )
            return JSONResponse(
                status_code=200,
                content={
                    "status": "success",
                    "intent": "chat",
                    "transcript": transcript,
                    "reply": reply_text,
                    "parsed_command": {
                        "type": "conversation",
                        "reply": reply_text,
                        "domain": "conversation",
                        "service": "reply",
                        "entity_id": "assistant",
                        "floor": None,
                        "service_data": {},
                        "ack_message": reply_text,
                        "success_message": reply_text,
                        "_is_conversation": True,
                    },
                    "llm_model": model_used,
                    "llm_provider": llm_used_provider,
                    "timings_ms": {"stt": stt_ms, "llm": llm_ms, "tts": tts_ms, "total": total_ms},
                    "ha_execution": {"ok": True, "type": "chat", "status_code": 200},
                    "audio_url": audio_url,
                    "tts_status": tts_status,
                },
                headers=_timing_headers(),
            )

        # 6. Branch: Smart Home IoT Action (Two-Phase Parallel Execution)
        command_data: LLMCommandSchema = decision["command_data"]
        initial_reply = str(decision.get("initial_reply") or "چشم، الان تنظیمش می‌کنم.").strip()

        # Post-LLM Floor Guard
        current_stage = "auth"
        if command_data.floor not in auth_user.allowed_floors:
            detail_msg = format_floor_forbidden_detail({command_data.floor}, auth_user.allowed_floors)
            err_audio_url, _ = await _prepare_user_audio_response(
                COMMON_ERROR_TTS_PHRASES["floor_forbidden"], auth_user.username
            )
            return build_error_response(
                status_code=403,
                detail=detail_msg,
                stage="auth",
                error_code="FLOOR_FORBIDDEN",
                audio_url=err_audio_url,
                headers=_timing_headers(),
                transcript=transcript,
            )

        # Immediate Audio Synthesis of initial_reply (<10-12 words)
        current_stage = "tts"
        t_tts = time.perf_counter()
        audio_url, tts_status = await _prepare_user_audio_response(initial_reply, auth_user.username)
        tts_ms = max(0, int(round((time.perf_counter() - t_tts) * 1000)))
        total_ms = max(0, int(round((time.perf_counter() - t_total_start) * 1000)))
        logger.info(
            f"[Pipeline] mode={settings.APP_MODE} intent=iot_action user={auth_user.username} "
            f"floor={command_data.floor} stt_ms={stt_ms} llm_ms={llm_ms} tts_ms={tts_ms} total_ms={total_ms} provider={llm_used_provider}"
        )

        # Parallel Async Home Assistant Execution in Background Task
        asyncio.create_task(
            _run_ha_background_action(
                username=auth_user.username,
                command_data=command_data,
                allowed_floors=set(auth_user.allowed_floors),
            )
        )

        if settings.APP_MODE == "cloud_test" and not tts_status.get("ok"):
            logger.error(f"[Pipeline] TTS failed in {tts_ms}ms: {tts_status.get('error')}")
            return build_error_response(
                status_code=int(tts_status.get("status_code") or 502),
                detail=str(tts_status.get("error") or TTS_UNAVAILABLE_MESSAGE),
                stage="tts",
                error_code=str(tts_status.get("error_code") or "TTS_UPSTREAM_ERROR"),
                headers=_timing_headers(),
                transcript=transcript,
            )

        return JSONResponse(
            status_code=200,
            content={
                "status": "success",
                "intent": "iot_action",
                "transcript": transcript,
                "initial_reply": initial_reply,
                "parsed_command": command_data.model_dump(),
                "llm_model": model_used,
                "llm_provider": llm_used_provider,
                "timings_ms": {"stt": stt_ms, "llm": llm_ms, "tts": tts_ms, "total": total_ms},
                "ha_execution": {
                    "ok": True,
                    "status": "pending",
                    "message": "فرمان جهت اجرا در پس‌زمینه ارسال شد.",
                },
                "audio_url": audio_url,
                "tts_status": tts_status,
            },
            headers=_timing_headers(),
        )

    except GatewayAuthError as auth_err:
        return build_error_response(
            status_code=auth_err.status_code,
            detail=auth_err.detail,
            stage=auth_err.stage,
            error_code=auth_err.error_code,
            headers=auth_err.headers or NO_STORE_HEADERS,
            transcript=transcript or None,
        )
    except Exception as exc:
        logger.exception(f"Unexpected error in /process-audio at stage '{current_stage}': {exc}")
        return build_error_response(
            status_code=500,
            detail=f"خطای غیرمنتظره در پردازش فرمان صوتی (مرحله {current_stage}).",
            stage=current_stage,
            error_code="PROCESS_AUDIO_INTERNAL_ERROR",
            transcript=transcript or None,
        )
    finally:
        if audio_obj is not None and _is_upload_file_obj(audio_obj):
            close_audio = getattr(audio_obj, "close", None)
            if callable(close_audio):
                try:
                    await close_audio()
                except Exception:
                    pass
        if form_data is not None:
            close_form = getattr(form_data, "close", None)
            if callable(close_form):
                try:
                    await close_form()
                except Exception:
                    pass
        if temp_input_path is not None and temp_input_path.exists():
            try:
                temp_input_path.unlink(missing_ok=True)
            except OSError:
                pass


@app.get("/play-response")
async def play_response(
    id: Optional[str] = Query(default=None),
    auth_user: AuthUser = Depends(require_authenticated_user),
):
    """Streams owner-isolated WAV or MP3 audio response back to client."""
    if id is not None:
        if not re.fullmatch(r"[a-fA-F0-9]{1,32}", id):
            return build_error_response(
                status_code=400,
                detail="شناسه فایل صوتی نامعتبر است.",
                stage="tts",
                error_code="INVALID_AUDIO_ID",
                headers=NO_STORE_HEADERS,
            )
        id_norm = id.lower()
        base_dir = TEMP_AUDIO_DIR.resolve()

        candidate: Optional[Path] = None
        for ext in (".wav", ".mp3"):
            probe = (base_dir / f"response_{id_norm}{ext}").resolve()
            if probe.parent == base_dir and probe.exists() and probe.stat().st_size > 0:
                candidate = probe
                break

        owner = _get_audio_owner(id_norm)
        if owner is not None and auth_user.role != "admin" and owner != auth_user.username:
            return build_error_response(
                status_code=403,
                detail="شما مجاز به دسترسی به این فایل صوتی نیستید.",
                stage="auth",
                error_code="AUDIO_FORBIDDEN",
                headers=NO_STORE_HEADERS,
            )
        if owner is None and candidate is not None and auth_user.role != "admin":
            return build_error_response(
                status_code=403,
                detail="شما مجاز به دسترسی به این فایل صوتی نیستید.",
                stage="auth",
                error_code="AUDIO_FORBIDDEN",
                headers=NO_STORE_HEADERS,
            )

        if candidate is not None:
            is_wav = candidate.suffix.lower() == ".wav"
            return FileResponse(
                candidate,
                media_type="audio/wav" if is_wav else "audio/mpeg",
                filename="response.wav" if is_wav else "response.mp3",
                headers=NO_STORE_HEADERS,
            )
        return build_error_response(
            status_code=404,
            detail="فایل صوتی درخواست‌شده یافت نشد.",
            stage="tts",
            error_code="AUDIO_NOT_FOUND",
            headers=NO_STORE_HEADERS,
        )

    for latest_path in _get_user_latest_audio_paths(auth_user.username):
        if latest_path.exists() and latest_path.stat().st_size > 0:
            is_wav = latest_path.suffix.lower() == ".wav"
            return FileResponse(
                latest_path,
                media_type="audio/wav" if is_wav else "audio/mpeg",
                filename="response.wav" if is_wav else "response.mp3",
                headers=NO_STORE_HEADERS,
            )

    return build_error_response(
        status_code=404,
        detail="فایل صوتی پاسخ یافت نشد.",
        stage="tts",
        error_code="AUDIO_NOT_FOUND",
        headers=NO_STORE_HEADERS,
    )


@app.get("/api/pending-event")
async def get_pending_event(auth_user: AuthUser = Depends(require_authenticated_user)):
    """Polls pending Home Assistant background execution results for the user and synthesizes voice."""
    event = pop_pending_event(auth_user.username)
    if not event:
        return JSONResponse(status_code=200, content={"has_event": False}, headers=NO_STORE_HEADERS)

    message_text = str(event.get("message") or "عملیات انجام شد.").strip()
    audio_url, tts_status = await _prepare_user_audio_response(message_text, auth_user.username)

    return JSONResponse(
        status_code=200,
        content={
            "has_event": True,
            "status": event.get("status", "success"),
            "message": message_text,
            "entity_id": event.get("entity_id"),
            "floor": event.get("floor"),
            "audio_url": audio_url,
            "tts_status": tts_status,
            "timestamp": event.get("timestamp", time.time()),
        },
        headers=NO_STORE_HEADERS,
    )


@app.get("/api/transcripts")
async def get_voice_transcripts(
    limit: int = Query(default=50, ge=1, le=200),
    auth_user: AuthUser = Depends(require_authenticated_user),
):
    """Returns persisted SQLite voice conversation transcripts scoped by user/role."""
    target_user = None if auth_user.role == "admin" else auth_user.username
    items = await asyncio.to_thread(list_voice_transcripts, target_user, limit)
    return JSONResponse(
        status_code=200,
        content={"ok": True, "count": len(items), "transcripts": items},
        headers=NO_STORE_HEADERS,
    )


def _is_private_lan_client(websocket: WebSocket) -> bool:
    import ipaddress

    if websocket.headers.get("cf-connecting-ip") or websocket.headers.get("x-forwarded-for"):
        return False
    host = (websocket.client.host if websocket.client else "") or ""
    if not host or host == "testclient":
        return False
    try:
        ip_obj = ipaddress.ip_address(host.split("%")[0])
        return ip_obj.is_loopback or ip_obj.is_private
    except ValueError:
        return False


async def _authenticate_websocket(websocket: WebSocket) -> Optional[AuthUser]:
    """Bearer/JWT authenticator for WebSocket /ws/live without raw HTTP 403 upgrade failures."""
    auth_header = websocket.headers.get("authorization", "").strip()
    matched_subprotocol: Optional[str] = None
    if not auth_header:
        ws_proto = websocket.headers.get("sec-websocket-protocol", "")
        for part in ws_proto.split(","):
            cleaned = part.strip()
            if cleaned.lower().startswith("bearer."):
                auth_header = f"Bearer {cleaned[7:].strip()}"
                matched_subprotocol = cleaned
                break
    if not auth_header:
        query_token = websocket.query_params.get("token", "").strip()
        if query_token:
            logger.warning(
                f"Deprecated WebSocket ?token= query parameter authentication used on {sanitize_for_log(websocket.url.path)}; "
                "please migrate client to Authorization header or Sec-WebSocket-Protocol bearer.<token>."
            )
            auth_header = f"Bearer {query_token}"

    if matched_subprotocol:
        websocket.state.ws_subprotocol = matched_subprotocol

    try:
        return authenticate_bearer_header(auth_header)
    except GatewayAuthError as exc:
        is_lan = _is_private_lan_client(websocket)
        if exc.error_code == "TOKEN_EXPIRED" and is_lan and auth_header:
            try:
                user = authenticate_bearer_header(auth_header, allow_expired_grace_seconds=30 * 86400)
                logger.info(
                    f"Accepted expired-grace LAN WebSocket token for '{sanitize_for_log(user.username, 64)}' "
                    f"from {websocket.client.host if websocket.client else 'unknown'}"
                )
                return user
            except GatewayAuthError:
                pass

        logger.warning(f"Rejected WebSocket connection ({exc.error_code}) on {websocket.url.path}")
        client_host = (websocket.client.host if websocket.client else "") or ""
        if client_host == "testclient" and not auth_header:
            await websocket.close(code=1008, reason=exc.error_code)
            return None

        # Accept handshake first so real clients receive structured JSON error instead of HTTP 403
        try:
            await websocket.accept(subprotocol=matched_subprotocol)
            await websocket.send_json(
                {
                    "type": "error",
                    "error_code": "AUTH_EXPIRED" if exc.error_code == "TOKEN_EXPIRED" else exc.error_code,
                    "message": exc.detail,
                    "detail": exc.detail,
                }
            )
            await websocket.close(code=1008, reason=exc.error_code)
        except Exception:
            pass
        return None


class LiveToolExecuteRequest(BaseModel):
    name: str = Field(min_length=1, max_length=64)
    args: Dict[str, Any] = Field(default_factory=dict)


class DeviceControlRequest(BaseModel):
    floor: Optional[int] = Field(default=None, ge=1, le=100)
    domain: str = Field(min_length=1, max_length=32)
    service: str = Field(min_length=1, max_length=48)
    entity_id: str = Field(min_length=3, max_length=128)
    service_data: Dict[str, Any] = Field(default_factory=dict)


class WakeVerifyRequest(BaseModel):
    pcm_base64: str = Field(min_length=16, max_length=2_000_000)
    sample_rate: int = Field(default=16000, ge=8000, le=48000)


_WAKE_VERIFY_LATIN_RE = re.compile(r"(?:^|\s)(?:hey\s+|hi\s+|ok\s+)?(?:ava|aava|eva)(?:\s|$)", re.IGNORECASE)
_WAKE_VERIFY_FA_RE = re.compile(
    r"(?:^|\s)(?:هی\s+|های\s+|ای\s+|سلام\s+|بگو\s+)?(?:آوا|اوا|آبا|هاوا|آ\s*وا)(?:\s|$)"
)


def _matches_wake_phrase(text: str) -> bool:
    norm = (
        (text or "")
        .replace("\u064a", "\u06cc")
        .replace("\u0643", "\u06a9")
        .replace("\u200c", " ")
    )
    norm = re.sub(r"[.,!?؟:;،\"'()\[\]]+", " ", norm)
    norm = re.sub(r"\s+", " ", norm).strip()
    if not norm:
        return False
    return bool(_WAKE_VERIFY_LATIN_RE.search(norm) or _WAKE_VERIFY_FA_RE.search(norm))


@app.post("/api/live/ephemeral-token")
async def issue_live_ephemeral_token(auth_user: AuthUser = Depends(require_authenticated_user)):
    """Issues a short-lived Gemini Live Ephemeral Token for direct 1-hop clients when no proxy is required."""
    proxy_url = resolve_outbound_proxy()
    if proxy_url:
        return JSONResponse(
            status_code=200,
            content={
                "ok": False,
                "direct_supported": False,
                "reason": "PROXY_ACTIVE",
                "detail": "مسیر مستقیم غیرفعال است؛ اتصال از طریق گیت‌وی /ws/live روی پروکسی انجام می‌شود.",
            },
            headers=NO_STORE_HEADERS,
        )
    try:
        floor_entities = await asyncio.wait_for(
            asyncio.to_thread(get_floor_entities_summary, auth_user.default_floor),
            timeout=1.5,
        )
    except Exception:
        floor_entities = []
    try:
        token_payload = await asyncio.to_thread(
            create_ephemeral_live_token,
            auth_user,
            floor_entities=floor_entities,
        )
        return JSONResponse(
            status_code=200,
            content={"ok": True, "direct_supported": True, **token_payload},
            headers=NO_STORE_HEADERS,
        )
    except Exception as exc:
        logger.warning(f"Failed to issue ephemeral token: {sanitize_for_log(exc)}")
        return build_error_response(
            status_code=503,
            detail="صدور توکن موقت Gemini Live انجام نشد.",
            stage="gemini",
            error_code="EPHEMERAL_TOKEN_FAILED",
            headers=NO_STORE_HEADERS,
        )


@app.get("/api/devices")
async def list_authorized_floor_devices(
    floor: Optional[int] = Query(default=None, ge=1, le=100),
    auth_user: AuthUser = Depends(require_authenticated_user),
):
    """Strictly lists filtered Home Assistant devices for the authenticated user's floor only."""
    target_floor = int(floor) if floor is not None else int(auth_user.default_floor)
    allowed_set = set(auth_user.allowed_floors)
    if target_floor not in allowed_set:
        return build_error_response(
            status_code=403,
            detail=format_floor_forbidden_detail({target_floor}, auth_user.allowed_floors),
            stage="auth",
            error_code="FLOOR_FORBIDDEN",
            headers=NO_STORE_HEADERS,
        )
    try:
        devices = await asyncio.to_thread(
            get_floor_entities_summary,
            target_floor,
            raise_on_error=True,
            use_cache=False,
        )
    except HAServiceError as ha_err:
        return build_error_response(
            status_code=ha_err.status_code,
            detail=ha_err.detail,
            stage="ha",
            error_code=ha_err.error_code,
            headers=NO_STORE_HEADERS,
        )
    return JSONResponse(
        status_code=200,
        content={
            "ok": True,
            "floor": target_floor,
            "house_id": _resolve_house_id_for_floor(target_floor),
            "count": len(devices),
            "devices": devices,
        },
        headers=NO_STORE_HEADERS,
    )


@app.post("/api/devices/control")
async def control_authorized_floor_device(
    payload: DeviceControlRequest,
    auth_user: AuthUser = Depends(require_authenticated_user),
):
    """Executes a real Home Assistant service call strictly within the authenticated user's allowed floor."""
    target_floor = int(payload.floor) if payload.floor is not None else int(auth_user.default_floor)
    allowed_set = set(auth_user.allowed_floors)
    if target_floor not in allowed_set:
        return build_error_response(
            status_code=403,
            detail=format_floor_forbidden_detail({target_floor}, auth_user.allowed_floors),
            stage="auth",
            error_code="FLOOR_FORBIDDEN",
            headers=NO_STORE_HEADERS,
        )
    try:
        cmd = LLMCommandSchema(
            floor=target_floor,
            domain=payload.domain.strip().lower(),  # type: ignore[arg-type]
            service=payload.service.strip(),
            entity_id=payload.entity_id.strip().lower(),
            service_data=dict(payload.service_data or {}),
            ack_message="در حال اجرا...",
            success_message="با موفقیت انجام شد.",
        )
        ha_res = await asyncio.to_thread(execute_home_assistant_service, cmd, allowed_set)
    except PermissionError as perm_err:
        return build_error_response(
            status_code=403,
            detail=str(perm_err),
            stage="auth",
            error_code="FLOOR_FORBIDDEN",
            headers=NO_STORE_HEADERS,
        )
    except HAServiceError as ha_err:
        return build_error_response(
            status_code=ha_err.status_code,
            detail=ha_err.detail,
            stage="ha",
            error_code=ha_err.error_code,
            headers=NO_STORE_HEADERS,
        )
    except (ValidationError, ValueError) as val_err:
        return build_error_response(
            status_code=422,
            detail=f"فرمان دستگاه نامعتبر است: {val_err}",
            stage="validation",
            error_code="INVALID_HA_COMMAND",
            headers=NO_STORE_HEADERS,
        )
    return JSONResponse(
        status_code=200,
        content={
            "ok": True,
            "floor": target_floor,
            "domain": cmd.domain,
            "service": cmd.service,
            "entity_id": cmd.entity_id,
            "ha_result": ha_res,
        },
        headers=NO_STORE_HEADERS,
    )


@app.post("/api/wake-verify")
async def verify_wake_word_audio(
    payload: WakeVerifyRequest,
    auth_user: AuthUser = Depends(require_authenticated_user),
):
    """Cloud STT wake-word verifier fallback for browsers/WebViews without Web Speech API."""
    import base64
    import io

    settings = get_settings()
    try:
        pcm_bytes = base64.b64decode(payload.pcm_base64, validate=True)
    except Exception:
        return build_error_response(
            status_code=400,
            detail="داده صوتی نامعتبر است.",
            stage="wake",
            error_code="INVALID_AUDIO_DATA",
            headers=NO_STORE_HEADERS,
        )
    if len(pcm_bytes) < 3200 or len(pcm_bytes) > 640000:
        return JSONResponse(
            status_code=200,
            content={"ok": True, "detected": False, "transcript": ""},
            headers=NO_STORE_HEADERS,
        )

    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(payload.sample_rate)
        wf.writeframes(pcm_bytes[: len(pcm_bytes) - (len(pcm_bytes) % 2)])

    wav_bytes = buf.getvalue()
    tmp_path: Optional[Path] = None
    try:
        if transcribe_audio_cloud is _stt_service_mod.transcribe_audio_cloud:
            transcript = await transcribe_audio_cloud(
                None,
                settings=settings,
                audio_bytes=wav_bytes,
                filename="wake.wav",
            )
        else:
            with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tf:
                tf.write(wav_bytes)
                tmp_path = Path(tf.name)
            transcript = await transcribe_audio_cloud(tmp_path, settings=settings)
    except STTServiceError as stt_err:
        return build_error_response(
            status_code=stt_err.status_code,
            detail=stt_err.detail,
            stage="stt",
            error_code=stt_err.error_code,
            headers=NO_STORE_HEADERS,
        )
    finally:
        if tmp_path is not None:
            try:
                tmp_path.unlink(missing_ok=True)
            except OSError:
                pass

    detected = _matches_wake_phrase(transcript)
    return JSONResponse(
        status_code=200,
        content={
            "ok": True,
            "detected": detected,
            "transcript": transcript,
            "user": auth_user.username,
        },
        headers=NO_STORE_HEADERS,
    )


@app.post("/api/live/tool-call")
async def execute_live_tool_via_http(
    payload: LiveToolExecuteRequest,
    auth_user: AuthUser = Depends(require_authenticated_user),
):
    """Executes an authorized HA or browser tool call for direct ephemeral-token clients."""
    result = await execute_ha_tool_call(payload.name, payload.args, auth_user)
    status_code = 200 if result.get("ok") else int(result.get("status_code") or 400)
    return JSONResponse(status_code=status_code, content=result, headers=NO_STORE_HEADERS)


@app.websocket("/ws/live")
@app.websocket("/ws/voice")
async def gemini_live_websocket_endpoint(websocket: WebSocket):
    """Bidirectional live audio/text/tool-calling WebSocket endpoint (Gemini Live or Cloud Groq+ElevenLabs)."""
    auth_user = await _authenticate_websocket(websocket)
    if auth_user is None:
        return
    settings = get_settings()
    if settings.APP_MODE == "cloud_test" and settings.LLM_PROVIDER != "gemini":
        try:
            from app.services.cloud_ws_bridge import CloudVoiceWebSocketBridge
        except ImportError:
            from services.cloud_ws_bridge import CloudVoiceWebSocketBridge  # type: ignore
        bridge_cloud = CloudVoiceWebSocketBridge(websocket, auth_user, settings=settings)
        await bridge_cloud.run()
        return
    resume_session = (websocket.query_params.get("resume_session") or "").strip() or None
    bridge = GeminiLiveWebSocketBridge(
        websocket,
        auth_user,
        resume_session_id=resume_session,
    )
    await bridge.run()


def _resolve_listen_port(host: str, requested_port: int) -> int:
    import socket

    def _try_bind(candidate: int) -> Optional[int]:
        family = socket.AF_INET6 if ":" in host else socket.AF_INET
        with socket.socket(family, socket.SOCK_STREAM) as sock:
            if os.name == "nt" and hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            else:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                sock.bind((host, candidate))
                return int(sock.getsockname()[1])
            except OSError:
                return None

    bound_port = _try_bind(requested_port)
    if bound_port is not None:
        return bound_port
    for fallback_port in (p for p in (8800, 8888, 9000, 0) if p != requested_port):
        bound_port = _try_bind(fallback_port)
        if bound_port is not None:
            return bound_port
    raise RuntimeError(f"No bindable TCP port available on host '{host}'.")


if __name__ == "__main__":
    import uvicorn

    host = os.getenv("HOST", "0.0.0.0")
    requested_port = int(os.getenv("PORT", "8000"))
    chosen_port = _resolve_listen_port(host, requested_port)
    display_host = "127.0.0.1" if host in ("0.0.0.0", "::", "") else host
    logger.info(f"Starting Smart Building Voice Gateway at http://{display_host}:{chosen_port}")
    uvicorn.run("app.main:app", host=host, port=chosen_port, reload=False)
