import logging
import math
import os
import re
import threading
import time
from typing import Any, Dict, List, Literal, Optional, Set, Tuple
from urllib.parse import urlparse

import requests
from requests.adapters import HTTPAdapter
from pydantic import BaseModel, Field, PrivateAttr, field_validator, model_validator

logger = logging.getLogger("SmartBuildingVoiceGateway.HA")

# Dedicated direct HTTP session for local Home Assistant instances (never routed via proxy)
_ha_direct_session = requests.Session()
_ha_direct_session.trust_env = False
_ha_adapter = HTTPAdapter(pool_connections=16, pool_maxsize=32)
_ha_direct_session.mount("http://", _ha_adapter)
_ha_direct_session.mount("https://", _ha_adapter)

# ---------------------------------------------------------------------------
# Home Assistant Constants & Docker Floor Endpoints
# ---------------------------------------------------------------------------
HA_OFFLINE_PERSIAN_MESSAGE = "ارتباط با سیستم هوشمند این طبقه قطع است و در حال حاضر دسترسی ندارم."

ALLOWED_DOMAINS: Set[str] = {
    "light",
    "switch",
    "climate",
    "cover",
    "fan",
    "number",
    "select",
    "scene",
    "script",
    "input_boolean",
    "input_number",
}
VISIBLE_DEVICE_DOMAINS: Set[str] = ALLOWED_DOMAINS | {"sensor", "binary_sensor"}
ALLOWED_SERVICES_BY_DOMAIN: Dict[str, Set[str]] = {
    "light": {"turn_on", "turn_off", "toggle"},
    "switch": {"turn_on", "turn_off", "toggle"},
    "cover": {"turn_on", "turn_off", "toggle", "open_cover", "close_cover", "stop_cover", "set_cover_position"},
    "fan": {"turn_on", "turn_off", "toggle", "set_percentage"},
    "climate": {"turn_on", "turn_off", "toggle", "set_temperature", "set_hvac_mode"},
    "number": {"set_value"},
    "select": {"select_option"},
    "scene": {"turn_on"},
    "script": {"turn_on"},
    "input_boolean": {"turn_on", "turn_off", "toggle"},
    "input_number": {"set_value"},
}
_IGNORED_SENSOR_PREFIXES: Tuple[str, ...] = (
    "sensor.backup_",
    "sensor.sun_",
    "binary_sensor.sun_",
    "sensor.date",
    "sensor.time",
    "sensor.uptime",
    "sensor.last_boot",
    "binary_sensor.updater",
    "binary_sensor.remote_ui",
    "sensor.hacs",
    "sensor.home_assistant",
    "sensor.hass_",
)
_IGNORED_SENSOR_SUFFIXES: Tuple[str, ...] = (
    "_battery_charging",
    "_next_dawn",
    "_next_dusk",
    "_next_midnight",
    "_next_noon",
    "_next_rising",
    "_next_setting",
    "_solar_elevation",
    "_solar_azimuth",
)
FORBIDDEN_TARGET_KEYS: Set[str] = {
    "entity_id",
    "area_id",
    "device_id",
    "floor_id",
    "label_id",
    "target",
}
SAFE_SERVICE_DATA_KEYS: Set[str] = {
    "temperature",
    "brightness",
    "brightness_pct",
    "hvac_mode",
    "percentage",
    "position",
    "value",
    "option",
}


def parse_allowed_entities(raw_value: str) -> Set[str]:
    return {item.strip().lower() for item in raw_value.split(",") if item.strip()}


def get_allowed_entities() -> Set[str]:
    return parse_allowed_entities(os.getenv("ALLOWED_ENTITIES", ""))


def get_ha_instance_config(floor: int) -> Dict[str, str]:
    """Resolves live URL and Long-Lived Access Token dynamically from houses registry or .env."""
    env_url = os.getenv(f"HA_FLOOR{floor}_URL", "").strip()
    env_token = (
        os.getenv(f"HA_TOKEN_FLOOR{floor}", "").strip()
        or os.getenv(f"HA_FLOOR{floor}_TOKEN", "").strip()
    )

    try:
        try:
            from app.houses import get_house_by_floor
        except ImportError:
            from houses import get_house_by_floor  # type: ignore
        house = get_house_by_floor(floor, include_secrets=True)
    except Exception:
        house = None

    if house is not None:
        url = str(house.get("effective_ha_url") or env_url).strip()
        if url.startswith("http://localhost:"):
            url = "http://127.0.0.1:" + url[len("http://localhost:") :]
        token = str(house.get("ha_token") or env_token).strip()
        return {"url": url, "token": token}

    if floor == 1:
        fallback = "http://127.0.0.1:8124"
        u = env_url or fallback
        if u.startswith("http://localhost:"):
            u = "http://127.0.0.1:" + u[len("http://localhost:") :]
        return {"url": u, "token": env_token}
    if floor == 2:
        fallback = "http://127.0.0.1:8125"
        u = env_url or fallback
        if u.startswith("http://localhost:"):
            u = "http://127.0.0.1:" + u[len("http://localhost:") :]
        return {"url": u, "token": env_token}
    if 3 <= floor <= 100:
        return {"url": env_url, "token": env_token}
    raise ValueError(f"Unsupported Home Assistant floor: {floor}")


# ---------------------------------------------------------------------------
# Dynamic Floor Entities In-Memory Cache (15s TTL)
# ---------------------------------------------------------------------------
_ENTITIES_CACHE_TTL_SECONDS = 15.0
_entities_cache: Dict[int, Tuple[float, List[Dict[str, Any]]]] = {}
_entities_cache_lock = threading.Lock()


def _is_relevant_floor_entity(eid: str, domain: str, attrs: Dict[str, Any]) -> bool:
    """Filters out HA internal/system entities (sun, zone, person, weather, diagnostic noise)."""
    if domain not in VISIBLE_DEVICE_DOMAINS:
        return False
    low_eid = eid.lower()
    if attrs.get("restored") is True:
        return False
    if domain in ("sensor", "binary_sensor"):
        if any(low_eid.startswith(prefix) for prefix in _IGNORED_SENSOR_PREFIXES):
            return False
        if any(low_eid.endswith(suffix) for suffix in _IGNORED_SENSOR_SUFFIXES):
            return False
        if str(attrs.get("device_class") or "").lower() == "timestamp":
            return False
    return True


def invalidate_floor_entities_cache(floor: Optional[int] = None) -> None:
    with _entities_cache_lock:
        if floor is None:
            _entities_cache.clear()
        else:
            _entities_cache.pop(floor, None)


def get_floor_entities_summary(
    floor: int,
    *,
    raise_on_error: bool = False,
    use_cache: bool = True,
) -> List[Dict[str, Any]]:
    """Fetches real registered entities from the target floor's Home Assistant instance."""
    now = time.time()
    if use_cache:
        with _entities_cache_lock:
            cached = _entities_cache.get(floor)
            if cached is not None:
                cached_at, cached_entities = cached
                if now - cached_at < _ENTITIES_CACHE_TTL_SECONDS:
                    return list(cached_entities)

    try:
        cfg = get_ha_instance_config(floor)
    except Exception as exc:
        if raise_on_error:
            raise HAServiceError(
                detail=f"تنظیمات Home Assistant برای طبقه {floor} معتبر نیست.",
                status_code=503,
                error_code="HA_NOT_CONFIGURED",
                floor=floor,
            ) from exc
        return []

    base_url = cfg.get("url", "").rstrip("/")
    token = cfg.get("token", "")
    parsed = urlparse(base_url) if base_url else None
    floor_port = (parsed.port if parsed else None) or (8123 + floor)
    if not base_url:
        if raise_on_error:
            raise HAServiceError(
                detail=f"آدرس Home Assistant برای طبقه {floor} پیکربندی نشده است.",
                status_code=503,
                error_code="HA_NOT_CONFIGURED",
                floor=floor,
                floor_port=floor_port,
            )
        return []

    headers: Dict[str, str] = {}
    if token:
        headers["Authorization"] = f"Bearer {token}"

    try:
        resp = _ha_direct_session.get(f"{base_url}/api/states", headers=headers, timeout=3.0)
        if resp.status_code in (401, 403):
            logger.warning(f"Auth failure fetching states from Floor {floor} HA ({base_url}): HTTP {resp.status_code}")
            if raise_on_error:
                raise HAServiceError(
                    detail=f"احراز هویت با Home Assistant طبقه {floor} ناموفق بود (توکن نامعتبر).",
                    status_code=502,
                    error_code="HA_UNAUTHORIZED",
                    floor=floor,
                    floor_port=floor_port,
                )
            return []

        if resp.status_code != 200:
            logger.warning(f"Failed to fetch states from Floor {floor} HA ({base_url}): HTTP {resp.status_code}")
            if raise_on_error:
                raise HAServiceError(
                    detail=f"خطای Home Assistant طبقه {floor} هنگام دریافت لیست تجهیزات (کد {resp.status_code}).",
                    status_code=502,
                    error_code="HA_HTTP_ERROR",
                    floor=floor,
                    floor_port=floor_port,
                )
            with _entities_cache_lock:
                if floor in _entities_cache:
                    return list(_entities_cache[floor][1])
                return []

        states = resp.json()
        if not isinstance(states, list):
            if raise_on_error:
                raise HAServiceError(
                    detail=f"پاسخ نامعتبر از Home Assistant طبقه {floor}.",
                    status_code=502,
                    error_code="HA_INVALID_RESPONSE",
                    floor=floor,
                    floor_port=floor_port,
                )
            return []

        summary: List[Dict[str, Any]] = []
        for s in states:
            if not isinstance(s, dict):
                continue
            eid = str(s.get("entity_id") or "").strip()
            if not eid or "." not in eid:
                continue
            domain = eid.split(".", 1)[0].lower()
            attrs = s.get("attributes") if isinstance(s.get("attributes"), dict) else {}
            if not _is_relevant_floor_entity(eid, domain, attrs):
                continue
            friendly_name = str(attrs.get("friendly_name") or eid).strip()
            raw_state = str(s.get("state") or "unknown").strip()
            unit = str(attrs.get("unit_of_measurement") or "").strip()
            state_display = f"{raw_state} {unit}".strip() if unit else raw_state
            device_class = str(attrs.get("device_class") or "").strip()

            summary.append(
                {
                    "entity_id": eid,
                    "domain": domain,
                    "friendly_name": friendly_name,
                    "state": raw_state,
                    "state_display": state_display,
                    "controllable": domain in ALLOWED_DOMAINS,
                    "unit": unit,
                    "device_class": device_class,
                    "floor": floor,
                }
            )

        with _entities_cache_lock:
            _entities_cache[floor] = (now, summary)
        return summary
    except HAServiceError:
        raise
    except requests.exceptions.Timeout as exc:
        logger.warning(f"Timeout fetching entities from Floor {floor} HA ({base_url}): {exc}")
        if raise_on_error:
            raise HAServiceError(
                detail=f"پاسخی از سیستم هوشمند طبقه {floor} دریافت نشد (پایان مهلت زمانی).",
                status_code=504,
                error_code="HA_TIMEOUT",
                floor=floor,
                floor_port=floor_port,
            ) from exc
        with _entities_cache_lock:
            if floor in _entities_cache:
                return list(_entities_cache[floor][1])
        return []
    except Exception as exc:
        logger.warning(f"Error fetching entities from Floor {floor} HA ({base_url}): {exc}")
        if raise_on_error:
            raise HAServiceError(
                detail=HA_OFFLINE_PERSIAN_MESSAGE,
                status_code=503,
                error_code="HA_UNREACHABLE",
                floor=floor,
                floor_port=floor_port,
            ) from exc
        with _entities_cache_lock:
            if floor in _entities_cache:
                return list(_entities_cache[floor][1])
        return []


class HAServiceError(Exception):
    """Raised when a floor's Home Assistant container is offline or rejects a command."""

    def __init__(
        self,
        detail: str,
        status_code: int = 503,
        error_code: str = "HA_UNREACHABLE",
        floor: Optional[int] = None,
        floor_port: Optional[int] = None,
    ) -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code
        self.error_code = error_code
        self.floor = floor
        self.floor_port = floor_port


# ---------------------------------------------------------------------------
# Strict Pydantic Schema for LLM Home Assistant Commands
# ---------------------------------------------------------------------------
class LLMCommandSchema(BaseModel):
    floor: int = Field(default=1, ge=1, le=100, description="Target floor/house number: 1 to 100")
    domain: Literal[
        "light",
        "switch",
        "climate",
        "cover",
        "fan",
        "number",
        "select",
        "scene",
        "script",
        "input_boolean",
        "input_number",
    ] = Field(
        description="Home Assistant domain: light, switch, climate, cover, fan, number, select, scene, script, input_boolean, input_number"
    )
    service: str = Field(min_length=1, description="Home Assistant service")
    entity_id: str = Field(min_length=1, description="Full Home Assistant entity_id, e.g., light.living_room")
    service_data: Optional[Dict[str, Any]] = Field(
        default_factory=dict, description="Safe Home Assistant parameters like temperature"
    )
    ack_message: str = Field(min_length=1, description="Immediate natural Persian confirmation message")
    success_message: str = Field(min_length=1, description="Natural Persian post-execution spoken response")
    _model_used: Optional[str] = PrivateAttr(default=None)

    @field_validator("service", "entity_id", "ack_message", "success_message", mode="before")
    @classmethod
    def _strip_required_strings(cls, value: Any) -> Any:
        if isinstance(value, str):
            return value.strip()
        return value

    @model_validator(mode="after")
    def _validate_home_assistant_command(self) -> "LLMCommandSchema":
        allowed_services = ALLOWED_SERVICES_BY_DOMAIN.get(self.domain, set())
        if self.service not in allowed_services:
            raise ValueError(f"Service '{self.service}' is not permitted for domain '{self.domain}'.")

        if not re.fullmatch(rf"^{re.escape(self.domain)}\.[a-z0-9_]+$", self.entity_id):
            raise ValueError(
                f"entity_id '{self.entity_id}' must match '{self.domain}.<object_id>' (lowercase alphanumeric/underscore)."
            )

        allowed_entities = get_allowed_entities()
        if allowed_entities and self.entity_id not in allowed_entities:
            raise ValueError(f"entity_id '{self.entity_id}' is not in ALLOWED_ENTITIES.")

        if self.service_data is None:
            self.service_data = {}
        elif not isinstance(self.service_data, dict):
            raise ValueError("service_data must be a JSON object.")

        sanitized_data: Dict[str, Any] = {}
        for key, val in self.service_data.items():
            if not isinstance(key, str):
                raise ValueError("service_data keys must be strings.")
            if key in FORBIDDEN_TARGET_KEYS:
                raise ValueError(f"Targeting key '{key}' is forbidden in service_data.")
            if key not in SAFE_SERVICE_DATA_KEYS:
                raise ValueError(f"Unsupported key '{key}' in service_data.")
            if not isinstance(val, (int, float, str, bool)):
                raise ValueError(f"service_data['{key}'] must be a scalar primitive.")
            if isinstance(val, float) and not math.isfinite(val):
                raise ValueError(f"service_data['{key}'] must be a finite number.")
            if key == "temperature":
                if isinstance(val, bool) or not isinstance(val, (int, float)):
                    raise ValueError("service_data['temperature'] must be numeric.")
                temp_val = float(val)
                if not (-30.0 <= temp_val <= 50.0):
                    raise ValueError("service_data['temperature'] must be between -30.0 and 50.0.")
            if isinstance(val, str):
                cleaned_str = val.strip()
                if not cleaned_str or len(cleaned_str) > 64 or re.search(r"[\r\n\x00-\x1f\x7f]", cleaned_str):
                    raise ValueError(f"service_data['{key}'] contains invalid string content.")
                sanitized_data[key] = cleaned_str
            else:
                sanitized_data[key] = val

        self.service_data = sanitized_data
        return self


# ---------------------------------------------------------------------------
# Home Assistant Execution & Health Check (No Fake Simulation)
# ---------------------------------------------------------------------------
def execute_home_assistant_service(
    cmd: LLMCommandSchema, allowed_floors: Optional[Set[int]] = None
) -> Dict[str, Any]:
    """Dispatches real REST API call to the target floor's Home Assistant Docker container."""
    if allowed_floors is not None and cmd.floor not in set(allowed_floors):
        raise PermissionError(f"Floor {cmd.floor} is forbidden for the authenticated user.")

    ha_target = get_ha_instance_config(cmd.floor)
    base_url = ha_target["url"].rstrip("/")
    token = ha_target["token"]
    parsed_url = urlparse(base_url)
    if parsed_url.scheme not in ("http", "https") or not parsed_url.netloc:
        raise ValueError(f"Invalid Home Assistant URL configured for floor {cmd.floor}.")
    floor_port = parsed_url.port or (8123 + cmd.floor)

    if cmd.domain not in ALLOWED_DOMAINS:
        raise ValueError(f"Disallowed Home Assistant domain: {cmd.domain}")
    if cmd.service not in ALLOWED_SERVICES_BY_DOMAIN.get(cmd.domain, set()):
        raise ValueError(f"Disallowed Home Assistant service '{cmd.service}' for domain '{cmd.domain}'")
    if not re.fullmatch(rf"^{re.escape(cmd.domain)}\.[a-z0-9_]+$", cmd.entity_id):
        raise ValueError(f"Invalid Home Assistant entity_id: {cmd.entity_id}")

    allowed_entities = get_allowed_entities()
    if allowed_entities and cmd.entity_id not in allowed_entities:
        raise ValueError(f"Entity '{cmd.entity_id}' is not in ALLOWED_ENTITIES")

    endpoint = f"{base_url}/api/services/{cmd.domain}/{cmd.service}"
    headers: Dict[str, str] = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"

    payload: Dict[str, Any] = {"entity_id": cmd.entity_id}
    if cmd.service_data:
        payload.update(
            {
                k: v
                for k, v in cmd.service_data.items()
                if k not in FORBIDDEN_TARGET_KEYS and k in SAFE_SERVICE_DATA_KEYS
            }
        )
    payload["entity_id"] = cmd.entity_id

    logger.info(f"Dispatching HA request -> Floor {cmd.floor}: POST {endpoint} | Payload: {payload}")

    try:
        resp = _ha_direct_session.post(
            endpoint,
            headers=headers,
            json=payload,
            timeout=10,
            allow_redirects=False,
        )
    except requests.exceptions.Timeout as exc:
        logger.error(f"Home Assistant timeout on Floor {cmd.floor} ({base_url}): {exc}")
        raise HAServiceError(
            detail=f"پاسخی از سیستم هوشمند طبقه {cmd.floor} دریافت نشد (پایان مهلت زمانی ارتباط).",
            status_code=504,
            error_code="HA_TIMEOUT",
            floor=cmd.floor,
            floor_port=floor_port,
        ) from exc
    except requests.exceptions.RequestException as exc:
        logger.error(f"Home Assistant unreachable on Floor {cmd.floor} ({base_url}): {exc}")
        raise HAServiceError(
            detail=HA_OFFLINE_PERSIAN_MESSAGE,
            status_code=503,
            error_code="HA_UNREACHABLE",
            floor=cmd.floor,
            floor_port=floor_port,
        ) from exc

    if resp.status_code in (401, 403):
        logger.warning(f"Home Assistant auth failure on Floor {cmd.floor}: HTTP {resp.status_code}")
        raise HAServiceError(
            detail=f"احراز هویت با سیستم هوشمند طبقه {cmd.floor} ناموفق بود (توکن نامعتبر یا تنظیم‌نشده).",
            status_code=502,
            error_code="HA_UNAUTHORIZED",
            floor=cmd.floor,
            floor_port=floor_port,
        )

    if resp.status_code >= 300:
        logger.warning(f"Home Assistant HTTP error on Floor {cmd.floor}: HTTP {resp.status_code}")
        raise HAServiceError(
            detail=f"خطا در اجرای فرمان در سیستم هوشمند طبقه {cmd.floor} (کد وضعیت {resp.status_code}).",
            status_code=502,
            error_code="HA_EXECUTION_ERROR",
            floor=cmd.floor,
            floor_port=floor_port,
        )

    invalidate_floor_entities_cache(cmd.floor)
    return {
        "ok": True,
        "status_code": resp.status_code,
        "floor_port": floor_port,
        "url": base_url,
    }


_HA_HEALTH_CACHE_TTL_SECONDS = 5.0
_ha_health_cache: Dict[int, Tuple[float, Dict[str, Any]]] = {}
_ha_health_cache_lock = threading.Lock()


def check_ha_floor_health(floor: int, timeout: float = 0.4, *, use_cache: bool = True) -> Dict[str, Any]:
    """Probes a floor's Home Assistant Docker container via GET /api/ with short TTL cache to prevent LAN ping stalls."""
    now = time.monotonic()
    if use_cache:
        with _ha_health_cache_lock:
            cached = _ha_health_cache.get(floor)
            if cached is not None and (now - cached[0]) < _HA_HEALTH_CACHE_TTL_SECONDS:
                return dict(cached[1])

    cfg = get_ha_instance_config(floor)
    base_url = cfg["url"].rstrip("/")
    token = cfg["token"]
    parsed_url = urlparse(base_url)
    port = parsed_url.port or (8125 if floor == 2 else 8124)

    headers: Dict[str, str] = {}
    if token:
        headers["Authorization"] = f"Bearer {token}"

    try:
        resp = _ha_direct_session.get(
            f"{base_url}/api/",
            headers=headers,
            timeout=timeout,
            allow_redirects=False,
        )
        # 200 = API ready + token valid; 401 = container online, token missing/invalid
        is_online = resp.status_code < 500
        result = {
            "floor": floor,
            "port": port,
            "url": base_url,
            "online": is_online,
            "auth_ok": resp.status_code == 200,
            "token_configured": bool(token),
            "status_code": resp.status_code,
            "detail": (
                "متصل و احراز هویت شده"
                if resp.status_code == 200
                else (f"آنلاین (کد وضعیت {resp.status_code})" if is_online else f"خطای سرور {resp.status_code}")
            ),
        }
    except requests.exceptions.RequestException:
        result = {
            "floor": floor,
            "port": port,
            "url": base_url,
            "online": False,
            "auth_ok": False,
            "token_configured": bool(token),
            "status_code": None,
            "detail": "کانتینر آفلاین یا غیرقابل دسترس",
        }
    if use_cache:
        with _ha_health_cache_lock:
            _ha_health_cache[floor] = (now, dict(result))
    return result
