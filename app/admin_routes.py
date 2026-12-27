"""Admin web dashboard API routes (Section 3 Phase 1: Security, Overview, Houses, Logs)."""

from __future__ import annotations

import asyncio
import hmac
import logging
import os
import re
import secrets
import subprocess
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Literal, Optional
from urllib.parse import urlparse

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from fastapi.responses import JSONResponse, PlainTextResponse
from pydantic import BaseModel, Field, field_validator

from app.auth import (
    NO_STORE_HEADERS,
    AuthUser,
    GatewayAuthError,
    authenticate_bearer_header,
    build_error_response,
    check_login_rate_limit,
    clear_login_failures,
    create_access_token,
    get_user_by_email,
    get_user_registry,
    record_login_failure,
    require_admin_user,
    sanitize_for_log,
    verify_password_pbkdf2,
)
from app.config import (
    BASE_DIR,
    DEFAULT_GEMINI_PROXY_URL,
    detect_active_lan_ips,
    detect_primary_lan_ip,
    get_gateway_house_id,
    get_heartbeat_interval_seconds,
    get_lan_adapters_snapshot,
    get_network_mode,
    get_network_preference,
    is_mdns_enabled,
    is_tcp_port_open,
    load_network_config_file,
    save_network_config_file,
    set_network_preference,
)
from app.env_manager import update_env_vars
from app.ha_client import check_ha_floor_health, get_floor_entities_summary
from app.houses import (
    add_house,
    delete_house,
    get_house_by_id,
    list_houses,
    mask_secret,
    update_house,
)
from app.logs_store import (
    export_logs_csv,
    export_logs_json,
    list_audit_logs,
    list_system_logs,
    record_audit_log,
    record_system_log,
)
from app.monitor import collect_admin_system_stats
from app.services.gemini_live import (
    get_gemini_runtime_status,
    load_gemini_live_config,
    resolve_outbound_proxy,
    test_gemini_live_connection,
)
from app.services.heartbeat import heartbeat_manager
from app.services.mdns_service import mdns_advertiser

logger = logging.getLogger("SmartBuildingVoiceGateway.admin")

ADMIN_ENV_PATH: Optional[Path] = None
ADMIN_SESSION_COOKIE = "ava_admin_session"
ADMIN_CSRF_COOKIE = "ava_admin_csrf"
_MUTATING_METHODS = {"POST", "PUT", "PATCH", "DELETE"}
_SAFE_CONTAINER_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9_.-]{1,63}$")

admin_router = APIRouter(tags=["admin"])


class AdminLoginRequest(BaseModel):
    username: str = Field(min_length=1, max_length=64)
    password: str = Field(min_length=1, max_length=256)

    @field_validator("username", mode="before")
    @classmethod
    def _strip_username(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


class AdminHouseCreateRequest(BaseModel):
    name: str = Field(min_length=1, max_length=64)
    house_id: str = Field(min_length=2, max_length=32)
    ha_port: int = Field(ge=1024, le=65535)
    ha_ip: str = Field(default="", max_length=64)
    floor_number: Optional[int] = Field(default=None, ge=1, le=100)
    vlan_iface: str = Field(default="eth0", max_length=32)
    vlan_id: Optional[int] = Field(default=None, ge=1, le=4094)
    ha_subnet: str = Field(default="192.168.1.0/24", max_length=32)
    ha_gateway: str = Field(default="192.168.1.1", max_length=64)
    ha_token: str = Field(default="", max_length=512)

    @field_validator("name", "house_id", "ha_ip", "vlan_iface", "ha_subnet", "ha_gateway", "ha_token", mode="before")
    @classmethod
    def _strip_fields(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


class AdminHouseUpdateRequest(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=64)
    ha_port: Optional[int] = Field(default=None, ge=1024, le=65535)
    ha_ip: Optional[str] = Field(default=None, max_length=64)
    vlan_iface: Optional[str] = Field(default=None, max_length=32)
    vlan_id: Optional[int] = Field(default=None, ge=1, le=4094)
    ha_token: Optional[str] = Field(default=None, max_length=512)
    enabled: Optional[bool] = None

    @field_validator("name", "ha_ip", "vlan_iface", "ha_token", mode="before")
    @classmethod
    def _strip_optional(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


class AdminHouseDeleteRequest(BaseModel):
    confirm_house_id: str = Field(min_length=2, max_length=32)


def _client_ip(request: Request) -> str:
    peer = (request.client.host if request.client and request.client.host else "") or "unknown"
    if peer in ("127.0.0.1", "::1"):
        cf_ip = (request.headers.get("cf-connecting-ip") or "").strip()
        if cf_ip:
            return cf_ip[:64]
        xff = (request.headers.get("x-forwarded-for") or "").split(",")[0].strip()
        if xff:
            return xff[:64]
    return peer


def _is_secure_cookie(request: Request) -> bool:
    if (request.url.scheme or "").lower() == "https":
        return True
    peer = (request.client.host if request.client and request.client.host else "")
    if peer in ("127.0.0.1", "::1"):
        proto = (request.headers.get("x-forwarded-proto") or "").strip().lower()
        return proto == "https"
    return False


def _extract_session_user(request: Request) -> Optional[AuthUser]:
    """Authenticate an admin request using Authorization Bearer OR HttpOnly signed session cookie."""
    existing = getattr(request.state, "auth_user", None)
    if isinstance(existing, AuthUser):
        return existing
    auth_header = request.headers.get("Authorization", "").strip()
    if auth_header:
        return authenticate_bearer_header(auth_header)
    cookie_token = (request.cookies.get(ADMIN_SESSION_COOKIE) or "").strip()
    if not cookie_token:
        return None
    return authenticate_bearer_header(f"Bearer {cookie_token}")


def authenticate_admin_middleware(request: Request) -> Optional[JSONResponse]:
    """Middleware guard for /api/admin/* allowing Bearer JWT OR signed HttpOnly cookie + CSRF."""
    auth_header = request.headers.get("Authorization", "").strip()
    if auth_header:
        try:
            auth_user = authenticate_bearer_header(auth_header)
            if auth_user.role != "admin":
                return build_error_response(
                    status_code=403,
                    detail="دسترسی به پنل مدیریت فقط برای مدیر سیستم (admin) مجاز است.",
                    stage="auth",
                    error_code="ADMIN_REQUIRED",
                    headers=NO_STORE_HEADERS,
                )
            request.state.auth_user = auth_user
            return None
        except GatewayAuthError as exc:
            return build_error_response(
                status_code=exc.status_code,
                detail=exc.detail,
                stage=exc.stage,
                error_code=exc.error_code,
                headers=exc.headers or NO_STORE_HEADERS,
            )

    cookie_token = (request.cookies.get(ADMIN_SESSION_COOKIE) or "").strip()
    if not cookie_token:
        return build_error_response(
            status_code=401,
            detail="لطفاً ابتدا وارد پنل مدیریت شوید.",
            stage="auth",
            error_code="ADMIN_AUTH_REQUIRED",
            headers=NO_STORE_HEADERS,
        )

    try:
        auth_user = authenticate_bearer_header(f"Bearer {cookie_token}")
    except GatewayAuthError as exc:
        return build_error_response(
            status_code=exc.status_code,
            detail="نشست پنل مدیریت منقضی یا نامعتبر شده است. دوباره وارد شوید.",
            stage="auth",
            error_code=exc.error_code,
            headers=exc.headers or NO_STORE_HEADERS,
        )

    if auth_user.role != "admin":
        return build_error_response(
            status_code=403,
            detail="دسترسی به پنل مدیریت فقط برای مدیر سیستم (admin) مجاز است.",
            stage="auth",
            error_code="ADMIN_REQUIRED",
            headers=NO_STORE_HEADERS,
        )

    if request.method in _MUTATING_METHODS:
        csrf_cookie = (request.cookies.get(ADMIN_CSRF_COOKIE) or "").strip()
        csrf_header = (request.headers.get("X-CSRF-Token") or "").strip()
        if not csrf_cookie or not csrf_header or not hmac.compare_digest(csrf_cookie, csrf_header):
            return build_error_response(
                status_code=403,
                detail="توکن امنیتی CSRF نامعتبر است. صفحه را رفرش کنید.",
                stage="auth",
                error_code="CSRF_INVALID",
                headers=NO_STORE_HEADERS,
            )

    request.state.auth_user = auth_user
    return None


def _inspect_docker_containers() -> Dict[str, Any]:
    """Query local Docker daemon for running/exited HA containers without raising on daemon stop."""
    try:
        proc = subprocess.run(
            ["docker", "ps", "-a", "--format", "{{.Names}}\t{{.State}}\t{{.Status}}"],
            capture_output=True,
            text=True,
            timeout=4,
            check=False,
        )
    except FileNotFoundError:
        return {"daemon_running": False, "error": "Docker CLI یافت نشد", "containers": {}}
    except subprocess.TimeoutExpired:
        return {"daemon_running": False, "error": "پاسخ از Docker دریافت نشد (Timeout)", "containers": {}}
    except OSError as exc:
        return {"daemon_running": False, "error": str(exc), "containers": {}}

    if proc.returncode != 0:
        err_text = (proc.stderr or proc.stdout or "").strip()
        return {
            "daemon_running": False,
            "error": err_text or "Docker Desktop / Daemon متوقف است",
            "containers": {},
        }

    containers: Dict[str, Dict[str, str]] = {}
    for line in (proc.stdout or "").splitlines():
        parts = line.split("\t")
        if len(parts) >= 2:
            name = parts[0].strip()
            state = parts[1].strip().lower()
            status_text = parts[2].strip() if len(parts) > 2 else state
            containers[name] = {
                "name": name,
                "state": state,
                "status": status_text,
            }
    return {"daemon_running": True, "error": "", "containers": containers}


def _safe_gemini_summary() -> Dict[str, Any]:
    cfg = load_gemini_live_config()
    proxy_url = resolve_outbound_proxy() or ""
    proxy_source = "v2rayN" if proxy_url else "direct"
    proxy_host = ""
    if proxy_url:
        # Never leak potential proxy userinfo; expose only scheme://host:port
        no_creds = proxy_url.split("@")[-1]
        scheme = proxy_url.split("://", 1)[0] if "://" in proxy_url else "http"
        proxy_host = f"{scheme}://{no_creds}" if "://" in proxy_url else no_creds
    return {
        "configured": bool(cfg.api_key),
        "api_key_masked": mask_secret(cfg.api_key),
        "model": cfg.model,
        "voice_name": cfg.voice_name,
        "proxy_active": bool(proxy_url),
        "proxy_source": proxy_source,
        "proxy_endpoint": proxy_host,
    }


def _sanitize_house_for_admin(
    raw_house: Dict[str, Any],
    *,
    ha_health: Dict[str, Any],
    docker_info: Dict[str, Any],
    esp_counts: Dict[str, Any],
) -> Dict[str, Any]:
    cname = raw_house.get("container_name") or f"ava-ha-{raw_house['house_id']}"
    containers = docker_info.get("containers") or {}
    c_state = containers.get(cname)
    if not docker_info.get("daemon_running"):
        container_state = "daemon_stopped"
        container_detail = "سرویس Docker متوقف است"
    elif c_state:
        container_state = c_state["state"]
        container_detail = c_state["status"]
    else:
        container_state = "not_created"
        container_detail = "کانتینر ساخته نشده (docker compose up -d)"

    last_hb = float(raw_house.get("last_heartbeat_at") or 0.0)
    last_hb_iso = (
        datetime.fromtimestamp(last_hb, tz=timezone.utc).isoformat() if last_hb > 0 else ""
    )

    return {
        "house_id": raw_house["house_id"],
        "name": raw_house["name"],
        "floor_number": raw_house["floor_number"],
        "ha_port": raw_house["ha_port"],
        "ha_ip": raw_house.get("ha_ip") or "",
        "vlan_iface": raw_house.get("vlan_iface") or "eth0",
        "vlan_id": raw_house.get("vlan_id"),
        "ha_subnet": raw_house.get("ha_subnet") or "",
        "ha_gateway": raw_house.get("ha_gateway") or "",
        "container_name": cname,
        "enabled": bool(raw_house.get("enabled", True)),
        "ha_token_configured": bool(raw_house.get("token_configured")),
        "ha_token_masked": str(raw_house.get("ha_token_masked") or ""),
        "discovery_token_masked": str(raw_house.get("discovery_token_masked") or ""),
        "ha_online": bool(ha_health.get("online")),
        "ha_auth_ok": bool(ha_health.get("auth_ok")),
        "ha_status_code": ha_health.get("status_code"),
        "ha_detail": ha_health.get("detail") or "",
        "ha_url": ha_health.get("url") or "",
        "container_state": container_state,
        "container_detail": container_detail,
        "esp32_online_count": esp_counts.get("esp32_online_count", 0),
        "esp32_total_count": esp_counts.get("esp32_total_count", 0),
        "entities_online": esp_counts.get("entities_online", 0),
        "entities_total": esp_counts.get("entities_total", 0),
        "esp32_source": esp_counts.get("source", "ha_entities"),
        "last_heartbeat_at": last_hb,
        "last_heartbeat_iso": last_hb_iso,
        "last_local_url": raw_house.get("local_url") or "",
        "last_connect_route": raw_house.get("last_connect_route") or "",
        "last_connect_ms": int(raw_house.get("last_connect_ms") or 0),
    }


def _count_esp_and_entities(entities: List[Dict[str, Any]]) -> Dict[str, Any]:
    total = len(entities)
    online_entities = [
        item for item in entities if str(item.get("state") or "").lower() not in {"unavailable", "unknown"}
    ]
    esp_entities = [
        item
        for item in entities
        if "esp" in str(item.get("entity_id") or "").lower()
        or "esp" in str(item.get("friendly_name") or "").lower()
    ]
    if esp_entities:
        esp_online = sum(
            1
            for item in esp_entities
            if str(item.get("state") or "").lower() not in {"unavailable", "unknown"}
        )
        return {
            "esp32_online_count": esp_online,
            "esp32_total_count": len(esp_entities),
            "entities_online": len(online_entities),
            "entities_total": total,
            "source": "esphome_entities",
        }
    return {
        "esp32_online_count": len(online_entities),
        "esp32_total_count": total,
        "entities_online": len(online_entities),
        "entities_total": total,
        "source": "ha_online_entities",
    }


async def _collect_houses_enriched() -> Dict[str, Any]:
    raw_houses = await asyncio.to_thread(list_houses, include_secrets=False, only_enabled=False)
    docker_info_task = asyncio.to_thread(_inspect_docker_containers)

    async def _probe_one(house: Dict[str, Any]) -> Dict[str, Any]:
        floor_num = int(house["floor_number"])
        ha_health = await asyncio.to_thread(check_ha_floor_health, floor_num, 1.5)
        esp_counts = {"esp32_online_count": 0, "esp32_total_count": 0, "entities_online": 0, "entities_total": 0, "source": "offline"}
        if ha_health.get("online") and ha_health.get("auth_ok"):
            entities = await asyncio.to_thread(get_floor_entities_summary, floor_num)
            esp_counts = _count_esp_and_entities(entities)
        return {"raw": house, "ha_health": ha_health, "esp_counts": esp_counts}

    probed_list, docker_info = await asyncio.gather(
        asyncio.gather(*[_probe_one(h) for h in raw_houses]),
        docker_info_task,
    )
    items = [
        _sanitize_house_for_admin(
            entry["raw"],
            ha_health=entry["ha_health"],
            docker_info=docker_info,
            esp_counts=entry["esp_counts"],
        )
        for entry in probed_list
    ]
    return {"houses": items, "docker": {"daemon_running": docker_info["daemon_running"], "error": docker_info["error"]}}


@admin_router.post("/api/admin/login")
async def admin_login(request: Request, payload: AdminLoginRequest):
    client_ip = _client_ip(request)
    rate_key = f"admin:{client_ip}"
    retry_after = check_login_rate_limit(rate_key)
    if retry_after is not None:
        record_audit_log(payload.username, "admin_login_rate_limited", ip_address=client_ip, status="blocked")
        return build_error_response(
            status_code=429,
            detail="تعداد تلاش‌های ناموفق ورود بیش از حد مجاز است. لطفاً کمی بعد دوباره تلاش کنید.",
            stage="auth",
            error_code="RATE_LIMITED",
            headers={**NO_STORE_HEADERS, "Retry-After": str(retry_after)},
        )

    registry = await asyncio.to_thread(get_user_registry)
    identifier = payload.username.strip()
    user_record = registry.get(identifier)
    if user_record is None:
        user_record = await asyncio.to_thread(get_user_by_email, identifier)

    stored_hash = user_record.password_hash if (user_record is not None and user_record.active) else None
    verified = await asyncio.to_thread(verify_password_pbkdf2, payload.password, stored_hash)

    if user_record is None or not user_record.active or not verified:
        record_login_failure(rate_key)
        record_audit_log(identifier, "admin_login_failed", ip_address=client_ip, status="error")
        record_system_log("warn", "auth", f"تلاش ناموفق ورود به پنل مدیریت با نام کاربری '{sanitize_for_log(identifier, 48)}'")
        return build_error_response(
            status_code=401,
            detail="نام کاربری یا رمز عبور اشتباه است.",
            stage="auth",
            error_code="INVALID_CREDENTIALS",
            headers=NO_STORE_HEADERS,
        )

    if user_record.role != "admin":
        record_login_failure(rate_key)
        record_audit_log(user_record.username, "admin_login_forbidden", ip_address=client_ip, status="denied")
        return build_error_response(
            status_code=403,
            detail="این حساب کاربری مجوز مدیر سیستم (admin) ندارد.",
            stage="auth",
            error_code="ADMIN_REQUIRED",
            headers=NO_STORE_HEADERS,
        )

    clear_login_failures(rate_key)
    token, expires_in = create_access_token(user_record)
    csrf_token = secrets.token_urlsafe(24)
    secure_flag = _is_secure_cookie(request)

    record_audit_log(user_record.username, "admin_login", ip_address=client_ip, status="ok")
    record_system_log("info", "auth", f"ورود موفق مدیر '{user_record.username}' به پنل وب")

    resp = JSONResponse(
        status_code=200,
        content={
            "authenticated": True,
            "csrf_token": csrf_token,
            "expires_in": expires_in,
            "user": {
                "username": user_record.username,
                "full_name": user_record.full_name,
                "email": user_record.email,
                "role": user_record.role,
            },
        },
        headers=NO_STORE_HEADERS,
    )
    resp.set_cookie(
        key=ADMIN_SESSION_COOKIE,
        value=token,
        max_age=expires_in,
        httponly=True,
        samesite="lax",
        secure=secure_flag,
        path="/",
    )
    resp.set_cookie(
        key=ADMIN_CSRF_COOKIE,
        value=csrf_token,
        max_age=expires_in,
        httponly=False,
        samesite="lax",
        secure=secure_flag,
        path="/",
    )
    return resp


@admin_router.post("/api/admin/logout")
async def admin_logout(request: Request):
    client_ip = _client_ip(request)
    username = "anonymous"
    try:
        user = _extract_session_user(request)
        if user is not None:
            username = user.username
    except GatewayAuthError:
        pass
    record_audit_log(username, "admin_logout", ip_address=client_ip, status="ok")
    resp = JSONResponse(status_code=200, content={"ok": True, "authenticated": False}, headers=NO_STORE_HEADERS)
    resp.delete_cookie(ADMIN_SESSION_COOKIE, path="/")
    resp.delete_cookie(ADMIN_CSRF_COOKIE, path="/")
    return resp


@admin_router.get("/api/admin/session")
async def admin_session_info(request: Request, admin_user: AuthUser = Depends(require_admin_user)):
    csrf_token = (request.cookies.get(ADMIN_CSRF_COOKIE) or "").strip()
    return JSONResponse(
        status_code=200,
        content={
            "authenticated": True,
            "csrf_token": csrf_token,
            "user": {
                "username": admin_user.username,
                "full_name": admin_user.full_name,
                "email": admin_user.email,
                "role": admin_user.role,
            },
        },
        headers=NO_STORE_HEADERS,
    )


@admin_router.get("/api/admin/overview")
async def admin_overview(admin_user: AuthUser = Depends(require_admin_user)):
    houses_bundle, sys_stats, latest_logs, latest_audit = await asyncio.gather(
        _collect_houses_enriched(),
        asyncio.to_thread(collect_admin_system_stats),
        asyncio.to_thread(list_system_logs, limit=12),
        asyncio.to_thread(list_audit_logs, limit=10),
    )

    houses = houses_bundle["houses"]
    docker_status = houses_bundle["docker"]
    online_houses = sum(1 for h in houses if h["ha_online"])
    offline_houses = [h for h in houses if not h["ha_online"]]
    gemini_info = _safe_gemini_summary()

    alerts: List[Dict[str, str]] = []
    if not docker_status["daemon_running"]:
        alerts.append(
            {
                "level": "warn",
                "title": "سرویس Docker Desktop متوقف است",
                "detail": docker_status["error"] or "برای اجرای کانتینرهای Home Assistant، Docker را با دسترسی مدیر اجرا کنید.",
            }
        )
    for off in offline_houses:
        alerts.append(
            {
                "level": "error" if docker_status["daemon_running"] else "warn",
                "title": f"خانه «{off['name']}» ({off['house_id']}) آفلاین است",
                "detail": f"پورت {off['ha_port']} — {off['ha_detail']}",
            }
        )
    if not gemini_info["configured"]:
        alerts.append(
            {
                "level": "error",
                "title": "کلید GEMINI_API_KEY تنظیم نشده است",
                "detail": "دستیار صوتی هوشمند تا زمان ثبت کلید معتبر پاسخ نخواهد داد.",
            }
        )
    ram_pct = float((sys_stats.get("memory") or {}).get("percent") or 0)
    disk_pct = float((sys_stats.get("disk") or {}).get("percent") or 0)
    if ram_pct >= 90:
        alerts.append({"level": "error", "title": f"مصرف حافظه RAM بحرانی ({ram_pct:.0f}%)", "detail": "بررسی پردازش‌های سیستم توصیه می‌شود."})
    if disk_pct >= 90:
        alerts.append({"level": "error", "title": f"فضای دیسک در حال پر شدن ({disk_pct:.0f}%)", "detail": "بیش از ۹۰٪ دیسک پر شده است."})

    return JSONResponse(
        status_code=200,
        content={
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "gateway": {
                "network_mode": get_network_mode(),
                "gateway_house_id": get_gateway_house_id(),
                "host_lan_ip": detect_primary_lan_ip(),
                "mdns_enabled": is_mdns_enabled(),
                "mdns_active": mdns_advertiser.is_active,
                "mdns_hosts": mdns_advertiser.registered_hosts,
                "heartbeat": heartbeat_manager.get_status(),
                "heartbeat_interval_seconds": get_heartbeat_interval_seconds(),
            },
            "summary": {
                "total_houses": len(houses),
                "online_houses": online_houses,
                "offline_houses": len(offline_houses),
                "esp32_online_total": sum(int(h["esp32_online_count"]) for h in houses),
            },
            "gemini": gemini_info,
            "docker": docker_status,
            "hardware": sys_stats,
            "alerts": alerts,
            "houses": houses,
            "recent_logs": latest_logs,
            "recent_audit": latest_audit,
        },
        headers=NO_STORE_HEADERS,
    )


@admin_router.get("/api/admin/houses")
async def admin_list_houses(admin_user: AuthUser = Depends(require_admin_user)):
    bundle = await _collect_houses_enriched()
    return JSONResponse(status_code=200, content=bundle, headers=NO_STORE_HEADERS)


@admin_router.post("/api/admin/houses")
async def admin_create_house(
    request: Request,
    payload: AdminHouseCreateRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    client_ip = _client_ip(request)
    try:
        created = await asyncio.to_thread(
            add_house,
            name=payload.name,
            house_id=payload.house_id,
            ha_port=payload.ha_port,
            ha_ip=payload.ha_ip,
            floor_number=payload.floor_number,
            vlan_iface=payload.vlan_iface,
            vlan_id=payload.vlan_id,
            ha_subnet=payload.ha_subnet,
            ha_gateway=payload.ha_gateway,
            ha_token=payload.ha_token,
        )
    except ValueError as exc:
        return build_error_response(
            status_code=409 if "قبلاً" in str(exc) or "تکراری" in str(exc) else 422,
            detail=str(exc),
            stage="houses",
            error_code="HOUSE_VALIDATION_ERROR",
            headers=NO_STORE_HEADERS,
        )

    await asyncio.to_thread(mdns_advertiser.refresh)
    record_audit_log(
        admin_user.username,
        "house_add",
        target=created["house_id"],
        ip_address=client_ip,
        detail=f"name={created['name']} port={created['ha_port']} floor={created['floor_number']}",
    )
    record_system_log(
        "info",
        "network",
        f"خانه جدید «{created['name']}» ({created['house_id']}) روی پورت {created['ha_port']} اضافه شد.",
        house_id=created["house_id"],
    )
    safe_created = {
        k: v
        for k, v in created.items()
        if k not in {"ha_token", "discovery_token"}
    }
    safe_created["ha_token_configured"] = bool(created.get("token_configured"))
    safe_created["ha_token_masked"] = str(created.get("ha_token_masked") or "")
    safe_created["discovery_token_masked"] = str(created.get("discovery_token_masked") or "")
    return JSONResponse(status_code=201, content={"ok": True, "house": safe_created}, headers=NO_STORE_HEADERS)


@admin_router.put("/api/admin/houses/{house_id}")
async def admin_update_house(
    request: Request,
    house_id: str,
    payload: AdminHouseUpdateRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    client_ip = _client_ip(request)
    try:
        updated = await asyncio.to_thread(
            update_house,
            house_id,
            name=payload.name,
            ha_port=payload.ha_port,
            ha_ip=payload.ha_ip,
            vlan_iface=payload.vlan_iface,
            vlan_id=payload.vlan_id,
            ha_token=payload.ha_token,
            enabled=payload.enabled,
        )
    except KeyError:
        return build_error_response(
            status_code=404,
            detail="خانه مورد نظر یافت نشد.",
            stage="houses",
            error_code="HOUSE_NOT_FOUND",
            headers=NO_STORE_HEADERS,
        )
    except ValueError as exc:
        return build_error_response(
            status_code=422,
            detail=str(exc),
            stage="houses",
            error_code="HOUSE_VALIDATION_ERROR",
            headers=NO_STORE_HEADERS,
        )

    await asyncio.to_thread(mdns_advertiser.refresh)
    record_audit_log(
        admin_user.username,
        "house_update",
        target=updated["house_id"],
        ip_address=client_ip,
        detail=f"name={updated['name']} port={updated['ha_port']} enabled={updated['enabled']}",
    )
    record_system_log(
        "info",
        "network",
        f"تنظیمات خانه «{updated['name']}» ({updated['house_id']}) به‌روزرسانی شد.",
        house_id=updated["house_id"],
    )
    return JSONResponse(status_code=200, content={"ok": True, "house": updated}, headers=NO_STORE_HEADERS)


@admin_router.delete("/api/admin/houses/{house_id}")
async def admin_delete_house(
    request: Request,
    house_id: str,
    payload: AdminHouseDeleteRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    client_ip = _client_ip(request)
    clean_id = (house_id or "").strip().lower()
    if payload.confirm_house_id.strip().lower() != clean_id:
        return build_error_response(
            status_code=400,
            detail="برای حذف خانه باید شناسه خانه (house_id) را دقیقاً تایید کنید.",
            stage="houses",
            error_code="CONFIRMATION_MISMATCH",
            headers=NO_STORE_HEADERS,
        )

    existing = await asyncio.to_thread(get_house_by_id, clean_id, include_secrets=False)
    if not existing:
        return build_error_response(
            status_code=404,
            detail="خانه مورد نظر یافت نشد.",
            stage="houses",
            error_code="HOUSE_NOT_FOUND",
            headers=NO_STORE_HEADERS,
        )

    deleted = await asyncio.to_thread(delete_house, clean_id)
    if not deleted:
        return build_error_response(
            status_code=404,
            detail="خانه مورد نظر یافت نشد.",
            stage="houses",
            error_code="HOUSE_NOT_FOUND",
            headers=NO_STORE_HEADERS,
        )

    await asyncio.to_thread(mdns_advertiser.refresh)
    record_audit_log(
        admin_user.username,
        "house_delete",
        target=clean_id,
        ip_address=client_ip,
        detail=f"deleted_name={existing['name']}",
    )
    record_system_log("warn", "network", f"خانه «{existing['name']}» ({clean_id}) از سیستم حذف شد.", house_id=clean_id)
    return JSONResponse(status_code=200, content={"ok": True, "deleted": clean_id}, headers=NO_STORE_HEADERS)


@admin_router.post("/api/admin/houses/{house_id}/restart")
async def admin_restart_house_container(
    request: Request,
    house_id: str,
    admin_user: AuthUser = Depends(require_admin_user),
):
    client_ip = _client_ip(request)
    house = await asyncio.to_thread(get_house_by_id, house_id, include_secrets=False)
    if not house:
        return build_error_response(
            status_code=404,
            detail="خانه مورد نظر یافت نشد.",
            stage="houses",
            error_code="HOUSE_NOT_FOUND",
            headers=NO_STORE_HEADERS,
        )

    container_name = str(house.get("container_name") or f"ava-ha-{house['house_id']}").strip()
    if not _SAFE_CONTAINER_RE.fullmatch(container_name):
        return build_error_response(
            status_code=400,
            detail="نام کانتینر نامعتبر است.",
            stage="houses",
            error_code="INVALID_CONTAINER_NAME",
            headers=NO_STORE_HEADERS,
        )

    def _run_restart() -> Dict[str, Any]:
        try:
            proc = subprocess.run(
                ["docker", "restart", container_name],
                capture_output=True,
                text=True,
                timeout=25,
                check=False,
            )
            return {
                "returncode": proc.returncode,
                "stdout": (proc.stdout or "").strip(),
                "stderr": (proc.stderr or "").strip(),
            }
        except Exception as exc:
            return {"returncode": -1, "stdout": "", "stderr": str(exc)}

    res = await asyncio.to_thread(_run_restart)
    if res["returncode"] != 0:
        err_msg = res["stderr"] or "ری‌استارت کانتینر ناموفق بود (ممکن است Docker متوقف باشد)."
        record_audit_log(
            admin_user.username,
            "container_restart_failed",
            target=container_name,
            ip_address=client_ip,
            status="error",
            detail=err_msg,
        )
        record_system_log("error", "ha", f"خطا در ری‌استارت کانتینر {container_name}: {err_msg}", house_id=house["house_id"])
        return build_error_response(
            status_code=503,
            detail=f"ری‌استارت کانتینر {container_name} انجام نشد: {err_msg}",
            stage="docker",
            error_code="CONTAINER_RESTART_FAILED",
            headers=NO_STORE_HEADERS,
        )

    record_audit_log(admin_user.username, "container_restart", target=container_name, ip_address=client_ip, status="ok")
    record_system_log("info", "ha", f"کانتینر {container_name} توسط مدیر ری‌استارت شد.", house_id=house["house_id"])
    return JSONResponse(
        status_code=200,
        content={"ok": True, "container_name": container_name, "house_id": house["house_id"]},
        headers=NO_STORE_HEADERS,
    )


@admin_router.get("/api/admin/logs")
async def admin_get_logs(
    house_id: str = Query(default="", max_length=32),
    level: str = Query(default="", max_length=16),
    category: str = Query(default="", max_length=24),
    q: str = Query(default="", max_length=120),
    limit: int = Query(default=150, ge=1, le=500),
    admin_user: AuthUser = Depends(require_admin_user),
):
    logs, audit_logs, houses = await asyncio.gather(
        asyncio.to_thread(list_system_logs, house_id=house_id, level=level, category=category, q=q, limit=limit),
        asyncio.to_thread(list_audit_logs, limit=50),
        asyncio.to_thread(list_houses, include_secrets=False, only_enabled=False),
    )
    return JSONResponse(
        status_code=200,
        content={
            "logs": logs,
            "audit_logs": audit_logs,
            "houses": [{"house_id": h["house_id"], "name": h["name"]} for h in houses],
        },
        headers=NO_STORE_HEADERS,
    )


@admin_router.get("/api/admin/logs/download")
async def admin_download_logs(
    request: Request,
    format: str = Query(default="csv", pattern="^(csv|json)$"),
    house_id: str = Query(default="", max_length=32),
    level: str = Query(default="", max_length=16),
    category: str = Query(default="", max_length=24),
    q: str = Query(default="", max_length=120),
    limit: int = Query(default=500, ge=1, le=500),
    admin_user: AuthUser = Depends(require_admin_user),
):
    rows = await asyncio.to_thread(
        list_system_logs,
        house_id=house_id,
        level=level,
        category=category,
        q=q,
        limit=limit,
    )
    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    record_audit_log(
        admin_user.username,
        "logs_export",
        target=format,
        ip_address=_client_ip(request),
        detail=f"rows={len(rows)}",
    )
    if format == "json":
        body = export_logs_json(rows)
        return Response(
            content=body,
            media_type="application/json; charset=utf-8",
            headers={
                **NO_STORE_HEADERS,
                "Content-Disposition": f'attachment; filename="ava-logs-{stamp}.json"',
            },
        )
    body = export_logs_csv(rows)
    return Response(
        content=body,
        media_type="text/csv; charset=utf-8",
        headers={
            **NO_STORE_HEADERS,
            "Content-Disposition": f'attachment; filename="ava-logs-{stamp}.csv"',
        },
    )


@admin_router.get("/api/admin/audit-logs")
async def admin_get_audit_logs(
    limit: int = Query(default=100, ge=1, le=500),
    admin_user: AuthUser = Depends(require_admin_user),
):
    rows = await asyncio.to_thread(list_audit_logs, limit=limit)
    return JSONResponse(status_code=200, content={"audit_logs": rows}, headers=NO_STORE_HEADERS)


# ---------------------------------------------------------------------------
# Phase 2 Stage 1: AI Configuration, Connection Test & Gemini Live Status
# ---------------------------------------------------------------------------
class AdminAiConfigUpdateRequest(BaseModel):
    api_key: Optional[str] = Field(default=None, max_length=256)
    model: str = Field(min_length=3, max_length=128)
    voice_name: str = Field(default="Zephyr", min_length=2, max_length=32)
    proxy_mode: Literal["auto", "custom", "direct"] = "auto"
    proxy_url: str = Field(default="", max_length=256)

    @field_validator("api_key", "model", "voice_name", "proxy_url", mode="before")
    @classmethod
    def _strip_ai_fields(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


def _mask_proxy_endpoint(raw_url: str) -> str:
    clean = (raw_url or "").strip()
    if not clean or clean.lower() in {"direct", "none", "off", "false", "0"}:
        return ""
    if "://" not in clean:
        clean = f"http://{clean}"
    parsed = urlparse(clean)
    host = parsed.hostname or ""
    port = f":{parsed.port}" if parsed.port else ""
    if not host:
        return ""
    return f"{parsed.scheme}://{host}{port}"


def _build_ai_config_payload() -> Dict[str, Any]:
    cfg = load_gemini_live_config()
    raw_proxy = os.getenv("GEMINI_PROXY_URL", "").strip()
    lowered = raw_proxy.lower()
    if lowered in {"direct", "none", "off", "false", "0"}:
        proxy_mode = "direct"
        display_proxy = ""
    elif not raw_proxy or raw_proxy.rstrip("/") == DEFAULT_GEMINI_PROXY_URL.rstrip("/"):
        proxy_mode = "auto"
        display_proxy = DEFAULT_GEMINI_PROXY_URL
    else:
        proxy_mode = "custom"
        display_proxy = _mask_proxy_endpoint(raw_proxy)

    return {
        "api_key_configured": bool(cfg.api_key),
        "api_key_masked": mask_secret(cfg.api_key),
        "model": cfg.model,
        "voice_name": cfg.voice_name,
        "api_version": cfg.api_version,
        "proxy_mode": proxy_mode,
        "proxy_url": display_proxy,
        "v2rayn_port_open": is_tcp_port_open("127.0.0.1", 10808, timeout=0.25),
        "suggested_models": [
            "gemini-4-live",
            "models/gemini-4-live",
            "models/gemini-2.5-flash-native-audio-preview-12-2025",
        ],
        "suggested_voices": ["Zephyr", "Puck", "Charon", "Kore", "Fenrir", "Aoede"],
    }


@admin_router.get("/api/admin/ai/config")
async def admin_get_ai_config(admin_user: AuthUser = Depends(require_admin_user)):
    payload = await asyncio.to_thread(_build_ai_config_payload)
    return JSONResponse(status_code=200, content=payload, headers=NO_STORE_HEADERS)


@admin_router.put("/api/admin/ai/config")
async def admin_update_ai_config(
    request: Request,
    payload: AdminAiConfigUpdateRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    client_ip = _client_ip(request)
    if re.search(r"[\s\r\n]", payload.model):
        return build_error_response(
            status_code=422,
            detail="نام مدل نباید شامل فاصله یا کاراکترهای نامعتبر باشد.",
            stage="ai",
            error_code="INVALID_MODEL_NAME",
            headers=NO_STORE_HEADERS,
        )
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]{1,31}", payload.voice_name):
        return build_error_response(
            status_code=422,
            detail="نام صدای انتخابی نامعتبر است.",
            stage="ai",
            error_code="INVALID_VOICE_NAME",
            headers=NO_STORE_HEADERS,
        )

    updates: Dict[str, str] = {
        "GEMINI_LIVE_MODEL": payload.model,
        "GEMINI_VOICE_NAME": payload.voice_name,
    }

    key_updated = False
    if payload.api_key:
        if len(payload.api_key) < 16 or re.search(r"[\s\r\n]", payload.api_key):
            return build_error_response(
                status_code=422,
                detail="فرمت کلید API جمینای معتبر نیست (حداقل ۱۶ کاراکتر بدون فاصله).",
                stage="ai",
                error_code="INVALID_API_KEY",
                headers=NO_STORE_HEADERS,
            )
        updates["GEMINI_API_KEY"] = payload.api_key
        key_updated = True

    if payload.proxy_mode == "direct":
        updates["GEMINI_PROXY_URL"] = "direct"
    elif payload.proxy_mode == "auto":
        updates["GEMINI_PROXY_URL"] = DEFAULT_GEMINI_PROXY_URL
    else:
        raw_p = (payload.proxy_url or "").strip()
        if not raw_p or re.search(r"[\s\r\n]", raw_p):
            return build_error_response(
                status_code=422,
                detail="برای حالت پروکسی سفارشی باید یک آدرس معتبر وارد کنید.",
                stage="ai",
                error_code="INVALID_PROXY_URL",
                headers=NO_STORE_HEADERS,
            )
        if "://" not in raw_p:
            raw_p = f"http://{raw_p}"
        parsed_p = urlparse(raw_p)
        if parsed_p.scheme.lower() not in {"http", "https", "socks5", "socks5h"} or not parsed_p.hostname or not parsed_p.port:
            return build_error_response(
                status_code=422,
                detail="آدرس پروکسی باید شامل پروتکل، هاست و پورت معتبر باشد (مثلاً http://127.0.0.1:10808).",
                stage="ai",
                error_code="INVALID_PROXY_URL",
                headers=NO_STORE_HEADERS,
            )
        updates["GEMINI_PROXY_URL"] = f"{parsed_p.scheme.lower()}://{parsed_p.hostname}:{parsed_p.port}"

    await asyncio.to_thread(update_env_vars, updates, env_path=ADMIN_ENV_PATH)

    cfg_after = _build_ai_config_payload()
    audit_detail = (
        f"model={payload.model} voice={payload.voice_name} proxy_mode={payload.proxy_mode} "
        f"key_changed={key_updated} key_masked={cfg_after['api_key_masked']}"
    )
    record_audit_log(
        admin_user.username,
        "ai_config_update",
        target="gemini",
        ip_address=client_ip,
        status="ok",
        detail=audit_detail,
    )
    record_system_log(
        "info",
        "gemini",
        f"تنظیمات هوش مصنوعی توسط {admin_user.username} ذخیره شد (مدل: {payload.model}، کلید: {cfg_after['api_key_masked']}).",
    )
    return JSONResponse(status_code=200, content={"ok": True, "config": cfg_after}, headers=NO_STORE_HEADERS)


@admin_router.get("/api/admin/ai/status")
async def admin_get_ai_status(admin_user: AuthUser = Depends(require_admin_user)):
    runtime, config_payload, raw_houses, gemini_logs = await asyncio.gather(
        asyncio.to_thread(get_gemini_runtime_status),
        asyncio.to_thread(_build_ai_config_payload),
        asyncio.to_thread(list_houses, include_secrets=False, only_enabled=True),
        asyncio.to_thread(list_system_logs, category="gemini", limit=20),
    )

    ha_checks = await asyncio.gather(
        *[asyncio.to_thread(check_ha_floor_health, int(h["floor_number"]), 1.2) for h in raw_houses]
    )
    ha_online_count = sum(1 for c in ha_checks if c.get("online"))
    recent_errors = [l for l in gemini_logs if l.get("level") in {"error", "warn"}][:8]

    pipeline = [
        {
            "step": "ws_live",
            "title": "گوشی ← WebSocket (/ws/live)",
            "ok": True,
            "detail": "آماده پذیرش استریم صوتی PCM 16kHz و پیام‌های متنی",
        },
        {
            "step": "gemini_auth",
            "title": "سرور ← Gemini Live API",
            "ok": bool(config_payload["api_key_configured"]) and runtime.get("last_test_ok") is not False,
            "detail": (
                f"مدل: {config_payload['model']} | کلید: {config_payload['api_key_masked'] or 'تنظیم‌نشده'} | "
                f"مسیر: {runtime['proxy_url'] or ('TUN سیستم (' + (runtime.get('tun_vpn_name') or 'VPN') + ')' if runtime.get('route_mode') == 'tun_direct' else 'مستقیم')}"
            ),
        },
        {
            "step": "ha_tools",
            "title": "Function Calling ← Home Assistant",
            "ok": ha_online_count > 0,
            "detail": (
                f"{ha_online_count} از {len(ha_checks)} کانتینر HA آنلاین است"
                if ha_online_count > 0
                else "کانتینرهای HA فعلاً آفلاین هستند (گفتگوی آزاد صوتی کار می‌کند؛ فرمان تجهیزات نیازمند اجرای Docker است)"
            ),
        },
        {
            "step": "audio_out",
            "title": "جواب صوتی به گوشی (PCM 24kHz)",
            "ok": True,
            "detail": f"خروجی صدای فارسی ({config_payload['voice_name']} / 24kHz AudioTrack) + زیرنویس زنده فعال است",
        },
    ]

    return JSONResponse(
        status_code=200,
        content={
            "runtime": runtime,
            "config": config_payload,
            "recent_errors": recent_errors,
            "recent_events": gemini_logs[:10],
            "voice_pipeline": pipeline,
            "ha_online_count": ha_online_count,
            "ha_total_count": len(ha_checks),
        },
        headers=NO_STORE_HEADERS,
    )


@admin_router.post("/api/admin/ai/test")
async def admin_test_ai_connection(request: Request, admin_user: AuthUser = Depends(require_admin_user)):
    client_ip = _client_ip(request)
    res = await test_gemini_live_connection(timeout=18.0)
    record_audit_log(
        admin_user.username,
        "ai_test_connection",
        target=res.get("model", ""),
        ip_address=client_ip,
        status="ok" if res.get("ok") else "error",
        detail=f"latency_ms={res.get('latency_ms', 0)} proxy={res.get('proxy_used', '')}",
    )
    record_system_log(
        "info" if res.get("ok") else "error",
        "gemini",
        res.get("detail", ""),
    )
    return JSONResponse(status_code=200, content=res, headers=NO_STORE_HEADERS)


# ---------------------------------------------------------------------------
# Stage 2: Live Network Adapters, Mode Switch & Elevated Task Trigger
# ---------------------------------------------------------------------------
class AdminNetworkApplyRequest(BaseModel):
    mode: Literal["auto", "wifi_only", "lan_only", "both"] = "auto"
    wifi_static_ip: Optional[str] = Field(default=None, max_length=64)
    ethernet_static_ip: Optional[str] = Field(default=None, max_length=64)
    apply_windows_ip: bool = False

    @field_validator("wifi_static_ip", "ethernet_static_ip", mode="before")
    @classmethod
    def _strip_net_ips(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


def _is_scheduled_task_present(task_name: str = "AVA_Network_Apply") -> bool:
    if os.name != "nt":
        return False
    try:
        proc = subprocess.run(
            ["schtasks", "/Query", "/TN", task_name],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        return proc.returncode == 0
    except Exception:
        return False


def _build_network_status_payload() -> Dict[str, Any]:
    cfg = load_network_config_file()
    adapters = get_lan_adapters_snapshot()
    active_ips = detect_active_lan_ips()
    res_path = BASE_DIR / "storage" / "network_switch_result.json"
    last_result: Dict[str, Any] = {}
    if res_path.exists():
        try:
            import json as _json

            loaded = _json.loads(res_path.read_text(encoding="utf-8-sig"))
            if isinstance(loaded, dict):
                last_result = loaded
        except Exception:
            pass
    return {
        "mode": get_network_preference(),
        "network_mode": get_network_mode(),
        "active_lan_ips": active_ips,
        "primary_lan_ip": detect_primary_lan_ip(),
        "mdns_active": mdns_advertiser.is_active,
        "mdns_hosts": mdns_advertiser.registered_hosts,
        "adapters": adapters,
        "config": {
            "wifi_static_ip": str(cfg.get("wifi_static_ip") or "192.168.1.230"),
            "ethernet_static_ip": str(cfg.get("ethernet_static_ip") or "192.168.1.231"),
            "prefix_length": int(cfg.get("prefix_length") or 24),
            "verify_timeout_seconds": int(cfg.get("verify_timeout_seconds") or 30),
        },
        "network_task_registered": _is_scheduled_task_present("AVA_Network_Apply"),
        "last_switch_result": last_result,
    }


@admin_router.get("/api/admin/network/status")
async def admin_get_network_status(admin_user: AuthUser = Depends(require_admin_user)):
    payload = await asyncio.to_thread(_build_network_status_payload)
    return JSONResponse(status_code=200, content=payload, headers=NO_STORE_HEADERS)


@admin_router.post("/api/admin/network/apply")
async def admin_apply_network_switch(
    request: Request,
    payload: AdminNetworkApplyRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    import ipaddress
    import json as _json

    client_ip = _client_ip(request)
    updates: Dict[str, Any] = {"network_mode": payload.mode}
    for field_name, val in (
        ("wifi_static_ip", payload.wifi_static_ip),
        ("ethernet_static_ip", payload.ethernet_static_ip),
    ):
        if val:
            try:
                ip_obj = ipaddress.IPv4Address(val)
                if not ip_obj.is_private or ip_obj.is_loopback or ip_obj.is_link_local:
                    raise ValueError("IP باید در رنج شبکه خصوصی LAN باشد.")
            except ValueError:
                return build_error_response(
                    status_code=422,
                    detail=f"آدرس IPv4 نامعتبر برای {field_name}: {val}",
                    stage="network",
                    error_code="INVALID_LAN_IP",
                    headers=NO_STORE_HEADERS,
                )
            updates[field_name] = val

    saved_cfg = await asyncio.to_thread(save_network_config_file, updates)
    applied_pref = set_network_preference(payload.mode)

    task_triggered = False
    task_error = ""
    switch_result: Dict[str, Any] = {}

    if payload.apply_windows_ip and os.name == "nt":
        task_ok = await asyncio.to_thread(_is_scheduled_task_present, "AVA_Network_Apply")
        if not task_ok:
            task_error = (
                "Task زمان‌بندی‌شده AVA_Network_Apply هنوز ثبت نشده است. "
                "برای اعمال IP ثابت از پنل، یک‌بار Start-AVA.bat یا First-Run-Setup.ps1 را با دسترسی Administrator اجرا کنید."
            )
        else:
            req_id = secrets.token_hex(8)
            req_file = BASE_DIR / "storage" / "network_switch_request.json"
            res_file = BASE_DIR / "storage" / "network_switch_result.json"
            req_file.parent.mkdir(parents=True, exist_ok=True)
            req_file.write_text(
                _json.dumps(
                    {
                        "request_id": req_id,
                        "mode": applied_pref,
                        "wifi_ip": str(saved_cfg.get("wifi_static_ip") or "192.168.1.230"),
                        "ethernet_ip": str(saved_cfg.get("ethernet_static_ip") or "192.168.1.231"),
                        "requested_by": admin_user.username,
                        "requested_at": time.time(),
                    },
                    ensure_ascii=False,
                    indent=2,
                ),
                encoding="utf-8",
            )

            def _run_elevated_task() -> Dict[str, Any]:
                proc = subprocess.run(
                    ["schtasks", "/Run", "/TN", "AVA_Network_Apply"],
                    capture_output=True,
                    text=True,
                    timeout=10,
                    check=False,
                )
                if proc.returncode != 0:
                    return {"ok": False, "error": (proc.stderr or proc.stdout or "schtasks failed").strip()}
                deadline = time.monotonic() + 35.0
                while time.monotonic() < deadline:
                    if res_file.exists():
                        try:
                            data = _json.loads(res_file.read_text(encoding="utf-8-sig"))
                            if isinstance(data, dict) and data.get("request_id") == req_id:
                                return data
                        except Exception:
                            pass
                    time.sleep(0.8)
                return {"ok": False, "error": "مهلت انتظار برای نتیجه Task شبکه به پایان رسید."}

            switch_result = await asyncio.to_thread(_run_elevated_task)
            task_triggered = True
            if not switch_result.get("ok"):
                task_error = str(switch_result.get("error") or "اعمال IP در ویندوز ناموفق بود.")

    # Immediately refresh mDNS & heartbeat live without restarting server
    await asyncio.to_thread(mdns_advertiser.refresh)
    hb_status = await asyncio.to_thread(heartbeat_manager.run_once)

    record_audit_log(
        admin_user.username,
        "network_switch",
        target=applied_pref,
        ip_address=client_ip,
        status="ok" if not task_error else "warn",
        detail=f"apply_ip={payload.apply_windows_ip} task={task_triggered} active_ips={detect_active_lan_ips()}",
    )
    record_system_log(
        "info" if not task_error else "warn",
        "network",
        f"حالت شبکه توسط {admin_user.username} به '{applied_pref}' تغییر یافت (IPهای فعال: {', '.join(detect_active_lan_ips()) or '-'}).",
        detail=task_error,
    )

    status_payload = await asyncio.to_thread(_build_network_status_payload)
    return JSONResponse(
        status_code=200,
        content={
            "ok": not bool(task_error),
            "mode": applied_pref,
            "task_triggered": task_triggered,
            "task_error": task_error,
            "switch_result": switch_result,
            "heartbeat": hb_status,
            "status": status_payload,
        },
        headers=NO_STORE_HEADERS,
    )


# ---------------------------------------------------------------------------
# Stage 3: Ports, System Health, Alert Rules & Safe Backups (Phase 2)
# ---------------------------------------------------------------------------
_ALERT_RULES_PATH = BASE_DIR / "storage" / "alert_rules.json"
_SAFE_BACKUP_NAME_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._-]{2,80}\.(zip|json)$")


class AdminPortUpdateRequest(BaseModel):
    gateway_port: int = Field(default=8000, ge=1024, le=65535)
    house_ports: Dict[str, int] = Field(default_factory=dict)


class AdminAlertRulesRequest(BaseModel):
    cpu_threshold_pct: int = Field(default=85, ge=20, le=99)
    ram_threshold_pct: int = Field(default=90, ge=20, le=99)
    disk_threshold_pct: int = Field(default=90, ge=20, le=99)
    ha_offline_alert: bool = True
    quota_alert: bool = True


def _load_alert_rules() -> Dict[str, Any]:
    defaults: Dict[str, Any] = {
        "cpu_threshold_pct": 85,
        "ram_threshold_pct": 90,
        "disk_threshold_pct": 90,
        "ha_offline_alert": True,
        "quota_alert": True,
    }
    if _ALERT_RULES_PATH.exists():
        try:
            import json as _json

            loaded = _json.loads(_ALERT_RULES_PATH.read_text(encoding="utf-8-sig"))
            if isinstance(loaded, dict):
                defaults.update(loaded)
        except Exception:
            pass
    return defaults


def _save_alert_rules(rules: Dict[str, Any]) -> Dict[str, Any]:
    import json as _json

    _ALERT_RULES_PATH.parent.mkdir(parents=True, exist_ok=True)
    _ALERT_RULES_PATH.write_text(_json.dumps(rules, ensure_ascii=False, indent=2), encoding="utf-8")
    return rules


def _inspect_ports_state() -> Dict[str, Any]:
    import psutil

    gw_port = int(os.getenv("PORT", "8000"))
    udp_disc_port = 8001
    houses = list_houses(include_secrets=False, only_enabled=False)

    listening_ports: Dict[int, str] = {}
    try:
        for conn in psutil.net_connections(kind="tcp"):
            if conn.status == "LISTEN" and conn.laddr:
                p = int(conn.laddr.port)
                if p not in listening_ports:
                    listening_ports[p] = f"pid={conn.pid or '-'}"
    except Exception:
        pass

    port_owners: Dict[int, List[str]] = {}
    port_owners.setdefault(gw_port, []).append("AVA Gateway HTTP/WS")
    port_owners.setdefault(udp_disc_port, []).append("AVA UDP Discovery")
    for h in houses:
        hp = int(h.get("ha_port") or 8123)
        port_owners.setdefault(hp, []).append(f"House {h['house_id']} ({h['name']})")

    conflicts: List[Dict[str, Any]] = []
    for p, owners in sorted(port_owners.items()):
        if len(owners) > 1:
            conflicts.append({"port": p, "reason": "تداخل پورت بین سرویس‌های AVA", "owners": owners})

    entries: List[Dict[str, Any]] = [
        {
            "service": "AVA Gateway (HTTP/WS)",
            "key": "gateway",
            "protocol": "TCP",
            "port": gw_port,
            "in_use": gw_port in listening_ports,
            "process": listening_ports.get(gw_port, ""),
            "conflict": len(port_owners.get(gw_port, [])) > 1,
        },
        {
            "service": "AVA LAN Discovery",
            "key": "udp_discovery",
            "protocol": "UDP",
            "port": udp_disc_port,
            "in_use": True,
            "process": "ava-udp",
            "conflict": len(port_owners.get(udp_disc_port, [])) > 1,
        },
    ]
    for h in houses:
        hp = int(h.get("ha_port") or 8123)
        entries.append(
            {
                "service": f"HA — {h['name']} ({h['house_id']})",
                "key": h["house_id"],
                "protocol": "TCP",
                "port": hp,
                "in_use": hp in listening_ports,
                "process": listening_ports.get(hp, ""),
                "conflict": len(port_owners.get(hp, [])) > 1,
            }
        )

    return {
        "gateway_port": gw_port,
        "udp_discovery_port": udp_disc_port,
        "entries": entries,
        "conflicts": conflicts,
    }


@admin_router.get("/api/admin/system/ports")
async def admin_get_ports(admin_user: AuthUser = Depends(require_admin_user)):
    payload = await asyncio.to_thread(_inspect_ports_state)
    return JSONResponse(status_code=200, content=payload, headers=NO_STORE_HEADERS)


@admin_router.put("/api/admin/system/ports")
async def admin_update_ports(
    request: Request,
    payload: AdminPortUpdateRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    client_ip = _client_ip(request)
    houses = await asyncio.to_thread(list_houses, include_secrets=False, only_enabled=False)
    used_ports: Dict[int, str] = {8001: "AVA UDP Discovery", payload.gateway_port: "AVA Gateway"}
    if payload.gateway_port in (8001, 10808, 10810, 10820):
        return build_error_response(
            status_code=409,
            detail=f"پورت {payload.gateway_port} برای سرویس‌های سیستمی رزرو شده است.",
            stage="ports",
            error_code="PORT_CONFLICT",
            headers=NO_STORE_HEADERS,
        )

    for h in houses:
        hid = str(h["house_id"])
        target_p = int(payload.house_ports.get(hid, h["ha_port"]))
        if target_p < 1024 or target_p > 65535:
            return build_error_response(
                status_code=422,
                detail=f"پورت خانه {hid} باید بین ۱۰۲۴ تا ۶۵۵۳۵ باشد.",
                stage="ports",
                error_code="INVALID_PORT",
                headers=NO_STORE_HEADERS,
            )
        if target_p in used_ports:
            return build_error_response(
                status_code=409,
                detail=f"تداخل پورت {target_p}: هم‌زمان برای «{used_ports[target_p]}» و «{hid}» انتخاب شده است.",
                stage="ports",
                error_code="PORT_CONFLICT",
                headers=NO_STORE_HEADERS,
            )
        used_ports[target_p] = hid

    # Check if newly selected gateway port is already bound by a non-AVA process
    cur_gw = int(os.getenv("PORT", "8000"))
    if payload.gateway_port != cur_gw and is_tcp_port_open("127.0.0.1", payload.gateway_port, timeout=0.25):
        return build_error_response(
            status_code=409,
            detail=f"پورت {payload.gateway_port} هم‌اکنون توسط برنامه دیگری روی سیستم اشغال شده است.",
            stage="ports",
            error_code="PORT_IN_USE",
            headers=NO_STORE_HEADERS,
        )

    await asyncio.to_thread(update_env_vars, {"PORT": str(payload.gateway_port)}, env_path=ADMIN_ENV_PATH)
    await asyncio.to_thread(save_network_config_file, {"server_port": payload.gateway_port})
    for h in houses:
        hid = str(h["house_id"])
        if hid in payload.house_ports and int(payload.house_ports[hid]) != int(h["ha_port"]):
            await asyncio.to_thread(update_house, hid, ha_port=int(payload.house_ports[hid]))

    record_audit_log(
        admin_user.username,
        "ports_update",
        target="system_ports",
        ip_address=client_ip,
        detail=f"gateway={payload.gateway_port} houses={payload.house_ports}",
    )
    record_system_log("info", "system", f"تنظیمات پورت توسط {admin_user.username} ذخیره شد (Gateway={payload.gateway_port}).")
    out = await asyncio.to_thread(_inspect_ports_state)
    return JSONResponse(status_code=200, content={"ok": True, **out}, headers=NO_STORE_HEADERS)


@admin_router.get("/api/admin/system/health")
async def admin_get_system_health(admin_user: AuthUser = Depends(require_admin_user)):
    sys_stats, houses_bundle, rules, runtime = await asyncio.gather(
        asyncio.to_thread(collect_admin_system_stats),
        _collect_houses_enriched(),
        asyncio.to_thread(_load_alert_rules),
        asyncio.to_thread(get_gemini_runtime_status),
    )
    cpu_pct = float((sys_stats.get("cpu") or {}).get("percent") or 0)
    ram_pct = float((sys_stats.get("memory") or {}).get("percent") or 0)
    disk_pct = float((sys_stats.get("disk") or {}).get("percent") or 0)
    active_alerts: List[Dict[str, str]] = []
    if cpu_pct >= rules["cpu_threshold_pct"]:
        active_alerts.append({"level": "warn", "title": f"مصرف CPU بالا ({cpu_pct:.0f}%)", "detail": f"آستانه هشدار: {rules['cpu_threshold_pct']}%"})
    if ram_pct >= rules["ram_threshold_pct"]:
        active_alerts.append({"level": "error", "title": f"مصرف RAM بالا ({ram_pct:.0f}%)", "detail": f"آستانه هشدار: {rules['ram_threshold_pct']}%"})
    if disk_pct >= rules["disk_threshold_pct"]:
        active_alerts.append({"level": "error", "title": f"ظرفیت دیسک پر است ({disk_pct:.0f}%)", "detail": f"آستانه هشدار: {rules['disk_threshold_pct']}%"})
    if rules.get("ha_offline_alert"):
        for h in houses_bundle["houses"]:
            if not h["ha_online"]:
                active_alerts.append({"level": "warn", "title": f"HA خانه {h['house_id']} آفلاین است", "detail": h["ha_detail"]})
    if rules.get("quota_alert") and runtime.get("usage", {}).get("last_quota_error"):
        active_alerts.append({"level": "warn", "title": "خطای سهمیه / 429 جمینای ثبت شده", "detail": runtime["usage"]["last_quota_error"]})

    return JSONResponse(
        status_code=200,
        content={
            "hardware": sys_stats,
            "docker": houses_bundle["docker"],
            "houses": houses_bundle["houses"],
            "services": {
                "mdns_active": mdns_advertiser.is_active,
                "mdns_hosts": mdns_advertiser.registered_hosts,
                "heartbeat": heartbeat_manager.get_status(),
            },
            "rules": rules,
            "active_alerts": active_alerts,
        },
        headers=NO_STORE_HEADERS,
    )


@admin_router.get("/api/admin/alerts/rules")
async def admin_get_alert_rules(admin_user: AuthUser = Depends(require_admin_user)):
    rules = await asyncio.to_thread(_load_alert_rules)
    return JSONResponse(status_code=200, content={"rules": rules}, headers=NO_STORE_HEADERS)


@admin_router.put("/api/admin/alerts/rules")
async def admin_update_alert_rules(
    request: Request,
    payload: AdminAlertRulesRequest,
    admin_user: AuthUser = Depends(require_admin_user),
):
    saved = await asyncio.to_thread(_save_alert_rules, payload.model_dump())
    record_audit_log(
        admin_user.username,
        "alert_rules_update",
        target="alert_rules",
        ip_address=_client_ip(request),
        detail=f"cpu={payload.cpu_threshold_pct} ram={payload.ram_threshold_pct} disk={payload.disk_threshold_pct}",
    )
    return JSONResponse(status_code=200, content={"ok": True, "rules": saved}, headers=NO_STORE_HEADERS)


def _list_backups_metadata() -> List[Dict[str, Any]]:
    backup_dir = BASE_DIR / "backups"
    if not backup_dir.exists():
        return []
    items: List[Dict[str, Any]] = []
    for p in sorted(backup_dir.iterdir(), key=lambda x: x.stat().st_mtime, reverse=True):
        if not p.is_file() or not _SAFE_BACKUP_NAME_RE.fullmatch(p.name):
            continue
        st = p.stat()
        items.append(
            {
                "name": p.name,
                "size_kb": round(st.st_size / 1024.0, 1),
                "modified_at": datetime.fromtimestamp(st.st_mtime, tz=timezone.utc).isoformat(),
            }
        )
    return items[:30]


def _create_safe_backup_zip() -> Dict[str, Any]:
    import zipfile

    backup_dir = BASE_DIR / "backups"
    backup_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    zip_name = f"ava-backup-{stamp}.zip"
    zip_path = backup_dir / zip_name

    # Explicitly only include non-secret operational state (never .env)
    candidates = [
        (BASE_DIR / "storage" / "ava_bms.db", "storage/ava_bms.db"),
        (BASE_DIR / "storage" / "users.json", "storage/users.json"),
        (BASE_DIR / "config" / "network_config.json", "config/network_config.json"),
        (BASE_DIR / "storage" / "alert_rules.json", "storage/alert_rules.json"),
        (BASE_DIR / "backups" / "network_backup.json", "backups/network_backup.json"),
    ]
    included: List[str] = []
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for src, arcname in candidates:
            if src.exists() and src.is_file():
                zf.write(src, arcname=arcname)
                included.append(arcname)
    return {
        "name": zip_name,
        "size_kb": round(zip_path.stat().st_size / 1024.0, 1),
        "included": included,
    }


@admin_router.get("/api/admin/backups/list")
async def admin_list_backups(admin_user: AuthUser = Depends(require_admin_user)):
    items = await asyncio.to_thread(_list_backups_metadata)
    return JSONResponse(status_code=200, content={"backups": items}, headers=NO_STORE_HEADERS)


@admin_router.post("/api/admin/backups/create")
async def admin_create_backup(request: Request, admin_user: AuthUser = Depends(require_admin_user)):
    created = await asyncio.to_thread(_create_safe_backup_zip)
    record_audit_log(
        admin_user.username,
        "backup_create",
        target=created["name"],
        ip_address=_client_ip(request),
        detail=f"files={len(created['included'])}",
    )
    record_system_log("info", "system", f"نسخه پشتیبان {created['name']} توسط {admin_user.username} ایجاد شد.")
    return JSONResponse(status_code=200, content={"ok": True, "backup": created}, headers=NO_STORE_HEADERS)


@admin_router.get("/api/admin/backups/download/{filename}")
async def admin_download_backup(filename: str, admin_user: AuthUser = Depends(require_admin_user)):
    from fastapi.responses import FileResponse

    if not _SAFE_BACKUP_NAME_RE.fullmatch(filename):
        raise HTTPException(status_code=400, detail="نام فایل بکاپ نامعتبر است.")
    target = (BASE_DIR / "backups" / filename).resolve()
    backup_root = (BASE_DIR / "backups").resolve()
    if backup_root not in target.parents or not target.exists() or not target.is_file():
        raise HTTPException(status_code=404, detail="فایل بکاپ یافت نشد.")
    return FileResponse(target, filename=filename, headers=NO_STORE_HEADERS)
