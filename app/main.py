import os

# Ensure CUDA DLLs (e.g. cublas64_12.dll from Ollama or CUDA toolkit) are found by ctranslate2 / Faster-Whisper
def _ensure_cuda_dlls() -> None:
    cuda_candidates = [
        os.path.expandvars(r"%LOCALAPPDATA%\Programs\Ollama\lib\ollama\cuda_v12"),
        os.path.expandvars(r"%LOCALAPPDATA%\Programs\Ollama\lib\ollama\cuda_v11"),
        r"C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v12.4\bin",
        r"C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v12.2\bin",
    ]
    for p in cuda_candidates:
        if os.path.isdir(p):
            try:
                os.add_dll_directory(p)
            except Exception:
                pass
            if p not in os.environ.get("PATH", ""):
                os.environ["PATH"] = p + os.pathsep + os.environ.get("PATH", "")

_ensure_cuda_dlls()

# Force offline mode for Hugging Face and Transformers if models already cached
# os.environ["HF_HUB_OFFLINE"] = "1"
# os.environ["TRANSFORMERS_OFFLINE"] = "1"

import asyncio
import hashlib
import inspect
import json
import logging
import math
import re
import secrets
import shutil
import tempfile
import threading
import time
import wave
from collections import OrderedDict, deque
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

from dotenv import load_dotenv

# Load .env before reading module configuration
BASE_DIR = Path(__file__).resolve().parent.parent
load_dotenv(BASE_DIR / ".env")

from fastapi import Depends, FastAPI, HTTPException, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse
from pydantic import BaseModel, Field, ValidationError, field_validator
from starlette.datastructures import UploadFile as StarletteUploadFile
from starlette.exceptions import HTTPException as StarletteHTTPException

try:
    from app.ai_provider import (
        COMMON_ERROR_TTS_PHRASES,
        LLMServiceError,
        OllamaServiceError,
        STTServiceError,
        TTS_UNAVAILABLE_MESSAGE,
        extract_json_from_llm,
        generate_intent,
        initialize_local_stt,
        initialize_local_tts,
        is_whisper_ready,
        load_ai_config,
        prewarm_common_error_tts_cache,
        probe_ollama_models,
        sanitize_chat_reply,
        synthesize_speech,
        transcribe_audio,
        warmup_local_llm,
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
        record_login_failure,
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
        execute_home_assistant_service,
        get_floor_entities_summary,
    )
    from app.monitor import collect_admin_system_stats
except ImportError:
    try:
        from ai_provider import (
            COMMON_ERROR_TTS_PHRASES,
            LLMServiceError,
            OllamaServiceError,
            STTServiceError,
            TTS_UNAVAILABLE_MESSAGE,
            extract_json_from_llm,
            generate_intent,
            initialize_local_stt,
            initialize_local_tts,
            is_whisper_ready,
            load_ai_config,
            prewarm_common_error_tts_cache,
            probe_ollama_models,
            sanitize_chat_reply,
            synthesize_speech,
            transcribe_audio,
            warmup_local_llm,
        )
        from auth import (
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
            record_login_failure,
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
        from ha_client import (
            HA_OFFLINE_PERSIAN_MESSAGE,
            HAServiceError,
            LLMCommandSchema,
            execute_home_assistant_service,
            get_floor_entities_summary,
        )
        from monitor import collect_admin_system_stats
    except ImportError:
        from .ai_provider import (
            COMMON_ERROR_TTS_PHRASES,
            LLMServiceError,
            OllamaServiceError,
            STTServiceError,
            TTS_UNAVAILABLE_MESSAGE,
            extract_json_from_llm,
            generate_intent,
            initialize_local_stt,
            initialize_local_tts,
            is_whisper_ready,
            load_ai_config,
            prewarm_common_error_tts_cache,
            probe_ollama_models,
            sanitize_chat_reply,
            synthesize_speech,
            transcribe_audio,
            warmup_local_llm,
        )
        from .auth import (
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
            record_login_failure,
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
        from .ha_client import (
            HA_OFFLINE_PERSIAN_MESSAGE,
            HAServiceError,
            LLMCommandSchema,
            execute_home_assistant_service,
            get_floor_entities_summary,
        )
        from .monitor import collect_admin_system_stats

# ---------------------------------------------------------------------------
# Logging & Core Configuration
# ---------------------------------------------------------------------------
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)-8s | %(message)s",
)
logger = logging.getLogger("SmartBuildingVoiceGateway")

WHISPER_MODEL_SIZE = os.getenv("WHISPER_MODEL_SIZE", "large-v3-turbo").strip() or "large-v3-turbo"
OLLAMA_MODEL = os.getenv("OLLAMA_MODEL", "qwen3.5:4b").strip() or "qwen3.5:4b"
OLLAMA_FALLBACK_ENABLED = os.getenv("OLLAMA_FALLBACK_ENABLED", "false").strip().lower() == "true"
OLLAMA_LIST_TIMEOUT = float(os.getenv("OLLAMA_LIST_TIMEOUT", "5.0"))
OLLAMA_CHAT_TIMEOUT = float(os.getenv("OLLAMA_CHAT_TIMEOUT", "60.0"))

TTS_VOICE = os.getenv("TTS_VOICE", "fa_IR-amir-medium").strip() or "fa_IR-amir-medium"
TTS_TIMEOUT_SECONDS = float(os.getenv("TTS_TIMEOUT_SECONDS", "12.0"))
PIPER_MODEL_NAME = os.getenv("PIPER_MODEL_NAME", "fa_IR-amir-medium").strip() or "fa_IR-amir-medium"
PIPER_MODELS_DIR = Path(os.getenv("PIPER_MODELS_DIR", str(BASE_DIR / "storage" / "models")))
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
            "connect-src 'self'; "
            "frame-ancestors 'none'; "
            "base-uri 'self'; "
            "form-action 'self'; "
            "object-src 'none';"
        )
    return response


# ---------------------------------------------------------------------------
# AI Provider Compatibility Wrappers (Logic resides in app/ai_provider.py)
# ---------------------------------------------------------------------------
_sanitize_chat_reply = sanitize_chat_reply


def transcribe_persian_audio(audio_path: Path) -> str:
    return transcribe_audio(audio_path)


def reason_with_qwen(
    transcript: str,
    default_floor: int = 1,
    pending_context: Optional[str] = None,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    return generate_intent(
        transcript=transcript,
        default_floor=default_floor,
        pending_context=pending_context,
        floor_entities=floor_entities,
    )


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


async def synthesize_persian_tts(
    text: str,
    output_stem_path: Path,
    allow_cache_hit: bool = True,
) -> Dict[str, Any]:
    return await synthesize_speech(text, output_stem_path, allow_cache_hit=allow_cache_hit)


async def _prepare_user_audio_response(text: str, username: str) -> Tuple[Optional[str], Dict[str, Any]]:
    """Synthesizes (or retrieves cached) TTS audio and registers owner-isolated /play-response?id=..."""
    response_id = secrets.token_hex(16)
    output_stem = TEMP_AUDIO_DIR / f"response_{response_id}"
    _ensure_temp_audio_dir()
    tts_result = await synthesize_speech(text, output_stem)
    out_path: Optional[Path] = tts_result.get("path")
    if tts_result.get("ok") and isinstance(out_path, Path) and out_path.exists() and out_path.stat().st_size > 0:
        _register_audio_owner(response_id, username)
        wav_latest, mp3_latest = _get_user_latest_audio_paths(username)
        target_latest = wav_latest if out_path.suffix.lower() == ".wav" else mp3_latest
        # Remove stale opposite-format latest file so replay always gets the newest response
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
# FastAPI App & Lifespan
# ---------------------------------------------------------------------------
@asynccontextmanager
async def lifespan(app: FastAPI):
    ensure_users_file()
    validate_startup_auth_config()

    try:
        import huggingface_hub.utils.logging as hf_logging
        hf_logging.set_verbosity_info()
    except Exception:
        pass

    ai_cfg = load_ai_config()
    logger.info(
        f"AI Provider Config: LLM={ai_cfg.llm_provider}, STT={ai_cfg.stt_provider}, "
        f"TTS={ai_cfg.tts_provider}, fallback_to_local={ai_cfg.fallback_to_local}"
    )

    if ai_cfg.stt_provider == "local" or ai_cfg.fallback_to_local:
        await asyncio.to_thread(initialize_local_stt)

    if ai_cfg.tts_provider == "local" or ai_cfg.fallback_to_local:
        await asyncio.to_thread(initialize_local_tts)
        asyncio.create_task(prewarm_common_error_tts_cache())

    # Warm-up local Ollama model in background when local LLM or fallback is enabled
    asyncio.create_task(warmup_local_llm())

    yield

    shutil.rmtree(TEMP_AUDIO_DIR, ignore_errors=True)
    logger.info("Cleaned up temporary audio directory.")


app = FastAPI(
    title="Smart Building Local Voice Control Gateway",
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
            ("GET", "/api/health"),
            ("HEAD", "/api/health"),
            ("GET", "/health"),
            ("HEAD", "/health"),
            ("GET", "/api/gateway-info"),
            ("HEAD", "/api/gateway-info"),
            ("GET", "/api/floors"),
            ("HEAD", "/api/floors"),
            ("POST", "/api/login"),
            ("POST", "/api/auth/register"),
            ("POST", "/api/auth/forgot-password"),
            ("POST", "/api/auth/verify-otp"),
            ("POST", "/api/auth/reset-password"),
        }

        if not is_public:
            if normalized_path == "/process-audio":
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
@app.get("/api/health")
@app.get("/health")
async def health_check():
    ai_cfg = load_ai_config()
    return {
        "status": "healthy",
        "service": "smart-building-voice-gateway",
        "version": "2.0.0",
        "ai_providers": {
            "llm": ai_cfg.llm_provider,
            "stt": ai_cfg.stt_provider,
            "tts": ai_cfg.tts_provider,
            "fallback_to_local": ai_cfg.fallback_to_local,
        },
        "timestamp": time.time(),
    }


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
        remote_url = "https://tribune-baghdad-mandatory-handy.trycloudflare.com"

    return {
        "remote_url": remote_url,
        "local_url": "http://192.168.137.1:8000",
        "service": "smart-building-voice-gateway",
        "version": "2.0.0",
        "timestamp": time.time(),
    }


@app.api_route("/", methods=["GET", "HEAD"], response_class=HTMLResponse)
async def serve_pwa_client():
    index_file = BASE_DIR / "www" / "index.html"
    if not index_file.exists():
        return HTMLResponse("<h3>index.html not found under www/ directory</h3>", status_code=404)
    html_content = await asyncio.to_thread(index_file.read_text, encoding="utf-8")
    return HTMLResponse(content=html_content)


@app.post("/api/login")
async def login(request: Request, payload: LoginRequest):
    client_ip = request.client.host if request.client and request.client.host else "unknown"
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
            "allowed_floors": list(user_record.allowed_floors),
        },
        headers=NO_STORE_HEADERS,
    )


@app.post("/api/auth/register")
async def register(request: Request, payload: RegisterRequest):
    client_ip = request.client.host if request.client and request.client.host else "unknown"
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
    client_ip = request.client.host if request.client and request.client.host else "unknown"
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
async def verify_otp(payload: VerifyOTPRequest):
    result = await asyncio.to_thread(verify_password_reset_otp, payload.email, payload.otp)
    return JSONResponse(status_code=200, content=result, headers=NO_STORE_HEADERS)


@app.post("/api/auth/reset-password")
async def reset_password(payload: ResetPasswordOTPRequest):
    result = await asyncio.to_thread(
        reset_password_with_otp, payload.email, payload.otp, payload.new_password
    )
    return JSONResponse(status_code=200, content=result, headers=NO_STORE_HEADERS)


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
    ai_cfg = load_ai_config()
    stats = await asyncio.to_thread(
        collect_admin_system_stats,
        whisper_ready=is_whisper_ready(),
        whisper_model_size=ai_cfg.whisper_model_size,
        ollama_model=ai_cfg.ollama_model,
        ollama_probe_fn=probe_ollama_models,
    )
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

        # 1. STT via AI Provider (Local Faster-Whisper or Cloud API + Fallback)
        current_stage = "stt"
        transcript = ""
        try:
            transcript = await asyncio.to_thread(transcribe_audio, temp_input_path)
        except STTServiceError as stt_err:
            err_audio_url, _ = await _prepare_user_audio_response(stt_err.detail, auth_user.username)
            return build_error_response(
                status_code=stt_err.status_code,
                detail=stt_err.detail,
                stage="stt",
                error_code=stt_err.error_code,
                audio_url=err_audio_url,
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

        # 4. LLM Reasoning via AI Provider (Cloud API or Local Ollama + Automatic Local Fallback)
        current_stage = "llm"
        user_floor = auth_user.floor if isinstance(auth_user.floor, int) else auth_user.default_floor
        try:
            decision = await asyncio.to_thread(
                generate_intent, transcript, user_floor, pending_context
            )
        except OllamaServiceError as llm_err:
            err_phrase_key = (
                "ollama_offline"
                if str(llm_err.error_code or "").startswith("OLLAMA")
                else "llm_offline"
            )
            err_audio_url, _ = await _prepare_user_audio_response(
                COMMON_ERROR_TTS_PHRASES.get(err_phrase_key, COMMON_ERROR_TTS_PHRASES["ollama_offline"]),
                auth_user.username,
            )
            return build_error_response(
                status_code=llm_err.status_code,
                detail=llm_err.detail,
                stage="llm",
                error_code=llm_err.error_code,
                ollama_running=llm_err.ollama_running,
                requested_model=llm_err.requested_model,
                available_models=llm_err.available_models,
                audio_url=err_audio_url,
                transcript=transcript,
            )

        intent = decision.get("intent", "chat")
        model_used = decision.get("model_used") or load_ai_config().cloud_llm_model or OLLAMA_MODEL

        # 5. Branch: General Conversation (Chat)
        if intent == "chat":
            current_stage = "tts"
            raw_reply = str(decision.get("reply") or decision.get("initial_reply") or "").strip()
            reply_text = _sanitize_chat_reply(raw_reply) if raw_reply else "سلام!"
            audio_url, tts_status = await _prepare_user_audio_response(reply_text, auth_user.username)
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
                    "ha_execution": {"ok": True, "type": "chat", "status_code": 200},
                    "audio_url": audio_url,
                    "tts_status": tts_status,
                },
                headers=NO_STORE_HEADERS,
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
                headers=NO_STORE_HEADERS,
                transcript=transcript,
            )

        # Immediate Audio Synthesis of initial_reply (<10-12 words)
        current_stage = "tts"
        audio_url, tts_status = await _prepare_user_audio_response(initial_reply, auth_user.username)

        # Parallel Async Home Assistant Execution in Background Task
        asyncio.create_task(
            _run_ha_background_action(
                username=auth_user.username,
                command_data=command_data,
                allowed_floors=set(auth_user.allowed_floors),
            )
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
                "ha_execution": {
                    "ok": True,
                    "status": "pending",
                    "message": "فرمان جهت اجرا در پس‌زمینه ارسال شد.",
                },
                "audio_url": audio_url,
                "tts_status": tts_status,
            },
            headers=NO_STORE_HEADERS,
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
    """Streams owner-isolated WAV (100% offline Piper TTS) or cached audio response back to client."""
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
    display_host = "localhost" if host in ("0.0.0.0", "::", "") else host
    logger.info(f"Starting Smart Building Voice Gateway at http://{display_host}:{chosen_port}")
    uvicorn.run("app.main:app", host=host, port=chosen_port, reload=False)
