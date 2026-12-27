import asyncio
import logging
import re
from typing import Any, Dict, List, Optional, Tuple

import httpx

try:
    from app.ai_provider import (
        LLMServiceError,
        parse_llm_decision,
        sanitize_chat_reply,
    )
    from app.ha_client import ALLOWED_DOMAINS, HAServiceError, get_floor_entities_summary
    from app.settings import Settings, get_settings, get_shared_httpx_client
except ImportError:
    from ai_provider import LLMServiceError, parse_llm_decision, sanitize_chat_reply  # type: ignore
    from ha_client import ALLOWED_DOMAINS, HAServiceError, get_floor_entities_summary  # type: ignore
    from settings import Settings, get_settings, get_shared_httpx_client  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.LLMService")

_EMOJI_RE = re.compile(
    "["
    "\U0001F300-\U0001F9FF"
    "\U0001FA00-\U0001FAFF"
    "\u2600-\u27BF"
    "\u200d"
    "\ufe0f"
    "]+",
    flags=re.UNICODE,
)


def clean_speech_text(text: str) -> str:
    """Strips Markdown formatting and emojis so output is clean and natural for TTS."""
    if not text:
        return ""
    cleaned = re.sub(r"[`*_~#>]+", "", text)
    cleaned = _EMOJI_RE.sub("", cleaned)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    return sanitize_chat_reply(cleaned) if cleaned else ""


def build_cloud_voice_prompt(
    default_floor: int = 1,
    pending_context: Optional[str] = None,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
    ha_error: Optional[str] = None,
) -> str:
    effective_floor = int(default_floor) if int(default_floor) in range(1, 101) else 1
    ctx = f" (زمینه اقدام قبلی: {pending_context.strip()})" if pending_context and pending_context.strip() else ""

    if floor_entities is None and not ha_error:
        try:
            floor_entities = get_floor_entities_summary(effective_floor)
        except Exception:
            floor_entities = []

    controllable_lines: List[str] = []
    sensor_lines: List[str] = []
    for e in (floor_entities or []):
        eid = str(e.get("entity_id") or "").strip()
        domain = str(e.get("domain") or "").strip().lower()
        if not eid:
            continue
        fn = str(e.get("friendly_name") or eid).strip()
        st = str(e.get("state_display") or e.get("state") or "unknown").strip()
        if domain in ALLOWED_DOMAINS:
            controllable_lines.append(f"- {fn} | entity_id={eid} | domain={domain} | state={st}")
        elif domain in ("sensor", "binary_sensor"):
            sensor_lines.append(f"- {fn} | entity_id={eid} | domain={domain} | state={st}")

    if ha_error:
        devices_block = (
            f"وضعیت سیستم هوشمند طبقه {effective_floor}: قطع/غیرقابل دسترس ({ha_error}).\n"
            "اگر کاربر وضعیت یا کنترل دستگاهی را خواست، به هیچ وجه پاسخ ساختگی نده و صادقانه بگو ارتباط با سیستم هوشمند این طبقه قطع است."
        )
    else:
        parts: List[str] = []
        if controllable_lines:
            parts.append("تجهیزات قابل کنترل:\n" + "\n".join(controllable_lines[:60]))
        if sensor_lines:
            parts.append("سنسورها و وضعیت‌های قابل خواندن:\n" + "\n".join(sensor_lines[:30]))
        devices_block = (
            "\n\n".join(parts)
            if parts
            else f"(در حال حاضر دستگاهی برای طبقه {effective_floor} ثبت نشده است)"
        )

    return (
        f"تو آوا هستی، دستیار صوتی محاوره‌ای و مودب ساختمان هوشمند (طبقه فعلی کاربر: {effective_floor}){ctx}.\n"
        "قانون پاسخ صوتی: پاسخ‌هایت بسیار کوتاه، طبیعی و محاوره‌ای به فارسی باشد (حداکثر ۱ تا ۲ جمله)، "
        "بدون هیچ مارک‌داون، بولت، ستاره یا ایموجی تا برای تبدیل به صدا آماده باشد.\n"
        f"لیست دستگاه‌های واقعی و مجاز طبقه {effective_floor} (فقط همین طبقه):\n{devices_block}\n\n"
        "سرویس‌های مجاز برای کنترل:\n"
        "- light, switch, fan, input_boolean: turn_on | turn_off | toggle\n"
        "- cover: open_cover | close_cover | stop_cover (یا data: {\"position\": 0..100})\n"
        "- climate: turn_on | turn_off | set_temperature (data: {\"temperature\": عدد}) | set_hvac_mode (data: {\"hvac_mode\": \"cool|heat|auto|off\"})\n"
        "- number, input_number: set_value (data: {\"value\": عدد})\n"
        "- select: select_option (data: {\"option\": \"...\"})\n"
        "- scene, script: turn_on\n\n"
        "فرمت خروجی الزامی (فقط یک JSON معتبر بدون متن اضافه):\n"
        f'- اگر دستور کنترل دستگاه موجود در لیست بالاست: {{"intent": "iot_action", "initial_reply": "پاسخ کوتاه فارسی", "ha_action": {{"domain": "...", "service": "...", "entity_id": "<دقیقاً از لیست بالا>", "floor": {effective_floor}, "data": {{}}}}}}\n'
        '- اگر کاربر فقط وضعیت/مقدار دستگاه یا سنسوری را می‌پرسد (Read)، با intent="chat" مقدار واقعی state از لیست بالا را کوتاه و فارسی بگو.\n'
        '- هرگز entity_id خیالی نساز و فقط از تجهیزات همین طبقه استفاده کن؛ اگر دستگاهی موجود نبود یا ارتباط طبقه قطع بود، با intent="chat" کوتاه توضیح بده.\n'
        '- اگر گفت‌وگوی عادی یا پرسش است: {"intent": "chat", "reply": "پاسخ کوتاه فارسی (۱ تا ۲ جمله، بدون مارک‌داون و ایموجی)"}'
    )


async def _call_gemini_generate(
    *,
    system_prompt: str,
    user_text: str,
    settings: Settings,
    response_json: bool = True,
) -> str:
    if not settings.GEMINI_API_KEY:
        raise LLMServiceError("GEMINI_API_KEY is missing", status_code=401, error_code="GEMINI_API_KEY_MISSING")

    url = (
        f"https://generativelanguage.googleapis.com/v1beta/models/"
        f"{settings.GEMINI_LLM_MODEL}:generateContent"
    )
    headers = {
        "x-goog-api-key": settings.GEMINI_API_KEY,
        "Content-Type": "application/json",
    }
    gen_cfg: Dict[str, Any] = {"temperature": 0.3}
    if response_json:
        gen_cfg["responseMimeType"] = "application/json"
    body: Dict[str, Any] = {
        "system_instruction": {"parts": [{"text": system_prompt}]},
        "contents": [{"role": "user", "parts": [{"text": user_text}]}],
        "generationConfig": gen_cfg,
    }

    client = get_shared_httpx_client(settings)
    resp = await client.post(url, headers=headers, json=body)

    if resp.status_code >= 400:
        raise LLMServiceError(
            detail=f"Gemini HTTP {resp.status_code}: {resp.text[:350].strip()}",
            status_code=resp.status_code,
            error_code="GEMINI_HTTP_ERROR",
            requested_model=settings.GEMINI_LLM_MODEL,
        )

    data = resp.json()
    candidates = data.get("candidates") or []
    if not candidates:
        raise LLMServiceError("Gemini returned no candidates", status_code=502, error_code="GEMINI_EMPTY")
    parts = ((candidates[0].get("content") or {}).get("parts")) or []
    text_out = "".join(str(p.get("text") or "") for p in parts).strip()
    if not text_out:
        raise LLMServiceError("Gemini returned empty text", status_code=502, error_code="GEMINI_EMPTY")
    return text_out


async def _call_groq_chat(
    *,
    system_prompt: str,
    user_text: str,
    settings: Settings,
) -> str:
    if not settings.GROQ_API_KEY:
        raise LLMServiceError("GROQ_API_KEY is missing", status_code=503, error_code="GROQ_API_KEY_MISSING")

    url = f"{settings.GROQ_BASE_URL}/chat/completions"
    headers = {
        "Authorization": f"Bearer {settings.GROQ_API_KEY}",
        "Content-Type": "application/json",
    }
    body: Dict[str, Any] = {
        "model": settings.GROQ_LLM_MODEL,
        "temperature": 0.3,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_text},
        ],
    }

    client = get_shared_httpx_client(settings)
    resp = await client.post(url, headers=headers, json=body)

    if resp.status_code >= 400:
        raise LLMServiceError(
            detail=f"Groq LLM HTTP {resp.status_code}: {resp.text[:350].strip()}",
            status_code=resp.status_code,
            error_code="GROQ_LLM_HTTP_ERROR",
            requested_model=settings.GROQ_LLM_MODEL,
        )

    data = resp.json()
    choices = data.get("choices") or []
    if not choices:
        raise LLMServiceError("Groq returned empty choices", status_code=502, error_code="GROQ_LLM_EMPTY")
    msg = choices[0].get("message") or {}
    content = str(msg.get("content") or "").strip()
    if not content:
        raise LLMServiceError("Groq returned empty message content", status_code=502, error_code="GROQ_LLM_EMPTY")
    return content


async def generate_chat_reply_with_fallback(
    user_text: str,
    *,
    system_prompt: Optional[str] = None,
    settings: Optional[Settings] = None,
) -> Tuple[str, str, str]:
    """Direct text helper returning (reply_text, provider_used, model_used) with Gemini->Groq fallback."""
    cfg = settings or get_settings()
    sys_prompt = system_prompt or (
        "تو آوا، دستیار صوتی ساختمان هوشمند هستی. به فارسی محاوره‌ای، مودبانه و بسیار کوتاه (حداکثر ۱ تا ۲ جمله) "
        "پاسخ بده. هیچ مارک‌داون، ستاره یا ایموجی ننویس."
    )

    raw_text: Optional[str] = None
    provider_used = cfg.LLM_PROVIDER
    model_used = cfg.GEMINI_LLM_MODEL if cfg.LLM_PROVIDER == "gemini" else cfg.GROQ_LLM_MODEL

    if cfg.LLM_PROVIDER == "gemini":
        try:
            raw_text = await _call_gemini_generate(
                system_prompt=sys_prompt,
                user_text=user_text,
                settings=cfg,
                response_json=False,
            )
            provider_used = "gemini"
            model_used = cfg.GEMINI_LLM_MODEL
        except Exception as gem_exc:
            logger.warning(
                f"[LLM] Primary Gemini ({cfg.GEMINI_LLM_MODEL}) failed ({gem_exc}); "
                f"falling back automatically to {cfg.GROQ_LLM_MODEL} at {cfg.GROQ_BASE_URL}"
            )
            raw_text = await _call_groq_chat(system_prompt=sys_prompt, user_text=user_text, settings=cfg)
            provider_used = "groq_fallback"
            model_used = cfg.GROQ_LLM_MODEL
    else:
        raw_text = await _call_groq_chat(system_prompt=sys_prompt, user_text=user_text, settings=cfg)
        provider_used = cfg.LLM_PROVIDER
        model_used = cfg.GROQ_LLM_MODEL

    return clean_speech_text(raw_text), provider_used, model_used


async def generate_intent_cloud(
    transcript: str,
    default_floor: int = 1,
    pending_context: Optional[str] = None,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
    settings: Optional[Settings] = None,
    ha_error: Optional[str] = None,
) -> Dict[str, Any]:
    """Async cloud LLM reasoning (Gemini primary -> Groq fallback) preserving HA + floor isolation."""
    cfg = settings or get_settings()
    resolved_entities = floor_entities
    resolved_ha_error = ha_error
    if resolved_entities is None and not resolved_ha_error:
        try:
            resolved_entities = await asyncio.to_thread(
                get_floor_entities_summary,
                int(default_floor) if int(default_floor) in range(1, 101) else 1,
                raise_on_error=True,
            )
        except HAServiceError as ha_exc:
            resolved_entities = []
            resolved_ha_error = ha_exc.detail
        except Exception as exc:
            resolved_entities = []
            resolved_ha_error = str(exc)

    system_prompt = build_cloud_voice_prompt(
        default_floor=default_floor,
        pending_context=pending_context,
        floor_entities=resolved_entities,
        ha_error=resolved_ha_error,
    )

    raw_content: Optional[str] = None
    provider_used = cfg.LLM_PROVIDER
    model_used = cfg.GEMINI_LLM_MODEL if cfg.LLM_PROVIDER == "gemini" else cfg.GROQ_LLM_MODEL

    if cfg.LLM_PROVIDER == "gemini":
        try:
            raw_content = await _call_gemini_generate(
                system_prompt=system_prompt,
                user_text=transcript,
                settings=cfg,
            )
            provider_used = "gemini"
            model_used = cfg.GEMINI_LLM_MODEL
        except Exception as gem_exc:
            logger.warning(
                f"[LLM] Primary Gemini ({cfg.GEMINI_LLM_MODEL}) failed ({gem_exc}); "
                f"falling back automatically to Groq ({cfg.GROQ_LLM_MODEL})"
            )
            try:
                raw_content = await _call_groq_chat(
                    system_prompt=system_prompt,
                    user_text=transcript,
                    settings=cfg,
                )
                provider_used = "groq_fallback"
                model_used = cfg.GROQ_LLM_MODEL
            except Exception as groq_exc:
                logger.error(f"[LLM] Fallback Groq ({cfg.GROQ_LLM_MODEL}) also failed: {groq_exc}")
                raise LLMServiceError(
                    detail=f"سرویس هوش مصنوعی (Gemini و Fallback Groq) در دسترس نیست: {groq_exc}",
                    status_code=502,
                    error_code="LLM_ALL_PROVIDERS_FAILED",
                    requested_model=cfg.GROQ_LLM_MODEL,
                ) from groq_exc
    else:
        try:
            raw_content = await _call_groq_chat(
                system_prompt=system_prompt,
                user_text=transcript,
                settings=cfg,
            )
            provider_used = cfg.LLM_PROVIDER
            model_used = cfg.GROQ_LLM_MODEL
        except Exception as exc:
            logger.error(f"[LLM] Provider '{cfg.LLM_PROVIDER}' failed: {exc}")
            raise LLMServiceError(
                detail=f"خطا در سرویس هوش مصنوعی ({cfg.LLM_PROVIDER}): {exc}",
                status_code=502,
                error_code="LLM_PROVIDER_ERROR",
                requested_model=cfg.GROQ_LLM_MODEL,
            ) from exc

    decision = parse_llm_decision(
        raw_content=raw_content,
        transcript=transcript,
        effective_default=default_floor,
        model_used=model_used,
        provider_used=provider_used,
    )
    if decision.get("intent") == "chat" and decision.get("reply"):
        decision["reply"] = clean_speech_text(str(decision["reply"]))
    if decision.get("initial_reply"):
        decision["initial_reply"] = clean_speech_text(str(decision["initial_reply"]))
    return decision
