import json
import logging
import math
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from pydantic import ValidationError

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
    "پاسخ متنی آماده است؛ سرویس صوتی ابری هنوز پیکربندی نشده است."
)

COMMON_ERROR_TTS_PHRASES: Dict[str, str] = {
    "ha_offline": HA_OFFLINE_PERSIAN_MESSAGE,
    "llm_offline": "سرویس پردازش هوش مصنوعی هنوز پیکربندی نشده یا در دسترس نیست.",
    "floor_forbidden": "شما مجاز به کنترل تجهیزات این طبقه نیستید.",
    "empty_transcript": "صدایی تشخیص داده نشد. لطفاً واضح‌تر صحبت کنید.",
    "stt_error": "خطا در تبدیل گفتار به متن. لطفاً دوباره صحبت کنید.",
}


# ---------------------------------------------------------------------------
# Exceptions
# ---------------------------------------------------------------------------
class STTServiceError(Exception):
    def __init__(self, detail: str, status_code: int = 503, error_code: str = "STT_ERROR") -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code
        self.error_code = error_code


class LLMServiceError(Exception):
    def __init__(
        self,
        detail: str,
        status_code: int = 503,
        error_code: str = "LLM_ERROR",
        requested_model: Optional[str] = None,
        available_models: Optional[List[str]] = None,
    ) -> None:
        super().__init__(detail)
        self.status_code = status_code
        self.detail = detail
        self.error_code = error_code
        self.requested_model = requested_model
        self.available_models = list(available_models) if available_models is not None else []


# ---------------------------------------------------------------------------
# Prompt Building, Normalization & JSON Decision Parsing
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


def parse_llm_decision(
    raw_content: str,
    transcript: str,
    effective_default: int,
    model_used: str,
    provider_used: str = "cloud",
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

    if domain_val in ("number", "input_number"):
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
    }


# ---------------------------------------------------------------------------
# Cloud AI Entrypoints (Clean baseline ready for Phase 2 Cloud AI integration)
# ---------------------------------------------------------------------------
def transcribe_audio(audio_path: Path) -> str:
    """Cloud STT entrypoint placeholder until Phase 2 cloud speech engine is connected."""
    raise STTServiceError(
        detail="سرویس ابری تبدیل گفتار به متن هنوز متصل نشده است.",
        status_code=503,
        error_code="AI_PROVIDER_NOT_CONFIGURED",
    )


def generate_intent(
    transcript: str,
    default_floor: int = 1,
    pending_context: Optional[str] = None,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """Cloud LLM reasoning entrypoint placeholder until Phase 2 cloud AI is connected."""
    raise LLMServiceError(
        detail="سرویس پردازش هوشمند ابری هنوز متصل نشده است.",
        status_code=503,
        error_code="AI_PROVIDER_NOT_CONFIGURED",
    )


async def synthesize_speech(
    text: str,
    output_stem_path: Path,
    allow_cache_hit: bool = True,
) -> Dict[str, Any]:
    """Cloud TTS entrypoint placeholder until Phase 2 cloud voice output is connected."""
    return {
        "ok": False,
        "engine": "none",
        "provider": "unconfigured",
        "fallback_used": False,
        "voice": None,
        "path": None,
        "fallback_message": TTS_UNAVAILABLE_MESSAGE,
        "error": "Cloud TTS provider not configured",
    }
