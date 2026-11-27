import asyncio
import hashlib
import inspect
import json
import logging
import math
import os
import re
import shutil
import threading
import wave
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import requests
from pydantic import ValidationError

try:
    import ollama
except ImportError:
    ollama = None  # type: ignore[assignment]

try:
    from faster_whisper import WhisperModel
except ImportError:
    WhisperModel = None  # type: ignore[assignment]

try:
    from piper import PiperVoice
except ImportError:
    PiperVoice = None  # type: ignore[assignment]

try:
    from app.auth import sanitize_for_log
    from app.ha_client import (
        HA_OFFLINE_PERSIAN_MESSAGE,
        LLMCommandSchema,
        get_floor_entities_summary,
    )
except ImportError:
    try:
        from auth import sanitize_for_log
        from ha_client import (
            HA_OFFLINE_PERSIAN_MESSAGE,
            LLMCommandSchema,
            get_floor_entities_summary,
        )
    except ImportError:
        from .auth import sanitize_for_log
        from .ha_client import (
            HA_OFFLINE_PERSIAN_MESSAGE,
            LLMCommandSchema,
            get_floor_entities_summary,
        )

logger = logging.getLogger("SmartBuildingVoiceGateway.AIProvider")

BASE_DIR = Path(__file__).resolve().parent.parent

TTS_UNAVAILABLE_MESSAGE = (
    "پاسخ متنی آماده است؛ موتور صوتی آفلاین محلی در دسترس نبود."
)

COMMON_ERROR_TTS_PHRASES: Dict[str, str] = {
    "ha_offline": HA_OFFLINE_PERSIAN_MESSAGE,
    "ollama_offline": "سرویس هوش مصنوعی اولاما در دسترس نیست. لطفاً وضعیت سرور را بررسی کنید.",
    "llm_offline": "سرویس پردازش هوش مصنوعی در دسترس نیست. لطفاً اتصال یا تنظیمات مدل را بررسی کنید.",
    "floor_forbidden": "شما مجاز به کنترل تجهیزات این طبقه نیستید.",
    "empty_transcript": "صدایی تشخیص داده نشد. لطفاً واضح‌تر صحبت کنید.",
    "stt_error": "خطا در تبدیل گفتار به متن. لطفاً دوباره صحبت کنید.",
}

_AUDIO_MIME_TYPES: Dict[str, str] = {
    ".wav": "audio/wav",
    ".mp3": "audio/mpeg",
    ".webm": "audio/webm",
    ".ogg": "audio/ogg",
    ".opus": "audio/ogg",
    ".m4a": "audio/mp4",
    ".flac": "audio/flac",
}


# ---------------------------------------------------------------------------
# Exceptions
# ---------------------------------------------------------------------------
class STTServiceError(Exception):
    def __init__(self, detail: str, status_code: int = 500, error_code: str = "STT_ERROR") -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code
        self.error_code = error_code


class OllamaServiceError(Exception):
    """LLM service exception kept backwards-compatible with existing Ollama error fields."""

    def __init__(
        self,
        detail: str,
        status_code: int = 502,
        error_code: str = "LLM_ERROR",
        ollama_running: Optional[bool] = None,
        requested_model: Optional[str] = None,
        available_models: Optional[List[str]] = None,
    ) -> None:
        super().__init__(detail)
        self.status_code = status_code
        self.detail = detail
        self.error_code = error_code
        self.ollama_running = ollama_running
        self.requested_model = (
            (os.getenv("OLLAMA_MODEL", "qwen3.5:4b").strip() or "qwen3.5:4b")
            if requested_model is None
            else requested_model
        )
        self.available_models = list(available_models) if available_models is not None else []


LLMServiceError = OllamaServiceError


# ---------------------------------------------------------------------------
# Runtime Configuration
# ---------------------------------------------------------------------------
def _parse_bool(raw: Optional[str], default: bool) -> bool:
    if raw is None or not raw.strip():
        return default
    return raw.strip().lower() in ("true", "1", "yes", "on")


def _parse_float(raw: Optional[str], default: float) -> float:
    if raw is None or not raw.strip():
        return default
    try:
        val = float(raw.strip())
        return val if val > 0 else default
    except ValueError:
        return default


def _normalize_provider(raw: Optional[str], default: str, name: str) -> str:
    val = (raw or "").strip().lower()
    if not val:
        return default
    if val in ("cloud", "local"):
        return val
    logger.warning(f"Unsupported {name}='{val}'; falling back to '{default}'.")
    return default


@dataclass(frozen=True)
class AIProviderConfig:
    llm_provider: str
    stt_provider: str
    tts_provider: str
    fallback_to_local: bool

    cloud_llm_base_url: str
    cloud_llm_api_key: str
    cloud_llm_model: str
    cloud_llm_timeout: float

    cloud_stt_base_url: str
    cloud_stt_api_key: str
    cloud_stt_model: str
    cloud_stt_timeout: float

    cloud_tts_base_url: str
    cloud_tts_api_key: str
    cloud_tts_model: str
    cloud_tts_voice: str
    cloud_tts_format: str
    cloud_tts_timeout: float

    ollama_model: str
    ollama_fallback_enabled: bool
    ollama_list_timeout: float
    ollama_chat_timeout: float

    whisper_model_size: str
    piper_model_name: str
    piper_models_dir: Path
    tts_cache_dir: Path


def load_ai_config() -> AIProviderConfig:
    return AIProviderConfig(
        llm_provider=_normalize_provider(os.getenv("LLM_PROVIDER"), "cloud", "LLM_PROVIDER"),
        stt_provider=_normalize_provider(os.getenv("STT_PROVIDER"), "local", "STT_PROVIDER"),
        tts_provider=_normalize_provider(os.getenv("TTS_PROVIDER"), "local", "TTS_PROVIDER"),
        fallback_to_local=_parse_bool(os.getenv("AI_FALLBACK_TO_LOCAL"), True),
        cloud_llm_base_url=os.getenv("CLOUD_LLM_BASE_URL", "").strip(),
        cloud_llm_api_key=os.getenv("CLOUD_LLM_API_KEY", "").strip(),
        cloud_llm_model=os.getenv("CLOUD_LLM_MODEL", "").strip(),
        cloud_llm_timeout=_parse_float(os.getenv("CLOUD_LLM_TIMEOUT"), 20.0),
        cloud_stt_base_url=os.getenv("CLOUD_STT_BASE_URL", "").strip(),
        cloud_stt_api_key=os.getenv("CLOUD_STT_API_KEY", "").strip(),
        cloud_stt_model=os.getenv("CLOUD_STT_MODEL", "whisper-1").strip() or "whisper-1",
        cloud_stt_timeout=_parse_float(os.getenv("CLOUD_STT_TIMEOUT"), 25.0),
        cloud_tts_base_url=os.getenv("CLOUD_TTS_BASE_URL", "").strip(),
        cloud_tts_api_key=os.getenv("CLOUD_TTS_API_KEY", "").strip(),
        cloud_tts_model=os.getenv("CLOUD_TTS_MODEL", "tts-1").strip() or "tts-1",
        cloud_tts_voice=os.getenv("CLOUD_TTS_VOICE", "alloy").strip() or "alloy",
        cloud_tts_format=(os.getenv("CLOUD_TTS_FORMAT", "mp3").strip().lower() or "mp3"),
        cloud_tts_timeout=_parse_float(os.getenv("CLOUD_TTS_TIMEOUT"), 15.0),
        ollama_model=os.getenv("OLLAMA_MODEL", "qwen3.5:4b").strip() or "qwen3.5:4b",
        ollama_fallback_enabled=_parse_bool(os.getenv("OLLAMA_FALLBACK_ENABLED"), False),
        ollama_list_timeout=_parse_float(os.getenv("OLLAMA_LIST_TIMEOUT"), 5.0),
        ollama_chat_timeout=_parse_float(os.getenv("OLLAMA_CHAT_TIMEOUT"), 60.0),
        whisper_model_size=os.getenv("WHISPER_MODEL_SIZE", "large-v3-turbo").strip() or "large-v3-turbo",
        piper_model_name=os.getenv("PIPER_MODEL_NAME", "fa_IR-amir-medium").strip() or "fa_IR-amir-medium",
        piper_models_dir=Path(os.getenv("PIPER_MODELS_DIR", str(BASE_DIR / "storage" / "models"))),
        tts_cache_dir=Path(os.getenv("TTS_CACHE_DIR", str(BASE_DIR / "storage" / "cache"))),
    )


# ---------------------------------------------------------------------------
# Local Engine State (Faster-Whisper, Piper, Ollama hooks)
# ---------------------------------------------------------------------------
whisper_model: Optional[Any] = None
whisper_lock = threading.Lock()

piper_voice: Optional[Any] = None
piper_lock = threading.RLock()
_piper_load_attempted = False

_DEFAULT_OLLAMA_LIST = getattr(ollama, "list", None) if ollama is not None else None
_DEFAULT_OLLAMA_CHAT = getattr(ollama, "chat", None) if ollama is not None else None


def is_whisper_ready() -> bool:
    with whisper_lock:
        return whisper_model is not None


def _build_endpoint_url(base_url: str, endpoint_suffix: str) -> str:
    clean_base = base_url.strip().rstrip("/")
    clean_suffix = endpoint_suffix if endpoint_suffix.startswith("/") else f"/{endpoint_suffix}"
    if clean_base.lower().endswith(clean_suffix.lower()):
        return clean_base
    return f"{clean_base}{clean_suffix}"


# ---------------------------------------------------------------------------
# Local STT (Faster-Whisper) & Cloud STT
# ---------------------------------------------------------------------------
def _resolve_whisper_model_source(model_size: Optional[str] = None) -> str:
    """Finds cached weights on disk to avoid blocking network checks, or falls back to model ID."""
    target_size = model_size or load_ai_config().whisper_model_size
    try:
        hub_dir = Path.home() / ".cache" / "huggingface" / "hub"
        candidates = [
            hub_dir / f"models--mobiuslabsgmbh--faster-whisper-{target_size}",
            hub_dir / f"models--Systran--faster-whisper-{target_size}",
            hub_dir / f"models--dropbox-dash--faster-whisper-{target_size}",
        ]
        for candidate in candidates:
            snapshots_dir = candidate / "snapshots"
            if snapshots_dir.is_dir():
                for snapshot in snapshots_dir.iterdir():
                    model_bin = snapshot / "model.bin"
                    if model_bin.is_file() and model_bin.stat().st_size > 100_000_000:
                        logger.info(
                            f"Verified complete Whisper model cache at {model_bin.parent} "
                            f"({model_bin.stat().st_size / (1024*1024):.1f} MB). Loading directly without remote checks."
                        )
                        return str(snapshot)
    except Exception as exc:
        logger.debug(f"Cache resolution error: {exc}")

    logger.info(
        f"Local cache for '{target_size}' not found or incomplete. "
        "Will download via huggingface_hub with progress logging..."
    )
    return target_size


def _is_cuda_runtime_error(exc: Exception) -> bool:
    msg = str(exc).lower()
    return any(
        marker in msg
        for marker in ("cublas", "cudnn", "cuda", "nvcuda", "cudart", "libcublas", "libcudnn")
    )


def _run_whisper_transcribe(model: Any, audio_path: Path) -> str:
    segments, info = model.transcribe(
        str(audio_path),
        language="fa",
        beam_size=5,
        vad_filter=True,
        initial_prompt="سلام، این یک گفت‌وگوی فارسی برای دستیار صوتی هوشمند آوا است.",
        vad_parameters=dict(min_silence_duration_ms=400),
    )
    transcript = " ".join(segment.text.strip() for segment in segments).strip()
    lang_prob = getattr(info, "language_probability", 0.0)
    logger.info(f"Transcribed Speech ({lang_prob:.2f}): {sanitize_for_log(transcript)}")
    return transcript


def initialize_local_stt() -> bool:
    """Initializes Faster-Whisper on GPU (CUDA) with automatic CPU (int8) fallback."""
    global whisper_model
    if WhisperModel is None:
        logger.warning("faster-whisper is not installed; local STT is unavailable.")
        return False

    cfg = load_ai_config()
    model_source = _resolve_whisper_model_source(cfg.whisper_model_size)
    logger.info(
        f"Loading Faster-Whisper model from source '{model_source}' on GPU "
        "(device='cuda', compute_type='int8_float16')..."
    )
    try:
        loaded = WhisperModel(model_source, device="cuda", compute_type="int8_float16")
        with whisper_lock:
            whisper_model = loaded
        logger.info(f"Faster-Whisper ('{cfg.whisper_model_size}') loaded successfully on CUDA (int8_float16).")
        return True
    except Exception as exc:
        logger.warning(f"CUDA Whisper initialization failed ({exc}); falling back to CPU (int8)...")
        try:
            loaded = WhisperModel(model_source, device="cpu", compute_type="int8")
            with whisper_lock:
                whisper_model = loaded
            logger.info("Faster-Whisper loaded on CPU.")
            return True
        except Exception as cpu_err:
            logger.exception(f"Faster-Whisper CPU initialization failed: {cpu_err}")
            with whisper_lock:
                whisper_model = None
            return False


def _transcribe_local_whisper(audio_path: Path, cfg: Optional[AIProviderConfig] = None) -> str:
    global whisper_model
    active_cfg = cfg or load_ai_config()
    with whisper_lock:
        current_model = whisper_model

    if current_model is None and WhisperModel is not None:
        # Attempt lazy initialization in case startup skipped or ran under cloud mode
        initialize_local_stt()
        with whisper_lock:
            current_model = whisper_model

    if current_model is None:
        raise STTServiceError(
            detail="مدل تبدیل گفتار به متن (Faster-Whisper) بارگذاری نشده است.",
            status_code=503,
            error_code="STT_MODEL_NOT_INITIALIZED",
        )

    try:
        return _run_whisper_transcribe(current_model, audio_path)
    except Exception as exc:
        if _is_cuda_runtime_error(exc) and WhisperModel is not None:
            logger.warning(f"Whisper CUDA error ({exc}); switching to CPU (int8)...")
            try:
                with whisper_lock:
                    if whisper_model is current_model or whisper_model is None:
                        whisper_model = WhisperModel(
                            _resolve_whisper_model_source(active_cfg.whisper_model_size),
                            device="cpu",
                            compute_type="int8",
                        )
                    retry_model = whisper_model
                return _run_whisper_transcribe(retry_model, audio_path)
            except Exception as retry_exc:
                logger.exception(f"Whisper CPU fallback failed: {retry_exc}")
                raise STTServiceError(
                    detail="خطا در تبدیل گفتار به متن پس از سوییچ به پردازنده مرکزی (CPU).",
                    status_code=500,
                    error_code="STT_TRANSCRIPTION_FAILED",
                ) from retry_exc

        logger.exception(f"Whisper transcription failed: {exc}")
        raise STTServiceError(
            detail="خطا در تبدیل گفتار به متن. لطفاً فرمت فایل صوتی یا لاگ سرور را بررسی کنید.",
            status_code=500,
            error_code="STT_TRANSCRIPTION_FAILED",
        ) from exc


def _transcribe_cloud_stt(audio_path: Path, cfg: AIProviderConfig) -> str:
    if not cfg.cloud_stt_base_url or not cfg.cloud_stt_api_key:
        raise STTServiceError(
            detail="تنظیمات سرویس ابری تبدیل گفتار به متن (CLOUD_STT_BASE_URL / API_KEY) تکمیل نشده است.",
            status_code=503,
            error_code="CLOUD_STT_NOT_CONFIGURED",
        )

    endpoint = _build_endpoint_url(cfg.cloud_stt_base_url, "/audio/transcriptions")
    mime_type = _AUDIO_MIME_TYPES.get(audio_path.suffix.lower(), "application/octet-stream")
    headers = {"Authorization": f"Bearer {cfg.cloud_stt_api_key}"}

    try:
        with open(audio_path, "rb") as audio_file:
            resp = requests.post(
                endpoint,
                headers=headers,
                data={"model": cfg.cloud_stt_model, "language": "fa"},
                files={"file": (audio_path.name, audio_file, mime_type)},
                timeout=cfg.cloud_stt_timeout,
            )
    except requests.Timeout as exc:
        raise STTServiceError(
            detail="مهلت زمانی ارتباط با سرویس ابری تبدیل گفتار به متن به پایان رسید.",
            status_code=504,
            error_code="CLOUD_STT_TIMEOUT",
        ) from exc
    except requests.RequestException as exc:
        raise STTServiceError(
            detail="خطای شبکه در ارتباط با سرویس ابری تبدیل گفتار به متن.",
            status_code=503,
            error_code="CLOUD_STT_UNREACHABLE",
        ) from exc

    if resp.status_code >= 400:
        raise STTServiceError(
            detail=f"سرویس ابری تبدیل گفتار به متن خطای HTTP {resp.status_code} برگرداند.",
            status_code=502,
            error_code="CLOUD_STT_HTTP_ERROR",
        )

    try:
        payload = resp.json()
        if isinstance(payload, dict) and "text" in payload:
            transcript = str(payload.get("text") or "").strip()
        else:
            transcript = resp.text.strip()
    except ValueError:
        transcript = resp.text.strip()

    logger.info(f"Cloud STT transcribed speech ({cfg.cloud_stt_model}): {sanitize_for_log(transcript)}")
    return transcript


def transcribe_audio(audio_path: Path) -> str:
    """Unified STT entrypoint supporting local Faster-Whisper and cloud /audio/transcriptions with fallback."""
    cfg = load_ai_config()
    if cfg.stt_provider == "cloud":
        try:
            return _transcribe_cloud_stt(audio_path, cfg)
        except Exception as cloud_exc:
            if not cfg.fallback_to_local:
                if isinstance(cloud_exc, STTServiceError):
                    raise
                raise STTServiceError(
                    detail="خطا در سرویس ابری تبدیل گفتار به متن.",
                    status_code=502,
                    error_code="CLOUD_STT_FAILED",
                ) from cloud_exc
            logger.warning(
                f"Cloud STT failed ({cloud_exc}); falling back to local Faster-Whisper..."
            )
            return _transcribe_local_whisper(audio_path, cfg)

    return _transcribe_local_whisper(audio_path, cfg)


# ---------------------------------------------------------------------------
# Prompt Building, Normalization & JSON Decision Parsing (Shared Cloud + Local)
# ---------------------------------------------------------------------------
def sanitize_chat_reply(text: str) -> str:
    if not text:
        return "سلام! روزتون بخیر."
    cliche_regexes = [
        r"[\s،,-]*چطور\s*(?:می‌?تونم|می‌?توانم)\s*(?:بهتون|به\s*شما|کمکتون|کمکتان)?\s*(?:کمک\s*کنم|کمکی\s*بکنم|کمکتون\s*کنم|کمکتان\s*کنم)\s*[؟?]*",
        r"[\s،,-]*چطور\s*(?:کمکتون|کمکتان)\s*کنم\s*[؟?]*",
        r"[\s،,-]*در\s*خدمتم\s*[.!؟?]*",
        r"[\s،,-]*در\s*خدمت\s*(?:شما\s*هستم|تون\s*هستم|تان\s*هستم)\s*[.!؟?]*",
        r"[\s،,-]*چه\s*کمکی\s*(?:از\s*دستم|از\s*دست\s*من|می‌تونم|می‌توانم)\s*(?:برمی‌آید|برمیاد|انجام\s*بدم)?\s*[؟?]*",
        r"[\s،,-]*امری\s*(?:داشتی|داشتید|بفرمایید)\s*[.!؟?]*",
        r"[\s،,-]*امر\s*بفرمایید\s*[.!؟?]*",
    ]
    cleaned = text
    for pat in cliche_regexes:
        cleaned = re.sub(pat, "", cleaned, flags=re.IGNORECASE)
    cleaned = cleaned.strip(" ،,-.!?؟")
    if not cleaned:
        original_stripped = text.strip()
        return original_stripped if original_stripped else "سلام!"
    return cleaned


def build_system_prompt(
    default_floor: int = 1,
    pending_context: Optional[str] = None,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
) -> str:
    effective_default = default_floor if default_floor in (1, 2, 3, 4) else 1
    ctx = f" (نتیجه اقدام قبلی: {pending_context.strip()})" if pending_context and pending_context.strip() else ""

    if floor_entities is None:
        try:
            floor_entities = get_floor_entities_summary(effective_default)
        except Exception:
            floor_entities = []

    persian_friendly_map = {
        "switch.kitchen_refrigerator_express_mode": "حالت اکسپرس (انجماد سریع) یخچال هوشمند LG",
        "number.kitchen_refrigerator_fridge_temperature": "تنظیم دمای یخچال هوشمند LG",
        "number.kitchen_refrigerator_freezer_temperature": "تنظیم دمای فریزر هوشمند LG",
        "select.kitchen_refrigerator_fresh_air_filter": "فیلتر هوای تازه یخچال هوشمند LG",
        "binary_sensor.kitchen_refrigerator_door": "سنسور درب یخچال هوشمند LG",
        "sensor.kitchen_refrigerator_water_filter": "وضعیت فیلتر آب یخچال هوشمند LG",
        "sensor.kitchen_refrigerator_water_filter_used": "مدت کارکرد فیلتر آب یخچال هوشمند LG",
    }

    actionable_lines = []
    actionable_names = []
    for e in floor_entities:
        eid = e.get("entity_id", "")
        domain = e.get("domain", "")
        if domain in ("light", "switch", "climate", "cover", "fan", "number", "select"):
            fn = persian_friendly_map.get(eid) or e.get("friendly_name") or eid
            st = e.get("state_display") or e.get("state") or "unknown"
            actionable_lines.append(f"- {fn} (شناسه: {eid}، دامنه: {domain}، وضعیت فعلی: {st})")
            actionable_names.append(fn)

    if actionable_lines:
        devices_list_str = "\n".join(actionable_lines)
        device_summary_text = "، ".join(actionable_names[:6])
    else:
        devices_list_str = f"(در حال حاضر هیچ وسیله کنترلی یا چراغی برای طبقه {effective_default} در سامانه ثبت نشده است)"
        device_summary_text = "هیچ دستگاه فعالی"

    return (
        f"تو «آوا» (Ava) هستی؛ دستیار صوتی هوشمند، سریع، صمیمی و دقیق خانه هوشمند (طبقه پیش‌فرض کاربر: {effective_default}){ctx}.\n"
        "وظیفه اصلی تو کنترل تجهیزات واقعی ثبت‌شده در طبقه کاربر و همراهی صمیمانه با او است.\n\n"
        f"### لیست واقعی دستگاه‌های ثبت‌شده در طبقه {effective_default}:\n"
        f"{devices_list_str}\n\n"
        "### قوانین بسیار مهم و الزامی تصمیم‌گیری:\n"
        "1. **کنترل تجهیزات موجود (iot_action)**:\n"
        "   - اگر درخواست کاربر (مستقیم یا غیرمستقیم، مانند «روشن کن»، «خاموش کن»، «تنظیم دما»، «حالت اکسپرس یخچال») متناسب با یکی از وسایل موجود در لیست واقعی بالا بود، فقط و دقیقاً با همان شناسه واقعی (entity_id) و دامنه مربوطه دستور صادر کن.\n"
        '   - برای کلیدها (switch) از service: "turn_on" یا "turn_off" استفاده کن.\n'
        '   - برای مقادیر عددی (number مانند دمای یخچال یا فریزر) از domain: "number" و service: "set_value" و data: {"value": عدد} استفاده کن.\n'
        '   - برای انتخاب گزینه‌ها (select مانند فیلتر هوا) از service: "select_option" و data: {"option": "auto|power"} استفاده کن.\n'
        f'   قالب خروجی iot_action: {{"intent": "iot_action", "initial_reply": "تایید کوتاه صوتی فارسی", "ha_action": {{"domain": "light|switch|climate|cover|fan|number|select", "service": "turn_on|turn_off|set_value|select_option", "entity_id": "<دقیقاً شناسه از لیست بالا>", "floor": {effective_default}, "data": {{}}}}}}\n\n'
        "2. **دستگاه‌های ثبت‌نشده در این طبقه (بسیار مهم - عدم ساخت entity_id خیالی)**:\n"
        f"   - اگر کاربر وسیله‌ای خواست که متناسب با آن هیچ دستگاهی در لیست بالای طبقه {effective_default} ثبت نشده است (مثلاً کاربر گفت: «چراغ رو روشن کن»، «اینجا تاریکه»، «هوا گرمه کولر رو بزن»، «پرده‌ها رو ببند» اما هیچ چراغ، کولر یا پرده‌ای در لیست بالا وجود ندارد):\n"
        "   - به هیچ عنوان و اکیداً یک entity_id خیالی یا فرضی (مانند light.living_room یا climate.ac) نساز!\n"
        "   - به هیچ وجه قصد iot_action صادر نکن!\n"
        f"   - در قالب «chat» به زبان فارسی محاوره‌ای و گرم بگو که این دستگاه در طبقه شما ثبت نشده است و دستگاه‌های موجود فعلی طبقه (مانند: {device_summary_text}) را نام ببر.\n"
        f'   مثال: اگر چراغ در لیست بالا نبود و کاربر گفت «اینجا خیلی تاریکه»، بگو: {{"intent": "chat", "reply": "متاسفانه در طبقه {effective_default} چراغی ثبت نشده است. در حال حاضر دستگاه‌های موجود این طبقه شامل {device_summary_text} است."}}\n\n'
        "3. **گفت‌وگوی روزمره (chat)**:\n"
        '   - برای سلام، احوال‌پرسی یا گپ صمیمانه، با قصد chat و پیام کوتاه فارسی پاسخ بده: {"intent": "chat", "reply": "پاسخ فارسی صمیمی"}\n\n'
        "خروجی الزامی: فقط و فقط یک آبجکت معتبر JSON بدون هیچ توضیح اضافه."
    )


def normalize_floor(raw_floor: Any, default_floor: int = 1) -> int:
    effective_default = default_floor if default_floor in (1, 2, 3, 4) else 1
    if raw_floor is None:
        return effective_default
    if isinstance(raw_floor, bool):
        raise ValueError("Boolean value is not valid for floor.")
    if isinstance(raw_floor, int):
        if raw_floor in (1, 2, 3, 4):
            return raw_floor
        raise ValueError(f"Unsupported integer floor value: {raw_floor}")
    if isinstance(raw_floor, float):
        if math.isfinite(raw_floor) and int(raw_floor) in (1, 2, 3, 4) and raw_floor == int(raw_floor):
            return int(raw_floor)
        raise ValueError(f"Unsupported float floor value: {raw_floor}")
    if isinstance(raw_floor, str):
        digit_map = str.maketrans("۱۲۳۴١٢٣٤", "12341234")
        stripped = raw_floor.strip().translate(digit_map).lower()
        if stripped in ("", "null", "none"):
            return effective_default
        if stripped in ("1", "floor 1", "floor1", "طبقه 1", "طبقه اول", "طبقه یک"):
            return 1
        if stripped in ("2", "floor 2", "floor2", "طبقه 2", "طبقه دوم", "طبقه دو"):
            return 2
        if stripped in ("3", "floor 3", "floor3", "طبقه 3", "طبقه سوم", "طبقه سه"):
            return 3
        if stripped in ("4", "floor 4", "floor4", "طبقه 4", "طبقه چهارم", "طبقه چهار"):
            return 4
        raise ValueError(f"Unrecognized floor value: {sanitize_for_log(raw_floor, 50)}")
    raise ValueError("Unsupported floor type.")


def _is_unspecified_floor(raw_floor: Any) -> bool:
    return raw_floor is None or (
        isinstance(raw_floor, str) and raw_floor.strip().lower() in ("", "null", "none")
    )


def _select_preferred_command_dict(candidates: List[Dict[str, Any]], default_floor: int = 1) -> Dict[str, Any]:
    for candidate in candidates:
        if isinstance(candidate, dict):
            if candidate.get("intent") in ("chat", "iot_action"):
                return candidate
            if candidate.get("type") == "conversation" or "reply" in candidate:
                if candidate.get("reply"):
                    return candidate

    command_keys = {"domain", "service", "entity_id"}
    valid_candidates: List[Tuple[Dict[str, Any], Optional[int]]] = []
    for candidate in candidates:
        try:
            probe = dict(candidate)
            raw_floor = probe.get("floor")
            unspecified = _is_unspecified_floor(raw_floor)
            normalized_floor = normalize_floor(raw_floor, default_floor=default_floor)
            probe["floor"] = normalized_floor
            LLMCommandSchema(**probe)
            valid_candidates.append((candidate, None if unspecified else normalized_floor))
        except (ValidationError, TypeError, ValueError):
            continue

    if valid_candidates:
        valid_explicit_floors = {fl for _, fl in valid_candidates if fl is not None}
        valid_has_unspecified = any(fl is None for _, fl in valid_candidates)
        if len(valid_explicit_floors) > 1 or (valid_explicit_floors and valid_has_unspecified):
            raise ValueError("Conflicting floor values in multi-JSON LLM output.")
        return valid_candidates[0][0]

    for candidate in candidates:
        if command_keys.issubset(candidate.keys()):
            return candidate
    return candidates[0]


def extract_json_from_llm(raw_content: str, default_floor: int = 1) -> Dict[str, Any]:
    if not isinstance(raw_content, str) or not raw_content.strip():
        raise ValueError("Empty LLM response content.")

    cleaned = re.sub(r"<think>.*?</think>", "", raw_content, flags=re.DOTALL | re.IGNORECASE).strip()
    if "</think>" in cleaned.lower():
        cleaned = re.split(r"</think>", cleaned, flags=re.IGNORECASE)[-1].strip()

    try:
        parsed = json.loads(cleaned)
        if isinstance(parsed, dict):
            return parsed
    except json.JSONDecodeError:
        pass

    fence_pattern = re.compile(r"```(?:json)?\s*([\s\S]*?)\s*```", re.IGNORECASE)
    fence_candidates: List[Dict[str, Any]] = []
    for match in fence_pattern.finditer(cleaned):
        try:
            parsed = json.loads(match.group(1).strip())
            if isinstance(parsed, dict):
                fence_candidates.append(parsed)
        except json.JSONDecodeError:
            pass
    if fence_candidates:
        return _select_preferred_command_dict(fence_candidates, default_floor=default_floor)

    decoder = json.JSONDecoder()
    scan_candidates: List[Dict[str, Any]] = []
    idx = 0
    while idx < len(cleaned):
        brace_pos = cleaned.find("{", idx)
        if brace_pos == -1:
            break
        try:
            parsed, _ = decoder.raw_decode(cleaned, brace_pos)
            if isinstance(parsed, dict):
                scan_candidates.append(parsed)
        except json.JSONDecodeError:
            pass
        idx = brace_pos + 1

    if scan_candidates:
        return _select_preferred_command_dict(scan_candidates, default_floor=default_floor)

    raise ValueError("No valid JSON object found in LLM output.")


def _parse_llm_decision(
    raw_content: str,
    transcript: str,
    effective_default: int,
    model_used: str,
    provider_used: str,
    fallback_used: bool = False,
) -> Dict[str, Any]:
    parsed_dict = extract_json_from_llm(raw_content, default_floor=effective_default)
    intent = parsed_dict.get("intent")

    # 1. Chat Branch
    if (
        intent == "chat"
        or parsed_dict.get("type") == "conversation"
        or ("reply" in parsed_dict and "ha_action" not in parsed_dict and "domain" not in parsed_dict)
    ):
        raw_reply = str(
            parsed_dict.get("reply") or parsed_dict.get("initial_reply") or ""
        ).strip()
        reply_text = sanitize_chat_reply(raw_reply) if raw_reply else "سلام!"
        return {
            "intent": "chat",
            "reply": reply_text,
            "model_used": model_used,
            "provider_used": provider_used,
            "fallback_used": fallback_used,
        }

    # 2. IoT Action Branch
    ha_payload = parsed_dict.get("ha_action")
    if not isinstance(ha_payload, dict):
        ha_payload = parsed_dict

    floor_val = normalize_floor(ha_payload.get("floor"), default_floor=effective_default)
    domain_val = str(ha_payload.get("domain") or "light").strip()
    service_val = str(ha_payload.get("service") or "turn_on").strip()
    entity_id_val = str(ha_payload.get("entity_id") or f"{domain_val}.living_room").strip()
    data_val = ha_payload.get("data") if "data" in ha_payload else ha_payload.get("service_data", {})
    if not isinstance(data_val, dict):
        data_val = {}

    if domain_val == "number":
        service_val = "set_value"
        if "temperature" in data_val and "value" not in data_val:
            data_val["value"] = data_val.pop("temperature")
        if "value" not in data_val:
            match = re.search(r"[-+]?\d+", transcript)
            if match:
                data_val["value"] = int(match.group(0))
    elif domain_val == "select":
        if service_val != "select_option":
            service_val = "select_option"

    initial_reply_text = str(
        parsed_dict.get("initial_reply")
        or parsed_dict.get("ack_message")
        or "چشم، الان تنظیمش می‌کنم."
    ).strip()

    success_msg_text = str(
        parsed_dict.get("success_message")
        or f"{entity_id_val} تنظیم شد."
    ).strip()

    command = LLMCommandSchema(
        floor=floor_val,
        domain=domain_val,
        service=service_val,
        entity_id=entity_id_val,
        service_data=data_val,
        ack_message=initial_reply_text,
        success_message=success_msg_text,
    )
    command._model_used = model_used

    return {
        "intent": "iot_action",
        "initial_reply": initial_reply_text,
        "command_data": command,
        "ha_action": {
            "floor": floor_val,
            "domain": domain_val,
            "service": service_val,
            "entity_id": entity_id_val,
            "data": data_val,
        },
        "model_used": model_used,
        "provider_used": provider_used,
        "fallback_used": fallback_used,
    }


# ---------------------------------------------------------------------------
# Local LLM (Ollama - qwen3.5:4b) & Cloud LLM (OpenAI-Compatible API)
# ---------------------------------------------------------------------------
def _close_ollama_client(client: Any) -> None:
    close_fn = getattr(client, "close", None)
    if not callable(close_fn):
        close_fn = getattr(getattr(client, "_client", None), "close", None)
    if callable(close_fn):
        try:
            close_fn()
        except Exception:
            pass


def _call_ollama_list(timeout: Optional[float] = None) -> Any:
    if ollama is None:
        raise RuntimeError("کتابخانه ollama نصب نیست.")
    list_timeout = timeout if timeout is not None else load_ai_config().ollama_list_timeout
    if ollama.list is not _DEFAULT_OLLAMA_LIST:
        return ollama.list()
    client = ollama.Client(timeout=list_timeout)
    try:
        return client.list()
    finally:
        _close_ollama_client(client)


def _extract_model_names(list_response: Any) -> List[str]:
    if list_response is None:
        return []
    raw_models = (
        list_response.get("models")
        if isinstance(list_response, dict)
        else getattr(list_response, "models", None)
    )
    if not raw_models:
        return []
    names: List[str] = []
    for item in raw_models:
        if isinstance(item, dict):
            model_name = item.get("model") or item.get("name")
        elif isinstance(item, str):
            model_name = item
        else:
            model_name = getattr(item, "model", None) or getattr(item, "name", None)
        if model_name:
            names.append(str(model_name))
    return names


def probe_ollama_models() -> List[str]:
    return _extract_model_names(_call_ollama_list())


def _supports_think_kwarg(fn: Any) -> bool:
    try:
        params = inspect.signature(fn).parameters.values()
    except (TypeError, ValueError):
        return False
    return any(
        (
            param.name == "think"
            and param.kind in (inspect.Parameter.POSITIONAL_OR_KEYWORD, inspect.Parameter.KEYWORD_ONLY)
        )
        or param.kind == inspect.Parameter.VAR_KEYWORD
        for param in params
    )


def _call_ollama(**kwargs: Any) -> Any:
    if ollama is None:
        raise RuntimeError("کتابخانه ollama نصب نیست.")

    def _invoke(chat_fn: Any) -> Any:
        call_kwargs = dict(kwargs)
        if isinstance(call_kwargs.get("options"), dict):
            call_kwargs["options"].pop("think", None)
        call_kwargs["think"] = False

        if "keep_alive" not in call_kwargs:
            call_kwargs["keep_alive"] = "24h"
        elif call_kwargs.get("keep_alive") == "-1":
            call_kwargs["keep_alive"] = -1
        try:
            return chat_fn(**call_kwargs)
        except TypeError:
            call_kwargs.pop("think", None)
            return chat_fn(**call_kwargs)
        except Exception as exc:
            response_err_cls = getattr(ollama, "ResponseError", None)
            if response_err_cls is not None and isinstance(exc, response_err_cls):
                err_text = f"{exc} {getattr(exc, 'error', '')}".lower()
                if "think" in err_text:
                    call_kwargs.pop("think", None)
                    return chat_fn(**call_kwargs)
            raise

    if ollama.chat is not _DEFAULT_OLLAMA_CHAT:
        return _invoke(ollama.chat)
    client = ollama.Client(timeout=load_ai_config().ollama_chat_timeout)
    try:
        return _invoke(client.chat)
    finally:
        _close_ollama_client(client)


def _is_ollama_connection_error(exc: Exception) -> bool:
    req_err_cls = getattr(ollama, "RequestError", None) if ollama is not None else None
    conn_types: Tuple[type, ...] = (ConnectionError, TimeoutError, OSError)
    if req_err_cls is not None and isinstance(req_err_cls, type):
        conn_types = conn_types + (req_err_cls,)
    if isinstance(exc, conn_types):
        return True
    mod = getattr(type(exc), "__module__", "") or ""
    return mod.startswith("httpx")


def _select_ollama_model(
    requested_model: str,
    available_models: List[str],
    fallback_enabled: Optional[bool] = None,
) -> Optional[str]:
    if not available_models:
        return None
    if requested_model in available_models:
        return requested_model
    if ":" not in requested_model and f"{requested_model}:latest" in available_models:
        return f"{requested_model}:latest"
    allow_fallback = (
        load_ai_config().ollama_fallback_enabled
        if fallback_enabled is None
        else fallback_enabled
    )
    if not allow_fallback:
        return None
    req_base = requested_model.split(":", 1)[0].strip().lower()
    for candidate in available_models:
        if candidate.split(":", 1)[0].strip().lower() == req_base:
            return candidate
    for candidate in available_models:
        if candidate.split(":", 1)[0].strip().lower().startswith("qwen"):
            return candidate
    return available_models[0]


def _extract_ollama_chat_content(response: Any) -> str:
    if isinstance(response, dict):
        message = response.get("message")
        if isinstance(message, dict):
            return str(message.get("content") or "")
        return str(getattr(message, "content", "") or "")
    message = getattr(response, "message", None)
    if message is not None:
        content = getattr(message, "content", None)
        if content is not None:
            return str(content)
    return ""


def _reason_with_local_ollama(
    transcript: str,
    effective_default: int,
    system_prompt: str,
    cfg: Optional[AIProviderConfig] = None,
    fallback_used: bool = False,
) -> Dict[str, Any]:
    active_cfg = cfg or load_ai_config()
    target_model = active_cfg.ollama_model

    if ollama is None:
        raise OllamaServiceError(
            detail="سرویس Ollama در دسترس نیست (کتابخانه ollama نصب نشده است).",
            status_code=503,
            error_code="OLLAMA_UNREACHABLE",
            ollama_running=False,
            requested_model=target_model,
            available_models=[],
        )

    try:
        list_response = _call_ollama_list(timeout=active_cfg.ollama_list_timeout)
    except Exception as exc:
        logger.exception(f"Ollama reachability check failed: {exc}")
        raise OllamaServiceError(
            detail="سرویس Ollama در دسترس نیست یا در حال اجرا نمی‌باشد. لطفاً اجرای سرویس Ollama را بررسی کنید.",
            status_code=503,
            error_code="OLLAMA_UNREACHABLE",
            ollama_running=False,
            requested_model=target_model,
            available_models=[],
        ) from exc

    available_models = _extract_model_names(list_response)
    active_model = _select_ollama_model(
        target_model,
        available_models,
        fallback_enabled=active_cfg.ollama_fallback_enabled,
    )
    if active_model is None:
        models_list_text = "، ".join(available_models) if available_models else "هیچ مدلی نصب نیست"
        raise OllamaServiceError(
            detail=f"مدل «{target_model}» در سرویس Ollama یافت نشد. مدل‌های موجود: {models_list_text}.",
            status_code=404,
            error_code="MODEL_NOT_FOUND",
            ollama_running=True,
            requested_model=target_model,
            available_models=available_models,
        )

    user_prompt = transcript.strip()
    if not user_prompt.endswith("/no_think"):
        user_prompt = f"{user_prompt} /no_think"

    logger.info(
        f"Querying local Ollama model '{active_model}' "
        f"(default_floor={effective_default}, fallback_used={fallback_used})..."
    )
    try:
        response = _call_ollama(
            model=active_model,
            format="json",
            keep_alive="24h",
            think=False,
            options={
                "temperature": 0.6,
                "num_ctx": 2048,
                "num_predict": 128,
            },
            messages=[
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
        )
    except Exception as exc:
        response_err_cls = getattr(ollama, "ResponseError", None)
        if response_err_cls is not None and isinstance(exc, response_err_cls):
            resp_status = getattr(exc, "status_code", None)
            if resp_status == 404:
                raise OllamaServiceError(
                    detail=f"مدل «{active_model}» در سرویس Ollama یافت نشد.",
                    status_code=404,
                    error_code="MODEL_NOT_FOUND",
                    ollama_running=True,
                    requested_model=active_model,
                    available_models=available_models,
                ) from exc
            raise OllamaServiceError(
                detail=f"خطا در دریافت پاسخ از مدل «{active_model}» در سرویس Ollama.",
                status_code=502,
                error_code="OLLAMA_CHAT_ERROR",
                ollama_running=True,
                requested_model=active_model,
                available_models=available_models,
            ) from exc
        if _is_ollama_connection_error(exc):
            raise OllamaServiceError(
                detail="ارتباط با سرویس Ollama حین پردازش فرمان قطع شد.",
                status_code=503,
                error_code="OLLAMA_UNREACHABLE",
                ollama_running=False,
                requested_model=active_model,
                available_models=available_models,
            ) from exc
        raise OllamaServiceError(
            detail=f"خطای غیرمنتظره در فراخوانی مدل Ollama ({active_model}).",
            status_code=502,
            error_code="OLLAMA_CHAT_ERROR",
            ollama_running=True,
            requested_model=active_model,
            available_models=available_models,
        ) from exc

    raw_content = _extract_ollama_chat_content(response)
    logger.info(f"Ollama JSON Output ({active_model}): {sanitize_for_log(raw_content)}")

    try:
        return _parse_llm_decision(
            raw_content=raw_content,
            transcript=transcript,
            effective_default=effective_default,
            model_used=active_model,
            provider_used="local",
            fallback_used=fallback_used,
        )
    except (ValueError, json.JSONDecodeError, ValidationError, TypeError) as parse_exc:
        logger.exception(f"Failed to parse Ollama JSON output ({active_model}): {parse_exc}")
        raise OllamaServiceError(
            detail=f"خروجی مدل زبانی ({active_model}) ساختار معتبر JSON نداشت.",
            status_code=502,
            error_code="LLM_INVALID_JSON",
            ollama_running=True,
            requested_model=active_model,
            available_models=available_models,
        ) from parse_exc


def _extract_openai_chat_content(payload: Dict[str, Any]) -> str:
    choices = payload.get("choices")
    if not isinstance(choices, list) or not choices:
        raise ValueError("Cloud LLM response contained no choices.")
    first = choices[0] if isinstance(choices[0], dict) else {}
    message = first.get("message") if isinstance(first, dict) else {}
    if not isinstance(message, dict):
        return ""
    content = message.get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts: List[str] = []
        for item in content:
            if isinstance(item, dict):
                text_val = item.get("text")
                if text_val:
                    parts.append(str(text_val))
            elif isinstance(item, str):
                parts.append(item)
        return "\n".join(parts)
    return ""


def _reason_with_cloud_llm(
    transcript: str,
    effective_default: int,
    system_prompt: str,
    cfg: AIProviderConfig,
) -> Dict[str, Any]:
    if not cfg.cloud_llm_base_url or not cfg.cloud_llm_api_key or not cfg.cloud_llm_model:
        raise OllamaServiceError(
            detail="تنظیمات سرویس ابری هوش مصنوعی (CLOUD_LLM_BASE_URL / API_KEY / MODEL) کامل نیست.",
            status_code=503,
            error_code="CLOUD_LLM_NOT_CONFIGURED",
            ollama_running=None,
            requested_model=cfg.cloud_llm_model or cfg.ollama_model,
            available_models=[],
        )

    endpoint = _build_endpoint_url(cfg.cloud_llm_base_url, "/chat/completions")
    headers = {
        "Authorization": f"Bearer {cfg.cloud_llm_api_key}",
        "Content-Type": "application/json",
    }
    base_payload: Dict[str, Any] = {
        "model": cfg.cloud_llm_model,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": transcript.strip()},
        ],
        "temperature": 0.4,
        "max_tokens": 256,
        "response_format": {"type": "json_object"},
    }

    logger.info(f"Querying Cloud LLM model '{cfg.cloud_llm_model}' (default_floor={effective_default})...")
    try:
        resp = requests.post(endpoint, headers=headers, json=base_payload, timeout=cfg.cloud_llm_timeout)
        # Retry once without response_format if an OpenAI-compatible provider rejects json_object mode
        if resp.status_code == 400 and "response_format" in (resp.text or "").lower():
            retry_payload = dict(base_payload)
            retry_payload.pop("response_format", None)
            resp = requests.post(
                endpoint,
                headers=headers,
                json=retry_payload,
                timeout=cfg.cloud_llm_timeout,
            )
    except requests.Timeout as exc:
        raise OllamaServiceError(
            detail="مهلت زمانی دریافت پاسخ از سرویس ابری هوش مصنوعی به پایان رسید.",
            status_code=504,
            error_code="CLOUD_LLM_TIMEOUT",
            requested_model=cfg.cloud_llm_model,
        ) from exc
    except requests.RequestException as exc:
        raise OllamaServiceError(
            detail="خطای شبکه در ارتباط با سرویس ابری هوش مصنوعی.",
            status_code=503,
            error_code="CLOUD_LLM_UNREACHABLE",
            requested_model=cfg.cloud_llm_model,
        ) from exc

    if resp.status_code >= 400:
        raise OllamaServiceError(
            detail=f"سرویس ابری هوش مصنوعی خطای HTTP {resp.status_code} برگرداند.",
            status_code=502 if resp.status_code >= 500 else resp.status_code,
            error_code="CLOUD_LLM_HTTP_ERROR",
            requested_model=cfg.cloud_llm_model,
        )

    try:
        resp_json = resp.json()
        raw_content = _extract_openai_chat_content(resp_json)
        logger.info(f"Cloud LLM JSON Output ({cfg.cloud_llm_model}): {sanitize_for_log(raw_content)}")
        return _parse_llm_decision(
            raw_content=raw_content,
            transcript=transcript,
            effective_default=effective_default,
            model_used=cfg.cloud_llm_model,
            provider_used="cloud",
            fallback_used=False,
        )
    except (ValueError, json.JSONDecodeError, ValidationError, TypeError) as parse_exc:
        logger.exception(f"Failed to parse Cloud LLM JSON output ({cfg.cloud_llm_model}): {parse_exc}")
        raise OllamaServiceError(
            detail=f"خروجی سرویس ابری هوش مصنوعی ({cfg.cloud_llm_model}) ساختار معتبر JSON نداشت.",
            status_code=502,
            error_code="CLOUD_LLM_INVALID_JSON",
            requested_model=cfg.cloud_llm_model,
        ) from parse_exc


def generate_intent(
    transcript: str,
    default_floor: int = 1,
    pending_context: Optional[str] = None,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """Unified LLM reasoning entrypoint with Cloud/Local routing and automatic local fallback."""
    cfg = load_ai_config()
    effective_default = default_floor if default_floor in (1, 2, 3, 4) else 1
    if floor_entities is None:
        try:
            floor_entities = get_floor_entities_summary(effective_default)
        except Exception:
            floor_entities = []

    system_prompt = build_system_prompt(
        default_floor=effective_default,
        pending_context=pending_context,
        floor_entities=floor_entities,
    )

    if cfg.llm_provider == "cloud":
        try:
            return _reason_with_cloud_llm(
                transcript=transcript,
                effective_default=effective_default,
                system_prompt=system_prompt,
                cfg=cfg,
            )
        except Exception as cloud_exc:
            if not cfg.fallback_to_local:
                if isinstance(cloud_exc, OllamaServiceError):
                    raise
                raise OllamaServiceError(
                    detail="خطا در ارتباط با سرویس ابری هوش مصنوعی.",
                    status_code=502,
                    error_code="CLOUD_LLM_ERROR",
                    requested_model=cfg.cloud_llm_model or cfg.ollama_model,
                ) from cloud_exc

            logger.warning(
                f"Cloud LLM failed ({cloud_exc}); falling back to local Ollama ({cfg.ollama_model})..."
            )
            return _reason_with_local_ollama(
                transcript=transcript,
                effective_default=effective_default,
                system_prompt=system_prompt,
                cfg=cfg,
                fallback_used=True,
            )

    return _reason_with_local_ollama(
        transcript=transcript,
        effective_default=effective_default,
        system_prompt=system_prompt,
        cfg=cfg,
        fallback_used=False,
    )


async def warmup_local_llm() -> None:
    """Warms up local Ollama model in background when local mode or local fallback is enabled."""
    cfg = load_ai_config()
    if cfg.llm_provider != "local" and not cfg.fallback_to_local:
        logger.info("Skipping local Ollama warm-up (LLM_PROVIDER=cloud and AI_FALLBACK_TO_LOCAL=false).")
        return
    if ollama is None:
        logger.warning("Skipping local Ollama warm-up (ollama package not installed).")
        return
    try:
        logger.info(f"Warming up Ollama model '{cfg.ollama_model}' in background (keep_alive='24h')...")
        await asyncio.to_thread(
            _call_ollama,
            model=cfg.ollama_model,
            messages=[{"role": "user", "content": "سلام /no_think"}],
            keep_alive="24h",
            think=False,
            options={
                "temperature": 0.6,
                "num_ctx": 2048,
                "num_predict": 128,
            },
        )
        logger.info(f"Ollama model '{cfg.ollama_model}' warmed up and pinned in memory.")
    except Exception as exc:
        logger.warning(f"Ollama warm-up warning (will retry on first request): {exc}")


# ---------------------------------------------------------------------------
# Local Piper TTS & Cloud TTS
# ---------------------------------------------------------------------------
def _find_piper_model_files(cfg: Optional[AIProviderConfig] = None) -> Optional[Tuple[Path, Path]]:
    """Finds local Piper ONNX model and JSON config under PIPER_MODELS_DIR."""
    active_cfg = cfg or load_ai_config()
    search_dirs = [active_cfg.piper_models_dir, BASE_DIR / "storage" / "models", BASE_DIR]
    for folder in search_dirs:
        if not folder.exists():
            continue
        exact_onnx = folder / f"{active_cfg.piper_model_name}.onnx"
        exact_json = folder / f"{active_cfg.piper_model_name}.onnx.json"
        if exact_onnx.exists() and exact_json.exists():
            return exact_onnx, exact_json
        for onnx_file in sorted(folder.glob("fa_IR*.onnx")):
            json_file = Path(f"{onnx_file}.json")
            if json_file.exists():
                return onnx_file, json_file
    return None


def _get_piper_voice(cfg: Optional[AIProviderConfig] = None) -> Optional[Any]:
    global piper_voice, _piper_load_attempted
    if PiperVoice is None:
        return None
    active_cfg = cfg or load_ai_config()
    with piper_lock:
        if piper_voice is not None:
            return piper_voice
        if _piper_load_attempted:
            return None
        _piper_load_attempted = True
        model_files = _find_piper_model_files(active_cfg)
        if model_files is None:
            logger.warning(
                f"Local Piper model '{active_cfg.piper_model_name}' not found in '{active_cfg.piper_models_dir}'. "
                "Offline Piper voice will remain standby until .onnx + .onnx.json files are present."
            )
            return None
        onnx_path, json_path = model_files
        try:
            logger.info(f"Loading local Piper TTS voice '{onnx_path.name}'...")
            piper_voice = PiperVoice.load(onnx_path, config_path=json_path, use_cuda=False)
            logger.info("Local Piper TTS voice loaded successfully.")
            return piper_voice
        except Exception as exc:
            logger.exception(f"Failed to load Piper voice '{onnx_path.name}': {exc}")
            return None


def initialize_local_tts() -> bool:
    return _get_piper_voice() is not None


def _synthesize_with_piper_sync(
    text: str,
    wav_output_path: Path,
    cfg: Optional[AIProviderConfig] = None,
) -> bool:
    voice = _get_piper_voice(cfg)
    if voice is None:
        logger.error("Piper voice is unavailable; cannot synthesize speech.")
        return False
    wav_output_path.parent.mkdir(parents=True, exist_ok=True)
    try:
        with piper_lock:
            with wave.open(str(wav_output_path), "wb") as wav_file:
                voice.synthesize_wav(text, wav_file)
        return wav_output_path.exists() and wav_output_path.stat().st_size > 44
    except Exception as exc:
        logger.exception(f"Error during Piper speech synthesis: {exc}")
        return False


def get_cached_phrase_path(text: str, tts_cache_dir: Optional[Path] = None) -> Optional[Path]:
    """Returns a cached .wav or .mp3 file from TTS_CACHE_DIR if text matches a pre-cached phrase."""
    cache_dir = tts_cache_dir or load_ai_config().tts_cache_dir
    text_hash = hashlib.sha256(text.strip().encode("utf-8")).hexdigest()[:24]
    for ext in (".wav", ".mp3"):
        candidate = cache_dir / f"err_{text_hash}{ext}"
        if candidate.exists() and candidate.stat().st_size > 44:
            return candidate
    return None


def _synthesize_cloud_tts_sync(text: str, output_stem_path: Path, cfg: AIProviderConfig) -> Path:
    if not cfg.cloud_tts_base_url or not cfg.cloud_tts_api_key:
        raise RuntimeError("Cloud TTS configuration (CLOUD_TTS_BASE_URL / API_KEY) is incomplete.")

    fmt = cfg.cloud_tts_format if cfg.cloud_tts_format in ("mp3", "wav") else "mp3"
    endpoint = _build_endpoint_url(cfg.cloud_tts_base_url, "/audio/speech")
    headers = {
        "Authorization": f"Bearer {cfg.cloud_tts_api_key}",
        "Content-Type": "application/json",
    }
    payload = {
        "model": cfg.cloud_tts_model,
        "input": text,
        "voice": cfg.cloud_tts_voice,
        "response_format": fmt,
    }
    resp = requests.post(endpoint, headers=headers, json=payload, timeout=cfg.cloud_tts_timeout)
    if resp.status_code >= 400 or not resp.content:
        raise RuntimeError(f"Cloud TTS returned HTTP {resp.status_code}")

    out_path = output_stem_path.with_suffix(f".{fmt}")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(resp.content)
    if not out_path.exists() or out_path.stat().st_size <= 44:
        out_path.unlink(missing_ok=True)
        raise RuntimeError("Cloud TTS returned empty audio bytes.")
    return out_path


def _synthesize_local_piper_result(
    cleaned_text: str,
    output_stem_path: Path,
    cfg: AIProviderConfig,
    fallback_used: bool = False,
) -> Dict[str, Any]:
    wav_path = output_stem_path.with_suffix(".wav")
    try:
        piper_ok = _synthesize_with_piper_sync(cleaned_text, wav_path, cfg)
        if piper_ok and wav_path.exists() and wav_path.stat().st_size > 44:
            return {
                "ok": True,
                "engine": "piper-offline",
                "provider": "local",
                "fallback_used": fallback_used,
                "voice": cfg.piper_model_name,
                "path": wav_path,
                "fallback_message": None,
                "error": None,
            }
        logger.warning(f"Piper TTS synthesis failed for: {cleaned_text}")
    except Exception as piper_exc:
        logger.exception(f"Piper offline TTS failed: {piper_exc}")
        try:
            wav_path.unlink(missing_ok=True)
        except OSError:
            pass

    return {
        "ok": False,
        "engine": "none",
        "provider": "local",
        "fallback_used": fallback_used,
        "voice": cfg.piper_model_name,
        "path": None,
        "fallback_message": TTS_UNAVAILABLE_MESSAGE,
        "error": "Piper voice unavailable or synthesis failed",
    }


async def synthesize_speech(
    text: str,
    output_stem_path: Path,
    allow_cache_hit: bool = True,
) -> Dict[str, Any]:
    """
    Unified Persian TTS entrypoint:
    1. Instant disk cache hit for pre-cached common phrases (.wav / .mp3).
    2. Cloud TTS (/audio/speech) when TTS_PROVIDER=cloud, with automatic local Piper fallback.
    3. Local offline Piper TTS (fa_IR-amir-medium) when TTS_PROVIDER=local.
    """
    cfg = load_ai_config()
    cleaned_text = (text or "").strip()
    if not cleaned_text:
        return {
            "ok": False,
            "engine": "none",
            "provider": cfg.tts_provider,
            "fallback_used": False,
            "voice": cfg.piper_model_name,
            "path": None,
            "fallback_message": TTS_UNAVAILABLE_MESSAGE,
            "error": "Empty TTS input text",
        }

    if allow_cache_hit:
        cached = get_cached_phrase_path(cleaned_text, cfg.tts_cache_dir)
        if cached is not None:
            dest_path = output_stem_path.with_suffix(cached.suffix)
            dest_path.parent.mkdir(parents=True, exist_ok=True)
            await asyncio.to_thread(shutil.copyfile, cached, dest_path)
            return {
                "ok": True,
                "engine": "disk-cache",
                "provider": "cache",
                "fallback_used": False,
                "voice": f"cached:{cached.suffix.lstrip('.')}",
                "path": dest_path,
                "fallback_message": None,
                "error": None,
            }

    if cfg.tts_provider == "cloud":
        try:
            cloud_path = await asyncio.to_thread(
                _synthesize_cloud_tts_sync, cleaned_text, output_stem_path, cfg
            )
            return {
                "ok": True,
                "engine": "cloud-tts",
                "provider": "cloud",
                "fallback_used": False,
                "voice": cfg.cloud_tts_voice,
                "path": cloud_path,
                "fallback_message": None,
                "error": None,
            }
        except Exception as cloud_exc:
            if not cfg.fallback_to_local:
                return {
                    "ok": False,
                    "engine": "none",
                    "provider": "cloud",
                    "fallback_used": False,
                    "voice": cfg.cloud_tts_voice,
                    "path": None,
                    "fallback_message": TTS_UNAVAILABLE_MESSAGE,
                    "error": str(cloud_exc),
                }
            logger.warning(f"Cloud TTS failed ({cloud_exc}); falling back to local Piper TTS...")
            return await asyncio.to_thread(
                _synthesize_local_piper_result, cleaned_text, output_stem_path, cfg, True
            )

    return await asyncio.to_thread(
        _synthesize_local_piper_result, cleaned_text, output_stem_path, cfg, False
    )


async def prewarm_common_error_tts_cache() -> None:
    """Pre-caches common Persian error responses on disk using 100% offline local Piper TTS."""
    cfg = load_ai_config()
    cfg.tts_cache_dir.mkdir(parents=True, exist_ok=True)
    for key, phrase in COMMON_ERROR_TTS_PHRASES.items():
        if get_cached_phrase_path(phrase, cfg.tts_cache_dir) is not None:
            continue
        text_hash = hashlib.sha256(phrase.strip().encode("utf-8")).hexdigest()[:24]
        stem = cfg.tts_cache_dir / f"err_{text_hash}"
        wav_candidate = stem.with_suffix(".wav")
        try:
            piper_ok = await asyncio.to_thread(_synthesize_with_piper_sync, phrase, wav_candidate, cfg)
            if piper_ok:
                logger.info(f"Pre-cached error TTS '{key}' via local Piper -> {wav_candidate.name}")
        except Exception as exc:
            logger.warning(f"Failed to pre-cache error TTS '{key}' via Piper: {exc}")
