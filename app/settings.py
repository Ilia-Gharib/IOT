import asyncio
import os
from pathlib import Path
from typing import Any, Dict, Optional, Tuple
from weakref import WeakKeyDictionary

import httpx
from dotenv import load_dotenv
from pydantic import BaseModel

BASE_DIR = Path(__file__).resolve().parent.parent
_ENV_PATH = BASE_DIR / ".env"


class Settings(BaseModel):
    """Application settings loaded safely from .env and environment variables."""

    APP_MODE: str = "cloud_test"

    # STT (Groq Whisper / OpenAI-compatible)
    GROQ_API_KEY: str = ""
    GROQ_BASE_URL: str = "https://api.groq.com/openai/v1"
    STT_MODEL: str = "whisper-large-v3-turbo"

    # LLM (Primary: Gemini, Fallback: Groq / OpenJarvis OpenAI-compatible)
    LLM_PROVIDER: str = "groq"
    GEMINI_API_KEY: str = ""
    GEMINI_LLM_MODEL: str = "gemini-3.5-flash-lite"
    GROQ_LLM_MODEL: str = "openai/gpt-oss-120b"

    # TTS (ElevenLabs)
    ELEVENLABS_API_KEY: str = ""
    ELEVENLABS_MODEL_ID: str = "eleven_flash_v2_5"
    ELEVENLABS_VOICE_ID: str = "EXAVITQu4vr4xnSDxMaL"

    # Timeouts & Proxy
    CLOUD_HTTP_TIMEOUT_SECONDS: float = 25.0

    @classmethod
    def from_env(cls, reload_dotenv: bool = False) -> "Settings":
        if reload_dotenv and _ENV_PATH.exists():
            load_dotenv(dotenv_path=_ENV_PATH, override=False)
        return cls(
            APP_MODE=os.getenv("APP_MODE", "cloud_test").strip() or "cloud_test",
            GROQ_API_KEY=os.getenv("GROQ_API_KEY", "").strip(),
            GROQ_BASE_URL=(os.getenv("GROQ_BASE_URL", "https://api.groq.com/openai/v1").strip() or "https://api.groq.com/openai/v1").rstrip("/"),
            STT_MODEL=os.getenv("STT_MODEL", "whisper-large-v3-turbo").strip() or "whisper-large-v3-turbo",
            LLM_PROVIDER=(os.getenv("LLM_PROVIDER", "groq").strip().lower() or "groq"),
            GEMINI_API_KEY=os.getenv("GEMINI_API_KEY", "").strip(),
            GEMINI_LLM_MODEL=os.getenv("GEMINI_LLM_MODEL", "gemini-3.5-flash-lite").strip() or "gemini-3.5-flash-lite",
            GROQ_LLM_MODEL=os.getenv("GROQ_LLM_MODEL", "openai/gpt-oss-120b").strip() or "openai/gpt-oss-120b",
            ELEVENLABS_API_KEY=os.getenv("ELEVENLABS_API_KEY", "").strip(),
            ELEVENLABS_MODEL_ID=os.getenv("ELEVENLABS_MODEL_ID", "eleven_flash_v2_5").strip() or "eleven_flash_v2_5",
            ELEVENLABS_VOICE_ID=os.getenv("ELEVENLABS_VOICE_ID", "EXAVITQu4vr4xnSDxMaL").strip() or "EXAVITQu4vr4xnSDxMaL",
            CLOUD_HTTP_TIMEOUT_SECONDS=float(os.getenv("CLOUD_HTTP_TIMEOUT_SECONDS", "25.0") or 25.0),
        )


def resolve_cloud_proxy_url() -> Optional[str]:
    """Resolves outbound proxy only if local proxy port is active and no TUN VPN is overriding it."""
    try:
        from app.config import resolve_gemini_proxy
        return resolve_gemini_proxy()
    except Exception:
        try:
            from config import resolve_gemini_proxy  # type: ignore
            return resolve_gemini_proxy()
        except Exception:
            return None


def get_settings(reload_dotenv: bool = False) -> Settings:
    return Settings.from_env(reload_dotenv=reload_dotenv)


_LOOP_CLIENTS: "WeakKeyDictionary[asyncio.AbstractEventLoop, Dict[Tuple[str, float], httpx.AsyncClient]]" = (
    WeakKeyDictionary()
)


def get_shared_httpx_client(settings: Settings) -> httpx.AsyncClient:
    """Returns a per-event-loop pooled httpx.AsyncClient keyed by (proxy, timeout)."""
    loop = asyncio.get_running_loop()
    proxy_url = resolve_cloud_proxy_url() or ""
    timeout_val = float(settings.CLOUD_HTTP_TIMEOUT_SECONDS)
    key = (proxy_url, timeout_val)

    per_loop = _LOOP_CLIENTS.get(loop)
    if per_loop is None:
        per_loop = {}
        _LOOP_CLIENTS[loop] = per_loop

    client = per_loop.get(key)
    if client is None or client.is_closed:
        kwargs: Dict[str, Any] = {
            "timeout": timeout_val,
            "limits": httpx.Limits(max_connections=20, max_keepalive_connections=10),
        }
        if proxy_url:
            kwargs["proxy"] = proxy_url
        else:
            kwargs["trust_env"] = False
        client = httpx.AsyncClient(**kwargs)
        per_loop[key] = client
    return client
