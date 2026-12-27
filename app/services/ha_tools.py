import asyncio
import logging
from typing import Any, Awaitable, Callable, Dict, List, Optional

from google.genai import types

try:
    from app.auth import AuthUser, format_floor_forbidden_detail
    from app.ha_client import (
        HAServiceError,
        LLMCommandSchema,
        execute_home_assistant_service,
        get_floor_entities_summary,
    )
    from app.services.web_browser_tool import browse_web_page
except ImportError:
    from auth import AuthUser, format_floor_forbidden_detail
    from ha_client import (
        HAServiceError,
        LLMCommandSchema,
        execute_home_assistant_service,
        get_floor_entities_summary,
    )
    from services.web_browser_tool import browse_web_page

logger = logging.getLogger("SmartBuildingVoiceGateway.HATools")

ToolHandler = Callable[[Dict[str, Any], AuthUser], Awaitable[Dict[str, Any]]]


def build_ha_function_declarations(target_floor: Optional[int] = None) -> List[types.FunctionDeclaration]:
    """Builds Gemini Live FunctionDeclarations scoped to the active floor."""
    floor_hint = f"فقط طبقه {int(target_floor)}" if target_floor is not None else "طبقه مجاز کاربر"
    return [
        types.FunctionDeclaration(
            name="list_floor_devices",
            description=(
                f"دریافت لیست لحظه‌ای دستگاه‌ها، چراغ‌ها، کلیدها، ترموستات‌ها و سنسورهای "
                f"{floor_hint} به همراه وضعیت فعلی آن‌ها از Home Assistant."
            ),
            behavior=types.Behavior.NON_BLOCKING,
            parameters={
                "type": "OBJECT",
                "properties": {
                    "floor": {
                        "type": "INTEGER",
                        "description": f"شماره طبقه ({floor_hint}). در صورت عدم ارسال، همان طبقه استفاده می‌شود.",
                    }
                },
            },
        ),
        types.FunctionDeclaration(
            name="control_light_or_switch",
            description=(
                "روشن یا خاموش کردن و تغییر وضعیت چراغ (light)، کلید (switch) یا فن (fan) "
                "و تنظیم روشنایی یا سرعت آن در Home Assistant."
            ),
            behavior=types.Behavior.NON_BLOCKING,
            parameters={
                "type": "OBJECT",
                "properties": {
                    "entity_id": {
                        "type": "STRING",
                        "description": "شناسه دقیق تجهیز در Home Assistant (مثلاً light.living_room یا switch.kitchen_refrigerator_express_mode).",
                    },
                    "action": {
                        "type": "STRING",
                        "enum": ["turn_on", "turn_off", "toggle"],
                        "description": "عملیات مورد نظر: روشن (turn_on)، خاموش (turn_off) یا تغییر وضعیت (toggle).",
                    },
                    "floor": {
                        "type": "INTEGER",
                        "description": "شماره طبقه هدف (اختیاری؛ در صورت عدم ارسال طبقه پیش‌فرض کاربر استفاده می‌شود).",
                    },
                    "brightness_pct": {
                        "type": "INTEGER",
                        "description": "درصد روشنایی چراغ از ۰ تا ۱۰۰ (اختیاری).",
                    },
                },
                "required": ["entity_id", "action"],
            },
        ),
        types.FunctionDeclaration(
            name="control_climate",
            description=(
                "کنترل سیستم سرمایش/گرمایش، کولر، ترموستات (climate) یا تنظیم دمای عددی دستگاه‌ها "
                "(مانند یخچال/فریزر هوشمند با دامنه number)."
            ),
            behavior=types.Behavior.NON_BLOCKING,
            parameters={
                "type": "OBJECT",
                "properties": {
                    "entity_id": {
                        "type": "STRING",
                        "description": "شناسه تجهیز دما یا تهویه (مثلاً climate.main_thermostat یا number.kitchen_refrigerator_fridge_temperature).",
                    },
                    "temperature": {
                        "type": "NUMBER",
                        "description": "دمای هدف به درجه سانتی‌گراد.",
                    },
                    "hvac_mode": {
                        "type": "STRING",
                        "description": "حالت تهویه در صورت نیاز (مثلاً cool، heat، auto، off).",
                    },
                    "action": {
                        "type": "STRING",
                        "enum": ["turn_on", "turn_off", "set_temperature", "set_hvac_mode"],
                        "description": "نوع عملیات کنترلی دما.",
                    },
                    "floor": {
                        "type": "INTEGER",
                        "description": "شماره طبقه هدف (اختیاری).",
                    },
                },
                "required": ["entity_id"],
            },
        ),
        types.FunctionDeclaration(
            name="control_cover",
            description="باز کردن، بستن، توقف یا تنظیم موقعیت پرده‌ها و کرکره‌های هوشمند (cover).",
            behavior=types.Behavior.NON_BLOCKING,
            parameters={
                "type": "OBJECT",
                "properties": {
                    "entity_id": {
                        "type": "STRING",
                        "description": "شناسه پرده در Home Assistant (مثلاً cover.living_room_curtain).",
                    },
                    "action": {
                        "type": "STRING",
                        "enum": ["open_cover", "close_cover", "stop_cover", "turn_on", "turn_off"],
                        "description": "عملیات باز کردن، بستن یا توقف پرده.",
                    },
                    "position": {
                        "type": "INTEGER",
                        "description": "موقعیت بازشدگی پرده از ۰ تا ۱۰۰ (اختیاری).",
                    },
                    "floor": {
                        "type": "INTEGER",
                        "description": "شماره طبقه هدف (اختیاری).",
                    },
                },
                "required": ["entity_id", "action"],
            },
        ),
        types.FunctionDeclaration(
            name="activate_scene",
            description="اجرای سناریوها (scene) یا اسکریپت‌های هوشمند ساختمان در Home Assistant.",
            behavior=types.Behavior.NON_BLOCKING,
            parameters={
                "type": "OBJECT",
                "properties": {
                    "entity_id": {
                        "type": "STRING",
                        "description": "شناسه سناریو یا اسکریپت (مثلاً scene.movie_night یا script.good_night).",
                    },
                    "floor": {
                        "type": "INTEGER",
                        "description": "شماره طبقه هدف (اختیاری).",
                    },
                },
                "required": ["entity_id"],
            },
        ),
        types.FunctionDeclaration(
            name="execute_home_assistant_command",
            description=(
                "اجرای عمومی سرویس روی هر تجهیز مجاز Home Assistant در دامنه‌های "
                "light، switch، climate، cover، fan، number، select، scene یا script."
            ),
            behavior=types.Behavior.NON_BLOCKING,
            parameters={
                "type": "OBJECT",
                "properties": {
                    "domain": {"type": "STRING", "description": "دامنه Home Assistant"},
                    "service": {"type": "STRING", "description": "نام سرویس Home Assistant"},
                    "entity_id": {"type": "STRING", "description": "شناسه کامل تجهیز"},
                    "floor": {"type": "INTEGER", "description": "شماره طبقه هدف (اختیاری)"},
                    "service_data": {
                        "type": "OBJECT",
                        "description": "پارامترهای اضافی سرویس مانند value، temperature یا option",
                    },
                },
                "required": ["domain", "service", "entity_id"],
            },
        ),
        types.FunctionDeclaration(
            name="browse_web_page",
            description=(
                "باز کردن و خواندن متن یک صفحه وب عمومی با مرورگر؛ فقط زمانی صدا زده شود که کاربر "
                "صراحتاً آدرس یا باز کردن یک صفحه خاص را بخواهد و جستجوی عادی کافی نباشد."
            ),
            behavior=types.Behavior.NON_BLOCKING,
            parameters={
                "type": "OBJECT",
                "properties": {
                    "url": {
                        "type": "STRING",
                        "description": "آدرس کامل صفحه وب عمومی (http یا https).",
                    }
                },
                "required": ["url"],
            },
        ),
    ]


def build_ha_live_tools(target_floor: Optional[int] = None) -> List[types.Tool]:
    return [types.Tool(function_declarations=build_ha_function_declarations(target_floor=target_floor))]


def _resolve_authorized_floor(raw_floor: Any, auth_user: AuthUser) -> int:
    if raw_floor is None or (isinstance(raw_floor, str) and not raw_floor.strip()):
        target_floor = int(auth_user.default_floor)
    else:
        try:
            target_floor = int(float(raw_floor))
        except (TypeError, ValueError) as exc:
            raise ValueError(f"شماره طبقه نامعتبر است: {raw_floor}") from exc

    allowed = set(auth_user.allowed_floors)
    if target_floor not in allowed:
        raise PermissionError(format_floor_forbidden_detail({target_floor}, auth_user.allowed_floors))
    return target_floor


async def _dispatch_ha_command(
    *,
    domain: str,
    service: str,
    entity_id: str,
    floor: int,
    service_data: Optional[Dict[str, Any]],
    auth_user: AuthUser,
    ack_message: str = "در حال اجرا...",
    success_message: str = "با موفقیت انجام شد.",
) -> Dict[str, Any]:
    cmd = LLMCommandSchema(
        floor=floor,
        domain=domain,  # type: ignore[arg-type]
        service=service,
        entity_id=entity_id,
        service_data=service_data or {},
        ack_message=ack_message,
        success_message=success_message,
    )
    ha_res = await asyncio.to_thread(
        execute_home_assistant_service,
        cmd,
        set(auth_user.allowed_floors),
    )
    return {
        "ok": True,
        "floor": floor,
        "domain": cmd.domain,
        "service": cmd.service,
        "entity_id": cmd.entity_id,
        "service_data": cmd.service_data,
        "ha_result": ha_res,
    }


async def execute_ha_tool_call(
    name: str,
    args: Optional[Dict[str, Any]],
    auth_user: AuthUser,
    custom_handlers: Optional[Dict[str, ToolHandler]] = None,
) -> Dict[str, Any]:
    """Executes a Gemini Live Home Assistant tool call asynchronously with strict floor isolation."""
    params = dict(args or {})

    if custom_handlers and name in custom_handlers:
        return await custom_handlers[name](params, auth_user)

    if name == "browse_web_page":
        url = str(params.get("url") or "").strip()
        return await browse_web_page(url)

    try:
        target_floor = _resolve_authorized_floor(params.get("floor"), auth_user)

        if name == "list_floor_devices":
            entities = await asyncio.to_thread(
                get_floor_entities_summary,
                target_floor,
                raise_on_error=True,
                use_cache=False,
            )
            return {
                "ok": True,
                "floor": target_floor,
                "count": len(entities),
                "devices": entities,
            }

        if name == "control_light_or_switch":
            entity_id = str(params.get("entity_id") or "").strip()
            domain = entity_id.split(".", 1)[0].lower() if "." in entity_id else "light"
            action = str(params.get("action") or "turn_on").strip()
            service_data: Dict[str, Any] = {}
            if params.get("brightness_pct") is not None and domain == "light":
                service_data["brightness_pct"] = int(params["brightness_pct"])
            return await _dispatch_ha_command(
                domain=domain,
                service=action,
                entity_id=entity_id,
                floor=target_floor,
                service_data=service_data,
                auth_user=auth_user,
            )

        if name == "control_climate":
            entity_id = str(params.get("entity_id") or "").strip()
            domain = entity_id.split(".", 1)[0].lower() if "." in entity_id else "climate"
            action = str(params.get("action") or "").strip()
            service_data = {}

            if domain in ("number", "input_number"):
                service = "set_value"
                if params.get("temperature") is not None:
                    service_data["value"] = float(params["temperature"])
                elif params.get("value") is not None:
                    service_data["value"] = float(params["value"])
            else:
                if action in ("turn_on", "turn_off"):
                    service = action
                elif params.get("temperature") is not None:
                    service = action or "set_temperature"
                    service_data["temperature"] = float(params["temperature"])
                elif params.get("hvac_mode") is not None:
                    service = action or "set_hvac_mode"
                    service_data["hvac_mode"] = str(params["hvac_mode"]).strip()
                else:
                    service = action or "turn_on"

            return await _dispatch_ha_command(
                domain=domain,
                service=service,
                entity_id=entity_id,
                floor=target_floor,
                service_data=service_data,
                auth_user=auth_user,
            )

        if name == "control_cover":
            entity_id = str(params.get("entity_id") or "").strip()
            action = str(params.get("action") or "open_cover").strip()
            service_data = {}
            if params.get("position") is not None:
                service_data["position"] = int(params["position"])
            return await _dispatch_ha_command(
                domain="cover",
                service=action,
                entity_id=entity_id,
                floor=target_floor,
                service_data=service_data,
                auth_user=auth_user,
            )

        if name == "activate_scene":
            entity_id = str(params.get("entity_id") or "").strip()
            domain = entity_id.split(".", 1)[0].lower() if "." in entity_id else "scene"
            if domain not in ("scene", "script"):
                domain = "scene"
            return await _dispatch_ha_command(
                domain=domain,
                service="turn_on",
                entity_id=entity_id,
                floor=target_floor,
                service_data={},
                auth_user=auth_user,
            )

        if name == "execute_home_assistant_command":
            domain = str(params.get("domain") or "").strip().lower()
            service = str(params.get("service") or "").strip()
            entity_id = str(params.get("entity_id") or "").strip()
            raw_data = params.get("service_data")
            service_data = dict(raw_data) if isinstance(raw_data, dict) else {}
            return await _dispatch_ha_command(
                domain=domain,
                service=service,
                entity_id=entity_id,
                floor=target_floor,
                service_data=service_data,
                auth_user=auth_user,
            )

        return {
            "ok": False,
            "error_code": "UNKNOWN_TOOL",
            "detail": f"ابزار ناشناخته: {name}",
        }
    except PermissionError as perm_err:
        logger.warning(
            f"Blocked unauthorized HA tool '{name}' for user='{auth_user.username}': {perm_err}"
        )
        return {
            "ok": False,
            "status_code": 403,
            "error_code": "FLOOR_FORBIDDEN",
            "detail": str(perm_err),
            "message": str(perm_err),
        }
    except HAServiceError as ha_err:
        return {
            "ok": False,
            "status_code": ha_err.status_code,
            "error_code": ha_err.error_code,
            "detail": ha_err.detail,
            "message": ha_err.detail,
        }
    except Exception as exc:
        logger.exception(f"HA tool '{name}' execution failed: {exc}")
        return {
            "ok": False,
            "status_code": 400 if isinstance(exc, ValueError) else 500,
            "error_code": "TOOL_EXECUTION_ERROR",
            "detail": f"خطا در اجرای ابزار {name}: {exc}",
            "message": f"خطا در اجرای ابزار {name}: {exc}",
        }
