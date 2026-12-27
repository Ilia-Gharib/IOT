import asyncio
import hashlib
import logging
from collections import OrderedDict
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

import httpx

try:
    from app.settings import Settings, get_settings, get_shared_httpx_client
except ImportError:
    from settings import Settings, get_settings, get_shared_httpx_client  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.TTSService")
_TTS_MEM_CACHE: "OrderedDict[Tuple[str, str, str, str], bytes]" = OrderedDict()
_TTS_MEM_CACHE_MAX = 32


class TTSServiceError(Exception):
    def __init__(self, detail: str, status_code: int = 502, error_code: str = "TTS_ERROR") -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code
        self.error_code = error_code


_FREE_PREMADE_FALLBACK_VOICE_ID = "EXAVITQu4vr4xnSDxMaL"  # Sarah (premade, supported on Free tier)


async def _post_elevenlabs_tts(
    *,
    voice_id: str,
    text: str,
    cfg: Settings,
    output_format: Optional[str] = None,
) -> httpx.Response:
    url = f"https://api.elevenlabs.io/v1/text-to-speech/{voice_id}"
    if output_format:
        url = f"{url}?output_format={output_format}"
    headers = {
        "xi-api-key": cfg.ELEVENLABS_API_KEY,
        "Content-Type": "application/json",
        "Accept": "application/octet-stream" if output_format else "audio/mpeg",
    }
    body = {
        "text": text,
        "model_id": cfg.ELEVENLABS_MODEL_ID,
        "voice_settings": {
            "stability": 0.5,
            "similarity_boost": 0.75,
        },
    }
    client = get_shared_httpx_client(cfg)
    return await client.post(url, headers=headers, json=body)


async def synthesize_speech_bytes(
    text: str,
    settings: Optional[Settings] = None,
    output_format: Optional[str] = None,
) -> bytes:
    """Calls ElevenLabs TTS asynchronously and returns MP3 (audio/mpeg) or raw PCM (e.g. pcm_24000) bytes."""
    cfg = settings or get_settings()
    if not cfg.ELEVENLABS_API_KEY:
        raise TTSServiceError(
            detail="کلید ELEVENLABS_API_KEY در تنظیمات محیطی ثبت نشده است.",
            status_code=503,
            error_code="ELEVENLABS_API_KEY_MISSING",
        )

    clean_text = (text or "").strip()
    if not clean_text:
        raise TTSServiceError("متن خروجی برای تبدیل به گفتار خالی است.", status_code=400, error_code="EMPTY_TTS_TEXT")

    used_voice = cfg.ELEVENLABS_VOICE_ID
    try:
        resp = await _post_elevenlabs_tts(
            voice_id=used_voice,
            text=clean_text,
            cfg=cfg,
            output_format=output_format,
        )
        if resp.status_code == 402 and used_voice != _FREE_PREMADE_FALLBACK_VOICE_ID:
            logger.warning(
                f"[TTS] ElevenLabs voice '{used_voice}' returned 402 (paid_plan_required); "
                f"falling back automatically to premade Free-tier voice '{_FREE_PREMADE_FALLBACK_VOICE_ID}'."
            )
            used_voice = _FREE_PREMADE_FALLBACK_VOICE_ID
            resp = await _post_elevenlabs_tts(
                voice_id=used_voice,
                text=clean_text,
                cfg=cfg,
                output_format=output_format,
            )
    except httpx.TimeoutException as exc:
        logger.error(f"[TTS] ElevenLabs timeout after {cfg.CLOUD_HTTP_TIMEOUT_SECONDS}s: {exc}")
        raise TTSServiceError(
            detail="زمان پاسخگویی سرویس تبدیل متن به گفتار (ElevenLabs) به پایان رسید.",
            status_code=504,
            error_code="TTS_TIMEOUT",
        ) from exc
    except httpx.HTTPError as exc:
        logger.error(f"[TTS] ElevenLabs network error: {exc}")
        raise TTSServiceError(
            detail=f"خطای شبکه در ارتباط با ElevenLabs TTS: {exc}",
            status_code=502,
            error_code="TTS_NETWORK_ERROR",
        ) from exc

    if resp.status_code >= 400:
        err_text = resp.text[:400].strip()
        logger.error(f"[TTS] ElevenLabs HTTP {resp.status_code}: {err_text}")
        raise TTSServiceError(
            detail=f"خطای ElevenLabs TTS (کد {resp.status_code}): {err_text}",
            status_code=502 if resp.status_code >= 500 else resp.status_code,
            error_code="TTS_UPSTREAM_ERROR",
        )

    audio_bytes = resp.content
    if not audio_bytes:
        logger.error("[TTS] ElevenLabs returned empty MP3 bytes")
        raise TTSServiceError("خروجی صوتی ElevenLabs خالی بود.", status_code=502, error_code="TTS_EMPTY_AUDIO")

    logger.info(
        f"[TTS] ElevenLabs ({cfg.ELEVENLABS_MODEL_ID}, voice={used_voice}, format={output_format or 'mp3'}) "
        f"synthesized {len(audio_bytes)} bytes."
    )
    return audio_bytes


async def synthesize_speech_cloud(
    text: str,
    output_stem_path: Path,
    allow_cache_hit: bool = True,
    settings: Optional[Settings] = None,
) -> Dict[str, Any]:
    """Synthesizes ElevenLabs MP3 audio and persists it to <output_stem_path>.mp3."""
    cfg = settings or get_settings()
    try:
        clean_text = (text or "").strip()
        key_hash = hashlib.sha256(cfg.ELEVENLABS_API_KEY.encode("utf-8")).hexdigest()[:8] if cfg.ELEVENLABS_API_KEY else ""
        cache_key = (key_hash, cfg.ELEVENLABS_MODEL_ID, cfg.ELEVENLABS_VOICE_ID, clean_text)
        audio_bytes: Optional[bytes] = None
        if allow_cache_hit and clean_text and len(clean_text) <= 220:
            cached = _TTS_MEM_CACHE.get(cache_key)
            if cached is not None:
                _TTS_MEM_CACHE.move_to_end(cache_key)
                audio_bytes = cached
        if audio_bytes is None:
            audio_bytes = await synthesize_speech_bytes(text, settings=cfg)
            if allow_cache_hit and clean_text and len(clean_text) <= 220 and len(audio_bytes) <= 262144:
                _TTS_MEM_CACHE[cache_key] = audio_bytes
                _TTS_MEM_CACHE.move_to_end(cache_key)
                while len(_TTS_MEM_CACHE) > _TTS_MEM_CACHE_MAX:
                    _TTS_MEM_CACHE.popitem(last=False)
        mp3_path = output_stem_path.with_suffix(".mp3")
        mp3_path.parent.mkdir(parents=True, exist_ok=True)
        await asyncio.to_thread(mp3_path.write_bytes, audio_bytes)
        return {
            "ok": True,
            "engine": cfg.ELEVENLABS_MODEL_ID,
            "provider": "elevenlabs",
            "fallback_used": False,
            "voice": cfg.ELEVENLABS_VOICE_ID,
            "path": mp3_path,
            "content_type": "audio/mpeg",
            "fallback_message": None,
            "error": None,
        }
    except TTSServiceError as exc:
        return {
            "ok": False,
            "engine": cfg.ELEVENLABS_MODEL_ID,
            "provider": "elevenlabs",
            "fallback_used": False,
            "voice": cfg.ELEVENLABS_VOICE_ID,
            "path": None,
            "status_code": exc.status_code,
            "error_code": exc.error_code,
            "fallback_message": exc.detail,
            "error": exc.detail,
        }
