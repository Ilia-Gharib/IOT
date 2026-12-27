import asyncio
import logging
import mimetypes
from pathlib import Path
from typing import Optional

import httpx

try:
    from app.ai_provider import STTServiceError
    from app.settings import Settings, get_settings, get_shared_httpx_client
except ImportError:
    from ai_provider import STTServiceError  # type: ignore
    from settings import Settings, get_settings, get_shared_httpx_client  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.STTService")


async def transcribe_audio_cloud(
    audio_path: Optional[Path] = None,
    settings: Optional[Settings] = None,
    *,
    audio_bytes: Optional[bytes] = None,
    filename: str = "audio.wav",
) -> str:
    """Async Groq Whisper STT over multipart/form-data (supports file Path or in-memory bytes)."""
    cfg = settings or get_settings()
    if not cfg.GROQ_API_KEY:
        raise STTServiceError(
            detail="کلید GROQ_API_KEY در تنظیمات محیطی ثبت نشده است.",
            status_code=503,
            error_code="GROQ_API_KEY_MISSING",
        )

    if audio_bytes is not None:
        if len(audio_bytes) == 0:
            raise STTServiceError(
                detail="فایل صوتی ورودی برای تبدیل به متن خالی یا نامعتبر است.",
                status_code=400,
                error_code="EMPTY_AUDIO_FILE",
            )
        file_name = filename
        payload_bytes = audio_bytes
        mime_type, _ = mimetypes.guess_type(file_name)
    else:
        if audio_path is None or not audio_path.exists() or audio_path.stat().st_size == 0:
            raise STTServiceError(
                detail="فایل صوتی ورودی برای تبدیل به متن خالی یا نامعتبر است.",
                status_code=400,
                error_code="EMPTY_AUDIO_FILE",
            )
        file_name = audio_path.name
        mime_type, _ = mimetypes.guess_type(str(audio_path))
        payload_bytes = await asyncio.to_thread(audio_path.read_bytes)

    endpoint = f"{cfg.GROQ_BASE_URL}/audio/transcriptions"
    content_type = mime_type or "audio/mpeg"

    headers = {"Authorization": f"Bearer {cfg.GROQ_API_KEY}"}
    files = {"file": (file_name, payload_bytes, content_type)}
    data = {
        "model": cfg.STT_MODEL,
        "language": "fa",
        "response_format": "json",
    }

    try:
        client = get_shared_httpx_client(cfg)
        resp = await client.post(endpoint, headers=headers, files=files, data=data)
    except httpx.TimeoutException as exc:
        logger.error(f"[STT] Groq Whisper timeout after {cfg.CLOUD_HTTP_TIMEOUT_SECONDS}s: {exc}")
        raise STTServiceError(
            detail="زمان پاسخگویی سرویس تبدیل گفتار به متن (Groq STT) به پایان رسید.",
            status_code=504,
            error_code="STT_TIMEOUT",
        ) from exc
    except httpx.HTTPError as exc:
        logger.error(f"[STT] Groq Whisper network error: {exc}")
        raise STTServiceError(
            detail=f"خطای شبکه در ارتباط با سرویس Groq STT: {exc}",
            status_code=502,
            error_code="STT_NETWORK_ERROR",
        ) from exc

    if resp.status_code >= 400:
        err_text = resp.text[:400].strip()
        logger.error(f"[STT] Groq Whisper HTTP {resp.status_code}: {err_text}")
        raise STTServiceError(
            detail=f"خطای سرویس Groq STT (کد {resp.status_code}): {err_text}",
            status_code=502 if resp.status_code >= 500 else resp.status_code,
            error_code="STT_UPSTREAM_ERROR",
        )

    try:
        payload = resp.json()
    except Exception as exc:
        logger.error(f"[STT] Invalid JSON from Groq Whisper: {resp.text[:300]}")
        raise STTServiceError(
            detail="پاسخ نامعتبر از سرویس Groq STT دریافت شد.",
            status_code=502,
            error_code="STT_INVALID_RESPONSE",
        ) from exc

    transcript = str(payload.get("text") or "").strip()
    if not transcript:
        logger.warning(f"[STT] Empty Persian transcript returned by {cfg.STT_MODEL} (file={file_name}).")
        return ""

    logger.info(f"[STT] Groq ({cfg.STT_MODEL}) transcribed {len(payload_bytes)}B -> '{transcript}'")
    return transcript
