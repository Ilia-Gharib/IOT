import asyncio
import base64
import contextlib
import json
import logging
import os
import secrets
import socket
import threading
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Set, Tuple

from fastapi import WebSocket, WebSocketDisconnect
from google import genai
from google.genai import errors as genai_errors
from google.genai import types
from websockets.exceptions import WebSocketException

try:
    from app.auth import AuthUser, _db_lock, get_db_connection, init_db, sanitize_for_log, save_voice_transcript
    from app.config import (
        clear_stale_loopback_proxy_env,
        detect_active_tun_vpn,
        ensure_no_proxy_env,
        resolve_gemini_proxy,
        resolve_gemini_route,
    )
    from app.ha_client import get_floor_entities_summary
    from app.services.ha_tools import ToolHandler, build_ha_live_tools, execute_ha_tool_call
except ImportError:
    from auth import AuthUser, _db_lock, get_db_connection, init_db, sanitize_for_log, save_voice_transcript
    from config import (
        clear_stale_loopback_proxy_env,
        detect_active_tun_vpn,
        ensure_no_proxy_env,
        resolve_gemini_proxy,
        resolve_gemini_route,
    )
    from ha_client import get_floor_entities_summary
    from services.ha_tools import ToolHandler, build_ha_live_tools, execute_ha_tool_call

logger = logging.getLogger("SmartBuildingVoiceGateway.GeminiLive")

INPUT_PCM_MIME_TYPE = "audio/pcm;rate=16000"
OUTPUT_PCM_SAMPLE_RATE = 24000
MAX_WS_RECONNECT_ATTEMPTS = 5
_QUOTA_COOLDOWN_SECONDS = 60.0
_QUOTA_COOLDOWN_UNTIL = 0.0
_QUOTA_COOLDOWN_LOCK = threading.Lock()
_ACTIVE_USER_FLOOR_SESSIONS: Dict[Tuple[str, int], "GeminiLiveWebSocketBridge"] = {}
_SESSION_REGISTRY_LOCK = asyncio.Lock()


def get_quota_cooldown_remaining() -> int:
    with _QUOTA_COOLDOWN_LOCK:
        rem = _QUOTA_COOLDOWN_UNTIL - time.monotonic()
        return max(0, int(round(rem))) if rem > 0 else 0


def trigger_quota_cooldown(seconds: float = _QUOTA_COOLDOWN_SECONDS) -> int:
    global _QUOTA_COOLDOWN_UNTIL
    dur = max(60.0, float(seconds))
    with _QUOTA_COOLDOWN_LOCK:
        _QUOTA_COOLDOWN_UNTIL = max(_QUOTA_COOLDOWN_UNTIL, time.monotonic() + dur)
    return int(dur)


def reset_quota_cooldown_for_tests() -> None:
    global _QUOTA_COOLDOWN_UNTIL
    with _QUOTA_COOLDOWN_LOCK:
        _QUOTA_COOLDOWN_UNTIL = 0.0


def _enable_tcp_nodelay_on_websocket(websocket: Any) -> None:
    """Enables TCP_NODELAY on the ASGI client socket when exposed so 32ms PCM chunks flush immediately."""
    try:
        transport = getattr(websocket, "transport", None)
        if transport is None:
            send_fn = getattr(websocket, "_send", None)
            transport = getattr(getattr(send_fn, "__self__", None), "transport", None)
        sock = transport.get_extra_info("socket") if transport is not None and hasattr(transport, "get_extra_info") else None
        if sock is not None:
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    except Exception:
        pass
_RESUMPTION_CACHE_TTL_SECONDS = 600.0
_SESSION_RESUMPTION_CACHE: Dict[str, Tuple[float, str, str]] = {}
_RESUMPTION_CACHE_LOCK = threading.Lock()

_GEMINI_METRICS_LOCK = threading.Lock()
_GEMINI_METRICS: Dict[str, Any] = {
    "active_sessions": 0,
    "total_sessions": 0,
    "total_requests": 0,
    "total_tool_calls": 0,
    "total_upstream_reconnects": 0,
    "total_client_resumes": 0,
    "total_playback_underruns": 0,
    "last_in_chunk_gap_ms": 0.0,
    "last_out_chunk_gap_ms": 0.0,
    "last_connect_latency_ms": 0,
    "last_connected_at": 0.0,
    "last_error": "",
    "last_error_at": 0.0,
    "last_quota_error": "",
    "last_quota_error_at": 0.0,
    "last_test_ok": None,
    "last_test_latency_ms": 0,
    "last_test_reply": "",
    "last_test_detail": "",
    "last_test_at": 0.0,
}


def _ensure_usage_table() -> None:
    init_db()
    with _db_lock:
        conn = get_db_connection()
        try:
            with conn:
                conn.execute(
                    """
                    CREATE TABLE IF NOT EXISTS gemini_usage_daily (
                        date_key TEXT PRIMARY KEY,
                        sessions_count INTEGER NOT NULL DEFAULT 0,
                        requests_count INTEGER NOT NULL DEFAULT 0,
                        tool_calls_count INTEGER NOT NULL DEFAULT 0,
                        quota_errors_count INTEGER NOT NULL DEFAULT 0,
                        last_quota_error TEXT DEFAULT '',
                        last_quota_error_at REAL DEFAULT 0.0
                    )
                    """
                )
                conn.execute(
                    """
                    CREATE TABLE IF NOT EXISTS floor_voice_usage (
                        date_key TEXT NOT NULL,
                        month_key TEXT NOT NULL,
                        floor INTEGER NOT NULL,
                        used_seconds REAL NOT NULL DEFAULT 0.0,
                        PRIMARY KEY (date_key, floor)
                    )
                    """
                )
        finally:
            conn.close()


def _floor_quotas_config_path() -> Any:
    from pathlib import Path
    return Path(__file__).resolve().parent.parent.parent / "config" / "floor_quotas.json"


def load_floor_quotas_config() -> Dict[str, Any]:
    defaults: Dict[str, Any] = {
        "default_daily_minutes": 10.0,
        "default_monthly_minutes": 300.0,
        "floors": {},
    }
    p = _floor_quotas_config_path()
    if p.exists():
        try:
            loaded = json.loads(p.read_text(encoding="utf-8-sig"))
            if isinstance(loaded, dict):
                defaults.update(loaded)
        except Exception:
            pass
    return defaults


def get_floor_quota_limits(floor: int) -> Tuple[float, float]:
    cfg = load_floor_quotas_config()
    daily = float(cfg.get("default_daily_minutes") or 10.0)
    monthly = float(cfg.get("default_monthly_minutes") or 300.0)
    floors_map = cfg.get("floors")
    if isinstance(floors_map, dict):
        f_cfg = floors_map.get(str(int(floor)))
        if isinstance(f_cfg, dict):
            if "daily_minutes" in f_cfg:
                daily = float(f_cfg["daily_minutes"])
            if "monthly_minutes" in f_cfg:
                monthly = float(f_cfg["monthly_minutes"])
    return max(0.0, daily), max(0.0, monthly)


def get_floor_voice_usage_summary(floor: int) -> Dict[str, Any]:
    _ensure_usage_table()
    now = datetime.now(tz=timezone.utc)
    day_key = now.strftime("%Y-%m-%d")
    month_key = now.strftime("%Y-%m")
    daily_limit_min, monthly_limit_min = get_floor_quota_limits(floor)
    daily_sec = 0.0
    monthly_sec = 0.0
    try:
        with _db_lock:
            conn = get_db_connection()
            try:
                d_row = conn.execute(
                    "SELECT COALESCE(used_seconds, 0.0) AS s FROM floor_voice_usage WHERE date_key = ? AND floor = ?",
                    (day_key, int(floor)),
                ).fetchone()
                if d_row:
                    daily_sec = float(d_row["s"] or 0.0)
                m_row = conn.execute(
                    "SELECT COALESCE(SUM(used_seconds), 0.0) AS s FROM floor_voice_usage WHERE month_key = ? AND floor = ?",
                    (month_key, int(floor)),
                ).fetchone()
                if m_row:
                    monthly_sec = float(m_row["s"] or 0.0)
            finally:
                conn.close()
    except Exception:
        pass
    return {
        "floor": int(floor),
        "daily_used_minutes": round(daily_sec / 60.0, 2),
        "monthly_used_minutes": round(monthly_sec / 60.0, 2),
        "daily_limit_minutes": daily_limit_min,
        "monthly_limit_minutes": monthly_limit_min,
    }


def check_floor_voice_quota(floor: int) -> Tuple[bool, str, Dict[str, Any]]:
    summary = get_floor_voice_usage_summary(floor)
    d_lim = summary["daily_limit_minutes"]
    m_lim = summary["monthly_limit_minutes"]
    if d_lim > 0 and summary["daily_used_minutes"] >= d_lim:
        return (
            False,
            f"سهمیه صوتی روزانه طبقه {int(floor)} ({d_lim:g} دقیقه) به پایان رسیده است.",
            summary,
        )
    if m_lim > 0 and summary["monthly_used_minutes"] >= m_lim:
        return (
            False,
            f"سهمیه صوتی ماهانه طبقه {int(floor)} ({m_lim:g} دقیقه) به پایان رسیده است.",
            summary,
        )
    return True, "", summary


def record_floor_voice_seconds(floor: int, seconds: float) -> None:
    if seconds <= 0.0:
        return
    try:
        _ensure_usage_table()
        now = datetime.now(tz=timezone.utc)
        day_key = now.strftime("%Y-%m-%d")
        month_key = now.strftime("%Y-%m")
        with _db_lock:
            conn = get_db_connection()
            try:
                with conn:
                    conn.execute(
                        """
                        INSERT INTO floor_voice_usage (date_key, month_key, floor, used_seconds)
                        VALUES (?, ?, ?, ?)
                        ON CONFLICT(date_key, floor) DO UPDATE SET
                            used_seconds = used_seconds + excluded.used_seconds
                        """,
                        (day_key, month_key, int(floor), float(seconds)),
                    )
            finally:
                conn.close()
    except Exception:
        pass


def _record_usage_delta(
    *,
    sessions: int = 0,
    requests: int = 0,
    tool_calls: int = 0,
    quota_errors: int = 0,
    quota_error_msg: str = "",
) -> None:
    today_key = datetime.now(tz=timezone.utc).strftime("%Y-%m-%d")
    now = time.time()
    clean_q = sanitize_for_log(quota_error_msg, 240) if quota_error_msg else ""
    try:
        _ensure_usage_table()
        with _db_lock:
            conn = get_db_connection()
            try:
                with conn:
                    conn.execute(
                        """
                        INSERT INTO gemini_usage_daily (
                            date_key, sessions_count, requests_count, tool_calls_count,
                            quota_errors_count, last_quota_error, last_quota_error_at
                        )
                        VALUES (?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(date_key) DO UPDATE SET
                            sessions_count = sessions_count + excluded.sessions_count,
                            requests_count = requests_count + excluded.requests_count,
                            tool_calls_count = tool_calls_count + excluded.tool_calls_count,
                            quota_errors_count = quota_errors_count + excluded.quota_errors_count,
                            last_quota_error = CASE WHEN excluded.last_quota_error != '' THEN excluded.last_quota_error ELSE last_quota_error END,
                            last_quota_error_at = CASE WHEN excluded.last_quota_error != '' THEN excluded.last_quota_error_at ELSE last_quota_error_at END
                        """,
                        (
                            today_key,
                            max(0, int(sessions)),
                            max(0, int(requests)),
                            max(0, int(tool_calls)),
                            max(0, int(quota_errors)),
                            clean_q,
                            now if clean_q else 0.0,
                        ),
                    )
            finally:
                conn.close()
    except Exception:
        pass


def get_gemini_usage_summary() -> Dict[str, Any]:
    today_key = datetime.now(tz=timezone.utc).strftime("%Y-%m-%d")
    out: Dict[str, Any] = {
        "today_sessions": 0,
        "today_requests": 0,
        "today_tool_calls": 0,
        "today_quota_errors": 0,
        "total_sessions": 0,
        "total_requests": 0,
        "total_tool_calls": 0,
        "total_quota_errors": 0,
        "last_quota_error": "",
        "last_quota_error_at": "",
    }
    try:
        _ensure_usage_table()
        with _db_lock:
            conn = get_db_connection()
            try:
                today_row = conn.execute(
                    "SELECT * FROM gemini_usage_daily WHERE date_key = ?",
                    (today_key,),
                ).fetchone()
                if today_row:
                    out["today_sessions"] = int(today_row["sessions_count"])
                    out["today_requests"] = int(today_row["requests_count"])
                    out["today_tool_calls"] = int(today_row["tool_calls_count"])
                    out["today_quota_errors"] = int(today_row["quota_errors_count"])

                tot_row = conn.execute(
                    """
                    SELECT
                        COALESCE(SUM(sessions_count), 0) AS s,
                        COALESCE(SUM(requests_count), 0) AS r,
                        COALESCE(SUM(tool_calls_count), 0) AS t,
                        COALESCE(SUM(quota_errors_count), 0) AS q
                    FROM gemini_usage_daily
                    """
                ).fetchone()
                if tot_row:
                    out["total_sessions"] = int(tot_row["s"])
                    out["total_requests"] = int(tot_row["r"])
                    out["total_tool_calls"] = int(tot_row["t"])
                    out["total_quota_errors"] = int(tot_row["q"])

                q_row = conn.execute(
                    """
                    SELECT last_quota_error, last_quota_error_at
                    FROM gemini_usage_daily
                    WHERE last_quota_error != ''
                    ORDER BY last_quota_error_at DESC
                    LIMIT 1
                    """
                ).fetchone()
                if q_row:
                    out["last_quota_error"] = str(q_row["last_quota_error"] or "")
                    out["last_quota_error_at"] = _iso_or_empty(float(q_row["last_quota_error_at"] or 0.0))
            finally:
                conn.close()
    except Exception:
        pass
    with _GEMINI_METRICS_LOCK:
        if _GEMINI_METRICS.get("last_quota_error") and not out["last_quota_error"]:
            out["last_quota_error"] = str(_GEMINI_METRICS["last_quota_error"])
            out["last_quota_error_at"] = _iso_or_empty(float(_GEMINI_METRICS.get("last_quota_error_at") or 0.0))
        out["total_sessions"] = max(out["total_sessions"], int(_GEMINI_METRICS.get("total_sessions") or 0))
        out["total_requests"] = max(out["total_requests"], int(_GEMINI_METRICS.get("total_requests") or 0))
        out["total_tool_calls"] = max(out["total_tool_calls"], int(_GEMINI_METRICS.get("total_tool_calls") or 0))
    return out


def _iso_or_empty(ts: float) -> str:
    if not ts:
        return ""
    try:
        return datetime.fromtimestamp(float(ts), tz=timezone.utc).isoformat()
    except Exception:
        return ""


def _record_gemini_error(msg: str) -> None:
    clean = sanitize_for_log(msg or "", 240)
    low = clean.lower()
    is_quota = ("429" in low) or ("quota" in low) or ("resource_exhausted" in low) or ("سهمیه" in clean)
    with _GEMINI_METRICS_LOCK:
        _GEMINI_METRICS["last_error"] = clean
        _GEMINI_METRICS["last_error_at"] = time.time()
        if is_quota:
            _GEMINI_METRICS["last_quota_error"] = clean
            _GEMINI_METRICS["last_quota_error_at"] = time.time()
    if is_quota:
        _record_usage_delta(quota_errors=1, quota_error_msg=clean)


def classify_gemini_error_stage(
    exc: Exception,
    *,
    stage_hint: str = "server_to_google",
    route_mode: str = "direct",
    proxy_url: str = "",
) -> Tuple[str, str, str]:
    """Classifies Gemini Live errors into (error_code, error_stage, friendly_persian_message).

    error_stage is one of: 'server_to_google', 'gemini_model_response'.
    """
    raw = sanitize_for_log(exc, 240)
    low = raw.lower()
    route_label = (
        "TUN سیستم"
        if route_mode == "tun_direct"
        else (f"پروکسی {proxy_url}" if proxy_url else "مستقیم بدون VPN/پروکسی")
    )

    if "api_key_invalid" in low or "api key not valid" in low or "401" in low or "403" in low or "permission_denied" in low:
        return (
            "GEMINI_AUTH_ERROR",
            "server_to_google",
            f"مرحله «احراز هویت سرور با گوگل جمینای» با خطا مواجه شد ({raw}).",
        )
    if "429" in low or "quota" in low or "resource_exhausted" in low:
        return (
            "GEMINI_QUOTA_EXCEEDED",
            "gemini_model_response",
            f"مرحله «پاسخ مدل جمینای» متوقف شد: سهمیه (Quota) یا محدودیت نرخ درخواست به پایان رسیده است ({raw}).",
        )
    if "not found" in low or "404" in low or "unsupported" in low:
        return (
            "GEMINI_MODEL_UNSUPPORTED",
            "gemini_model_response",
            f"مرحله «پاسخ مدل جمینای» ناموفق بود: نام مدل انتخاب‌شده پشتیبانی نمی‌شود یا در دسترس نیست ({raw}).",
        )
    if "proxy" in low or "10808" in low or "10810" in low:
        return (
            "GEMINI_PROXY_FAILED",
            "server_to_google",
            f"مرحله «اتصال سرور به گوگل از طریق پروکسی» ناموفق بود ({raw}). تنظیم پروکسی یا TUN سیستم را بررسی کنید.",
        )

    if stage_hint == "gemini_model_response":
        if isinstance(exc, (TimeoutError, asyncio.TimeoutError)) or "timeout" in low or "timed out" in low:
            return (
                "GEMINI_MODEL_TIMEOUT",
                "gemini_model_response",
                "اتصال به سرور گوگل برقرار شد، اما مرحله «پاسخ مدل جمینای» با تایم‌اوت مواجه شد.",
            )
        return (
            "GEMINI_MODEL_ERROR",
            "gemini_model_response",
            f"اتصال به گوگل برقرار شد، اما مرحله «پاسخ مدل جمینای» با خطا مواجه شد ({raw}).",
        )

    if (
        "voice_unavailable" in low
        or "getaddrinfo" in low
        or "name or service not known" in low
        or "nodename nor servname" in low
        or "network is unreachable" in low
        or "no route to host" in low
        or "winerror 10061" in low
        or "winerror 10051" in low
        or "connection refused" in low
        or "connection reset" in low
    ):
        return (
            "VOICE_UNAVAILABLE",
            "server_to_google",
            f"صدا در دسترس نیست: ارتباط سرور با گوگل جمینای برقرار نیست (مسیر: {route_label}؛ {raw}). دکمه‌ها و کنترل محلی همچنان فعال هستند.",
        )

    if isinstance(exc, (TimeoutError, asyncio.TimeoutError)) or "timeout" in low or "timed out" in low:
        return (
            "GEMINI_SERVER_TO_GOOGLE_TIMEOUT",
            "server_to_google",
            f"مرحله «اتصال سرور به گوگل جمینای» با تایم‌اوت مواجه شد (مسیر: {route_label}). گوشی به سرور وصل است، اما سرور نتوانست به گوگل متصل شود.",
        )

    if "connect" in low or "ssl" in low or "handshake" in low:
        return (
            "VOICE_UNAVAILABLE",
            "server_to_google",
            f"صدا در دسترس نیست: مرحله «اتصال سرور به گوگل» شکست خورد (مسیر: {route_label}؛ {raw}). دکمه‌ها و کنترل محلی همچنان فعال هستند.",
        )

    return (
        "GEMINI_LIVE_ERROR",
        stage_hint,
        f"خطا در مرحله «{stage_hint}» ارتباط با Gemini Live ({raw}).",
    )


def classify_gemini_error(exc: Exception) -> str:
    """Translates raw Gemini SDK / WebSocket exceptions into clear Persian messages."""
    _, _, message = classify_gemini_error_stage(exc)
    return message


async def _preflight_google_connectivity(
    proxy_url: Optional[str],
    route_mode: str,
    timeout: float = 2.5,
) -> Dict[str, Any]:
    """Fast DNS/TCP preflight for Path 2 (Server -> Google/Proxy) before 15s WS handshake."""
    from urllib.parse import urlparse

    started = time.monotonic()
    if proxy_url:
        parsed = urlparse(proxy_url)
        target_host = parsed.hostname or "127.0.0.1"
        target_port = int(parsed.port or 10808)
    else:
        target_host = "generativelanguage.googleapis.com"
        target_port = 443

    resolved_ip = ""
    try:
        loop = asyncio.get_running_loop()
        infos = await asyncio.wait_for(
            loop.getaddrinfo(target_host, target_port, type=socket.SOCK_STREAM),
            timeout=min(1.5, timeout),
        )
        if infos:
            resolved_ip = str(infos[0][4][0])
        reader, writer = await asyncio.wait_for(
            asyncio.open_connection(target_host, target_port),
            timeout=timeout,
        )
        writer.close()
        with contextlib.suppress(Exception):
            await writer.wait_closed()
        ms = max(1, int(round((time.monotonic() - started) * 1000)))
        return {
            "ok": True,
            "route_mode": route_mode,
            "proxy_url": proxy_url or "",
            "target": f"{target_host}:{target_port}",
            "resolved_ip": resolved_ip,
            "latency_ms": ms,
            "error": "",
        }
    except Exception as exc:
        ms = max(1, int(round((time.monotonic() - started) * 1000)))
        return {
            "ok": False,
            "route_mode": route_mode,
            "proxy_url": proxy_url or "",
            "target": f"{target_host}:{target_port}",
            "resolved_ip": resolved_ip,
            "latency_ms": ms,
            "error": sanitize_for_log(exc, 200) or type(exc).__name__,
        }


def get_gemini_runtime_status() -> Dict[str, Any]:
    """Returns live Gemini session metrics, latency, and last test/error info."""
    cfg = load_gemini_live_config()
    proxy_url, route_mode = resolve_gemini_route()
    tun_active, tun_name = detect_active_tun_vpn()
    with _GEMINI_METRICS_LOCK:
        snap = dict(_GEMINI_METRICS)
    if not cfg.api_key:
        status = "unconfigured"
    elif snap["active_sessions"] > 0:
        status = "active"
    elif snap["last_test_ok"] is True or snap["last_connected_at"] > snap["last_error_at"]:
        status = "ready"
    elif snap["last_error"]:
        status = "error"
    else:
        status = "standby"
    usage = get_gemini_usage_summary()
    return {
        "status": status,
        "configured": bool(cfg.api_key),
        "model": cfg.model,
        "voice_name": cfg.voice_name,
        "proxy_active": bool(proxy_url),
        "proxy_url": proxy_url or "",
        "route_mode": route_mode,
        "tun_vpn_active": tun_active,
        "tun_vpn_name": tun_name,
        "active_sessions": int(snap["active_sessions"]),
        "total_sessions": int(usage["total_sessions"]),
        "total_requests": int(usage["total_requests"]),
        "total_tool_calls": int(usage["total_tool_calls"]),
        "usage": usage,
        "total_upstream_reconnects": int(snap.get("total_upstream_reconnects", 0)),
        "total_client_resumes": int(snap.get("total_client_resumes", 0)),
        "total_playback_underruns": int(snap.get("total_playback_underruns", 0)),
        "last_in_chunk_gap_ms": float(snap.get("last_in_chunk_gap_ms", 0.0)),
        "last_out_chunk_gap_ms": float(snap.get("last_out_chunk_gap_ms", 0.0)),
        "last_connect_latency_ms": int(snap["last_connect_latency_ms"]),
        "last_connected_at": _iso_or_empty(float(snap["last_connected_at"])),
        "last_error": str(snap["last_error"] or ""),
        "last_error_at": _iso_or_empty(float(snap["last_error_at"])),
        "last_test_ok": snap["last_test_ok"],
        "last_test_latency_ms": int(snap["last_test_latency_ms"]),
        "last_test_reply": str(snap["last_test_reply"] or ""),
        "last_test_detail": str(snap["last_test_detail"] or ""),
        "last_test_at": _iso_or_empty(float(snap["last_test_at"])),
    }


async def test_gemini_live_connection(timeout: float = 18.0) -> Dict[str, Any]:
    """Runs a live lightweight text turn against Gemini Live API and returns latency & Persian status."""
    cfg = load_gemini_live_config()
    proxy_url_opt, route_mode = resolve_gemini_route()
    proxy_url = proxy_url_opt or ""
    started = time.monotonic()
    if not cfg.api_key:
        msg = "کلید GEMINI_API_KEY تنظیم نشده است."
        with _GEMINI_METRICS_LOCK:
            _GEMINI_METRICS.update(
                {
                    "last_test_ok": False,
                    "last_test_latency_ms": 0,
                    "last_test_reply": "",
                    "last_test_detail": msg,
                    "last_test_at": time.time(),
                }
            )
        return {
            "ok": False,
            "latency_ms": 0,
            "model": cfg.model,
            "proxy_used": proxy_url or "direct",
            "reply": "",
            "detail": msg,
            "error_code": "GEMINI_API_KEY_MISSING",
        }

    probe_user = AuthUser(
        id="admin-probe",
        full_name="تست پنل",
        username="admin",
        email="admin@building.local",
        phone="",
        role="admin",
        floor="all",
        default_floor=1,
        allowed_floors=[1],
        expires_at=int(time.time()) + 300,
        auth_method="probe",
    )

    reply_parts: List[str] = []
    audio_bytes_total = 0
    connected_to_google = False
    try:
        preflight = await _preflight_google_connectivity(proxy_url_opt, route_mode, timeout=2.5)
        if not preflight["ok"]:
            raise ConnectionError(f"voice_unavailable: {preflight['error']}")
        client = create_gemini_client(cfg)
        live_cfg = build_live_connect_config(cfg, probe_user, floor_entities=[])
        async with asyncio.timeout(timeout):
            async with client.aio.live.connect(model=cfg.model, config=live_cfg) as session:
                connected_to_google = True
                _record_usage_delta(sessions=1, requests=1)
                await session.send_client_content(
                    turns=types.Content(
                        role="user",
                        parts=[types.Part(text="این یک تست اتصال از پنل مدیریت است. لطفاً خیلی کوتاه بگو آماده هستم.")],
                    ),
                    turn_complete=True,
                )
                async for response in session.receive():
                    sc = response.server_content
                    if sc is None:
                        continue
                    if sc.output_transcription and sc.output_transcription.text:
                        reply_parts.append(sc.output_transcription.text)
                    if sc.model_turn and sc.model_turn.parts:
                        for part in sc.model_turn.parts:
                            if part.text:
                                reply_parts.append(part.text)
                            elif part.inline_data and part.inline_data.data:
                                audio_bytes_total += len(part.inline_data.data)
                    if sc.turn_complete:
                        break

        latency_ms = max(1, int(round((time.monotonic() - started) * 1000)))
        reply_text = "".join(reply_parts).strip() or (
            f"پاسخ صوتی دریافت شد ({audio_bytes_total} بایت PCM)" if audio_bytes_total > 0 else "اتصال برقرار شد"
        )
        detail = f"اتصال زنده به {cfg.model} موفق بود ({latency_ms} میلی‌ثانیه)."
        with _GEMINI_METRICS_LOCK:
            _GEMINI_METRICS.update(
                {
                    "last_test_ok": True,
                    "last_test_latency_ms": latency_ms,
                    "last_test_reply": sanitize_for_log(reply_text, 200),
                    "last_test_detail": detail,
                    "last_test_at": time.time(),
                    "last_connect_latency_ms": latency_ms,
                    "last_connected_at": time.time(),
                }
            )
        logger.info(f"Gemini Live admin probe succeeded in {latency_ms}ms (model={cfg.model}, proxy={proxy_url or 'direct'})")
        return {
            "ok": True,
            "latency_ms": latency_ms,
            "model": cfg.model,
            "proxy_used": proxy_url or "direct",
            "reply": reply_text,
            "audio_bytes": audio_bytes_total,
            "detail": detail,
            "error_code": "",
        }
    except Exception as exc:
        latency_ms = max(1, int(round((time.monotonic() - started) * 1000)))
        stage_hint = "gemini_model_response" if connected_to_google else "server_to_google"
        err_code, err_stage, friendly = classify_gemini_error_stage(
            exc,
            stage_hint=stage_hint,
            route_mode=route_mode,
            proxy_url=proxy_url,
        )
        _record_gemini_error(friendly)
        with _GEMINI_METRICS_LOCK:
            _GEMINI_METRICS.update(
                {
                    "last_test_ok": False,
                    "last_test_latency_ms": latency_ms,
                    "last_test_reply": "",
                    "last_test_detail": friendly,
                    "last_test_at": time.time(),
                }
            )
        logger.warning(f"Gemini Live admin probe failed in {latency_ms}ms (stage={err_stage}, route={route_mode}): {friendly}")
        return {
            "ok": False,
            "latency_ms": latency_ms,
            "model": cfg.model,
            "proxy_used": proxy_url or route_mode,
            "route_mode": route_mode,
            "error_stage": err_stage,
            "reply": "",
            "detail": friendly,
            "error_code": err_code,
        }


@dataclass(frozen=True)
class GeminiLiveConfig:
    api_key: str
    model: str
    voice_name: str
    api_version: str
    media_resolution: str
    context_trigger_tokens: int
    context_target_tokens: int
    temperature: float = 0.3
    enable_google_search: bool = True
    vad_prefix_padding_ms: int = 200
    vad_silence_duration_ms: int = 750


def _parse_positive_int(raw: Optional[str], default: int) -> int:
    if raw is None or not raw.strip():
        return default
    try:
        val = int(raw.strip())
        return val if val > 0 else default
    except ValueError:
        return default


def _parse_temperature(raw: Optional[str], default: float = 0.3) -> float:
    if raw is None or not raw.strip():
        return default
    try:
        val = float(raw.strip())
        return max(0.0, min(1.0, val))
    except ValueError:
        return default


def _parse_bool_env(raw: Optional[str], default: bool = True) -> bool:
    if raw is None or not raw.strip():
        return default
    return raw.strip().lower() not in {"false", "0", "no", "off"}


def load_gemini_live_config() -> GeminiLiveConfig:
    return GeminiLiveConfig(
        api_key=os.getenv("GEMINI_API_KEY", "").strip(),
        model=os.getenv("GEMINI_LIVE_MODEL", "gemini-4-live").strip() or "gemini-4-live",
        voice_name=os.getenv("GEMINI_VOICE_NAME", "Zephyr").strip() or "Zephyr",
        api_version=os.getenv("GEMINI_API_VERSION", "v1alpha").strip() or "v1alpha",
        media_resolution=(
            os.getenv("GEMINI_MEDIA_RESOLUTION", "MEDIA_RESOLUTION_LOW").strip()
            or "MEDIA_RESOLUTION_LOW"
        ),
        context_trigger_tokens=_parse_positive_int(os.getenv("GEMINI_CONTEXT_TRIGGER_TOKENS"), 104857),
        context_target_tokens=_parse_positive_int(os.getenv("GEMINI_CONTEXT_TARGET_TOKENS"), 52428),
        temperature=_parse_temperature(os.getenv("GEMINI_TEMPERATURE"), 0.3),
        enable_google_search=_parse_bool_env(os.getenv("GEMINI_ENABLE_GOOGLE_SEARCH"), True),
        vad_prefix_padding_ms=_parse_positive_int(os.getenv("GEMINI_VAD_PREFIX_PADDING_MS"), 200),
        vad_silence_duration_ms=_parse_positive_int(os.getenv("GEMINI_VAD_SILENCE_DURATION_MS"), 750),
    )


def resolve_outbound_proxy() -> Optional[str]:
    """Resolves v2rayN local proxy (http://127.0.0.1:10808) ONLY if its port is actively listening."""
    return resolve_gemini_proxy()


def create_gemini_client(cfg: Optional[GeminiLiveConfig] = None) -> genai.Client:
    active_cfg = cfg or load_gemini_live_config()
    if not active_cfg.api_key:
        raise RuntimeError("GEMINI_API_KEY is not configured.")

    ensure_no_proxy_env()
    clear_stale_loopback_proxy_env()
    proxy_url = resolve_outbound_proxy()

    http_options: Dict[str, Any] = {
        "api_version": active_cfg.api_version,
        "client_args": {"proxy": proxy_url} if proxy_url else {"trust_env": False},
        "async_client_args": {"proxy": proxy_url} if proxy_url else {"trust_env": False},
    }
    client = genai.Client(
        api_key=active_cfg.api_key,
        http_options=http_options,
    )
    # Scope WebSocket proxy strictly to this Gemini Live client; None forces direct connection
    ws_ctx = getattr(getattr(client, "_api_client", None), "_websocket_ssl_ctx", None)
    if isinstance(ws_ctx, dict):
        ws_ctx["proxy"] = proxy_url
        ws_ctx.setdefault("open_timeout", 15.0)
    return client


def build_ava_system_instruction(
    auth_user: AuthUser,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
) -> str:
    active_floor = int(auth_user.default_floor)
    device_lines: List[str] = []
    for item in (floor_entities or []):
        domain = str(item.get("domain") or "").lower()
        if domain not in {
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
            "sensor",
            "binary_sensor",
        }:
            continue
        eid = item.get("entity_id", "")
        fname = item.get("friendly_name") or eid
        state = item.get("state_display") or item.get("state") or "unknown"
        if eid:
            device_lines.append(f"- {fname} ({eid}): {state}")
        if len(device_lines) >= 60:
            break

    devices_block = (
        "\n".join(device_lines)
        if device_lines
        else "(لیست دستگاه‌های طبقه در صورت نیاز از ابزار همین طبقه قابل دریافت است.)"
    )

    return (
        "تو آوا، دستیار صوتی خانه هوشمند هستی. پاسخ‌هایت به زبان فارسی، محترمانه، اما بسیار کوتاه و خلاصه باشد. "
        "برای دستورات کنترل خانه، فقط نتیجه را در حداکثر یک جمله کوتاه (۳ تا ۶ کلمه، مثل \"چراغ پذیرایی روشن شد\") بگو. "
        "هیچ‌وقت مقدمه، تعارف یا سوال اضافه مثل \"کار دیگه‌ای دارید؟\" نپرس. "
        "برای سوالات عمومی هم پاسخ را در حداکثر ۲ جمله خلاصه کن، مگر کاربر توضیح بیشتر بخواهد.\n"
        f"طبقه فعال فعلی: {active_floor} (فقط ابزارها و تجهیزات طبقه {active_floor} را استفاده کن و هرگز `entity_id` خیالی نساز).\n"
        f"تجهیزات طبقه {active_floor}:\n"
        f"{devices_block}"
    )


def build_live_connect_config(
    cfg: GeminiLiveConfig,
    auth_user: AuthUser,
    *,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
    extra_tools: Optional[List[types.Tool]] = None,
    resumption_handle: Optional[str] = None,
) -> types.LiveConnectConfig:
    tools = build_ha_live_tools(target_floor=auth_user.default_floor)
    if cfg.enable_google_search:
        tools.append(types.Tool(google_search=types.GoogleSearch()))
    if extra_tools:
        tools.extend(extra_tools)

    return types.LiveConnectConfig(
        response_modalities=[types.Modality.AUDIO],
        temperature=cfg.temperature,
        speech_config=types.SpeechConfig(
            voice_config=types.VoiceConfig(
                prebuilt_voice_config=types.PrebuiltVoiceConfig(
                    voice_name=cfg.voice_name,
                )
            )
        ),
        media_resolution=cfg.media_resolution,  # type: ignore[arg-type]
        realtime_input_config=types.RealtimeInputConfig(
            automatic_activity_detection=types.AutomaticActivityDetection(
                disabled=False,
                start_of_speech_sensitivity=types.StartSensitivity.START_SENSITIVITY_LOW,
                end_of_speech_sensitivity=types.EndSensitivity.END_SENSITIVITY_LOW,
                prefix_padding_ms=cfg.vad_prefix_padding_ms,
                silence_duration_ms=cfg.vad_silence_duration_ms,
            )
        ),
        context_window_compression=types.ContextWindowCompressionConfig(
            trigger_tokens=cfg.context_trigger_tokens,
            sliding_window=types.SlidingWindow(
                target_tokens=cfg.context_target_tokens,
            ),
        ),
        input_audio_transcription=types.AudioTranscriptionConfig(),
        output_audio_transcription=types.AudioTranscriptionConfig(),
        system_instruction=types.Content(
            parts=[types.Part(text=build_ava_system_instruction(auth_user, floor_entities))]
        ),
        tools=tools,
        session_resumption=types.SessionResumptionConfig(
            handle=resumption_handle,
        ),
    )


def create_ephemeral_live_token(
    auth_user: AuthUser,
    *,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
    ttl_minutes: int = 30,
) -> Dict[str, Any]:
    """Issues a short-lived Ephemeral Token so direct-internet clients can connect 1-hop when no proxy is required."""
    from datetime import timedelta

    cfg = load_gemini_live_config()
    client = create_gemini_client(cfg)
    now = datetime.now(tz=timezone.utc)
    live_cfg = build_live_connect_config(cfg, auth_user, floor_entities=floor_entities)
    token = client.auth_tokens.create(
        config={
            "uses": 1,
            "expire_time": now + timedelta(minutes=max(5, min(60, ttl_minutes))),
            "new_session_expire_time": now + timedelta(minutes=2),
            "live_connect_constraints": {
                "model": cfg.model,
                "config": live_cfg.model_dump(exclude_none=True, mode="json"),
            },
        }
    )
    return {
        "token": getattr(token, "name", "") or "",
        "model": cfg.model,
        "api_version": cfg.api_version,
        "voice": cfg.voice_name,
        "input_sample_rate": 16000,
        "output_sample_rate": OUTPUT_PCM_SAMPLE_RATE,
        "expires_in_seconds": max(5, min(60, ttl_minutes)) * 60,
    }


def _drain_queue(q: asyncio.Queue[Any]) -> int:
    dropped = 0
    while True:
        try:
            q.get_nowait()
            q.task_done()
            dropped += 1
        except asyncio.QueueEmpty:
            break
    return dropped


def _save_resumption_handle(session_id: str, username: str, handle: str) -> None:
    if not session_id or not handle:
        return
    now = time.time()
    with _RESUMPTION_CACHE_LOCK:
        # Prune expired entries
        expired = [k for k, (ts, _, _) in _SESSION_RESUMPTION_CACHE.items() if now - ts > _RESUMPTION_CACHE_TTL_SECONDS]
        for k in expired:
            _SESSION_RESUMPTION_CACHE.pop(k, None)
        _SESSION_RESUMPTION_CACHE[session_id] = (now, username, handle)


def _lookup_resumption_handle(session_id: str, username: str) -> Optional[str]:
    if not session_id:
        return None
    now = time.time()
    with _RESUMPTION_CACHE_LOCK:
        entry = _SESSION_RESUMPTION_CACHE.get(session_id)
        if not entry:
            return None
        ts, owner, handle = entry
        if now - ts > _RESUMPTION_CACHE_TTL_SECONDS:
            _SESSION_RESUMPTION_CACHE.pop(session_id, None)
            return None
        if owner != username:
            return None
        return handle


class GeminiLiveWebSocketBridge:
    """Bridges bidirectional client WebSocket (PCM 16kHz in / 24kHz out + JSON) with Gemini Live."""

    def __init__(
        self,
        websocket: WebSocket,
        auth_user: AuthUser,
        *,
        cfg: Optional[GeminiLiveConfig] = None,
        custom_tool_handlers: Optional[Dict[str, ToolHandler]] = None,
        resume_session_id: Optional[str] = None,
    ) -> None:
        self.websocket = websocket
        self.auth_user = auth_user
        self.cfg = cfg or load_gemini_live_config()
        self.custom_tool_handlers = custom_tool_handlers
        clean_resume = (resume_session_id or "").strip()
        restored_handle = _lookup_resumption_handle(clean_resume, auth_user.username) if clean_resume else None
        self.session_id = clean_resume if restored_handle else secrets.token_hex(12)
        self._resumed_from_client = bool(restored_handle)

        self._audio_out_queue: asyncio.Queue[bytes] = asyncio.Queue()
        self._event_out_queue: asyncio.Queue[Dict[str, Any]] = asyncio.Queue()
        self._transcript_queue: asyncio.Queue[Optional[Tuple[str, str, Optional[Dict[str, Any]]]]] = asyncio.Queue()
        self._writer_event = asyncio.Event()
        self._cancelled_tool_ids: Set[str] = set()
        self._active_tool_tasks: Set[asyncio.Task[Any]] = set()
        self._resumption_handle: Optional[str] = restored_handle

        self._input_transcript_parts: List[str] = []
        self._output_transcript_parts: List[str] = []
        self._closed = False

        # Audio pipeline & stability diagnostics
        self._in_chunks = 0
        self._in_bytes = 0
        self._in_last_at: Optional[float] = None
        self._in_delta_sum_ms = 0.0
        self._in_delta_max_ms = 0.0
        self._in_gap_over_100ms = 0

        self._out_chunks = 0
        self._out_bytes = 0
        self._out_last_at: Optional[float] = None
        self._out_delta_sum_ms = 0.0
        self._out_delta_max_ms = 0.0
        self._out_gap_over_180ms = 0

        self._upstream_reconnects = 0
        self._client_playback_underruns = 0
        self._last_activity_at = time.monotonic()
        self._assistant_speaking = False
        self._idle_timeout_seconds = max(5.0, float(os.getenv("GEMINI_IDLE_TIMEOUT_SECONDS", "9.5")))
        if self._resumed_from_client:
            with _GEMINI_METRICS_LOCK:
                _GEMINI_METRICS["total_client_resumes"] = int(_GEMINI_METRICS.get("total_client_resumes", 0)) + 1

    def _record_in_chunk(self, byte_len: int) -> None:
        now = time.monotonic()
        self._in_chunks += 1
        self._in_bytes += byte_len
        if self._in_last_at is not None:
            delta_ms = (now - self._in_last_at) * 1000.0
            self._in_delta_sum_ms += delta_ms
            if delta_ms > self._in_delta_max_ms:
                self._in_delta_max_ms = delta_ms
            if delta_ms > 100.0:
                self._in_gap_over_100ms += 1
            with _GEMINI_METRICS_LOCK:
                _GEMINI_METRICS["last_in_chunk_gap_ms"] = round(delta_ms, 1)
        self._in_last_at = now

    def _record_out_chunk(self, byte_len: int) -> None:
        now = time.monotonic()
        self._out_chunks += 1
        self._out_bytes += byte_len
        if self._out_last_at is not None:
            delta_ms = (now - self._out_last_at) * 1000.0
            self._out_delta_sum_ms += delta_ms
            if delta_ms > self._out_delta_max_ms:
                self._out_delta_max_ms = delta_ms
            if delta_ms > 180.0:
                self._out_gap_over_180ms += 1
            with _GEMINI_METRICS_LOCK:
                _GEMINI_METRICS["last_out_chunk_gap_ms"] = round(delta_ms, 1)
        self._out_last_at = now

    def _build_diagnostics_snapshot(self) -> Dict[str, Any]:
        in_avg = round(self._in_delta_sum_ms / max(1, self._in_chunks - 1), 1) if self._in_chunks > 1 else 0.0
        out_avg = round(self._out_delta_sum_ms / max(1, self._out_chunks - 1), 1) if self._out_chunks > 1 else 0.0
        return {
            "in_chunks": self._in_chunks,
            "in_bytes": self._in_bytes,
            "in_avg_delta_ms": in_avg,
            "in_max_delta_ms": round(self._in_delta_max_ms, 1),
            "in_gaps_gt_100ms": self._in_gap_over_100ms,
            "out_chunks": self._out_chunks,
            "out_bytes": self._out_bytes,
            "out_avg_delta_ms": out_avg,
            "out_max_delta_ms": round(self._out_delta_max_ms, 1),
            "out_gaps_gt_180ms": self._out_gap_over_180ms,
            "upstream_reconnects": self._upstream_reconnects,
            "client_playback_underruns": self._client_playback_underruns,
            "resumed_session": self._resumed_from_client,
        }

    async def _send_event(self, payload: Dict[str, Any]) -> None:
        if not self._closed:
            await self._event_out_queue.put(payload)
            self._writer_event.set()

    async def _flush_events(self, timeout: float = 0.5) -> None:
        if self._closed or self._event_out_queue.empty():
            return
        self._writer_event.set()
        with contextlib.suppress(asyncio.TimeoutError, Exception):
            await asyncio.wait_for(self._event_out_queue.join(), timeout=timeout)

    async def _queue_audio(self, pcm_bytes: bytes) -> None:
        if pcm_bytes and not self._closed:
            self._record_out_chunk(len(pcm_bytes))
            await self._audio_out_queue.put(pcm_bytes)
            self._writer_event.set()

    def _clear_audio_queue(self) -> int:
        self._out_last_at = None
        return _drain_queue(self._audio_out_queue)

    def _enqueue_transcript(
        self,
        role: str,
        text: str,
        metadata: Optional[Dict[str, Any]] = None,
    ) -> None:
        """Queues SQLite transcript persistence asynchronously so audio loops never block."""
        clean = (text or "").strip()
        if not clean:
            return
        self._transcript_queue.put_nowait((role, clean, metadata))

    async def _transcript_worker(self) -> None:
        while True:
            item = await self._transcript_queue.get()
            if item is None:
                self._transcript_queue.task_done()
                break
            role, clean, metadata = item
            try:
                await asyncio.to_thread(
                    save_voice_transcript,
                    session_id=self.session_id,
                    username=self.auth_user.username,
                    floor_number=self.auth_user.default_floor,
                    role=role,
                    text=clean,
                    metadata=metadata,
                )
            except Exception as exc:
                logger.warning(f"Failed to persist transcript in SQLite: {exc}")
            finally:
                self._transcript_queue.task_done()

    def _flush_turn_transcripts(self) -> None:
        if self._input_transcript_parts:
            full_in = " ".join(self._input_transcript_parts).strip()
            self._input_transcript_parts.clear()
            self._enqueue_transcript("user", full_in, {"source": "audio_transcription"})

        if self._output_transcript_parts:
            full_out = " ".join(self._output_transcript_parts).strip()
            self._output_transcript_parts.clear()
            self._enqueue_transcript("assistant", full_out, {"source": "audio_transcription"})

    async def _ws_writer_loop(self) -> None:
        """Event-driven writer prioritizing control/interrupt JSON frames before coalesced PCM audio."""
        while not self._closed:
            try:
                sent_any = False
                while not self._event_out_queue.empty():
                    ev = self._event_out_queue.get_nowait()
                    await self.websocket.send_json(ev)
                    self._event_out_queue.task_done()
                    sent_any = True

                if not self._audio_out_queue.empty():
                    # Coalesce immediately available small PCM frames (up to ~80ms @ 24kHz) without sleeping
                    first = self._audio_out_queue.get_nowait()
                    self._audio_out_queue.task_done()
                    if not self._audio_out_queue.empty() and len(first) < 3840:
                        buf = bytearray(first)
                        while not self._audio_out_queue.empty() and len(buf) < 3840:
                            nxt = self._audio_out_queue.get_nowait()
                            self._audio_out_queue.task_done()
                            buf.extend(nxt)
                        await self.websocket.send_bytes(bytes(buf))
                    else:
                        await self.websocket.send_bytes(first)
                    sent_any = True
                    continue

                if sent_any:
                    continue

                self._writer_event.clear()
                if not self._event_out_queue.empty() or not self._audio_out_queue.empty():
                    continue
                try:
                    await asyncio.wait_for(self._writer_event.wait(), timeout=20.0)
                except asyncio.TimeoutError:
                    # Server-side WebSocket keepalive ping during long idle intervals
                    await self.websocket.send_json({"type": "ping", "ts": time.time()})
            except (WebSocketDisconnect, RuntimeError):
                self._closed = True
                break
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.warning(f"WebSocket writer error ({self.session_id}): {exc}")
                self._closed = True
                break

    async def _execute_and_respond_tool(
        self,
        session: Any,
        call: types.FunctionCall,
    ) -> None:
        call_id = str(call.id or "")
        call_name = str(call.name or "")
        call_args = dict(call.args or {}) if isinstance(call.args, dict) else {}

        await self._send_event(
            {
                "type": "tool_call",
                "id": call_id,
                "name": call_name,
                "args": call_args,
            }
        )

        result = await execute_ha_tool_call(
            call_name,
            call_args,
            self.auth_user,
            custom_handlers=self.custom_tool_handlers,
        )
        with _GEMINI_METRICS_LOCK:
            _GEMINI_METRICS["total_tool_calls"] += 1
        _record_usage_delta(tool_calls=1)

        if call_id and call_id in self._cancelled_tool_ids:
            self._cancelled_tool_ids.discard(call_id)
            logger.info(f"Skipping tool response for cancelled call_id={call_id} ({call_name})")
            return

        self._enqueue_transcript(
            "tool",
            f"{call_name} -> {'OK' if result.get('ok') else result.get('error_code', 'ERROR')}",
            {"call_id": call_id, "name": call_name, "args": call_args, "result": result},
        )
        await self._send_event(
            {
                "type": "tool_result",
                "id": call_id,
                "name": call_name,
                "result": result,
            }
        )

        try:
            await session.send_tool_response(
                function_responses=[
                    types.FunctionResponse(
                        id=call.id,
                        name=call_name,
                        response=result,
                    )
                ]
            )
        except Exception as exc:
            logger.warning(f"Failed sending tool_response for '{call_name}': {exc}")

    async def _client_to_gemini_loop(self, session: Any) -> None:
        while not self._closed:
            message = await self.websocket.receive()
            msg_type = message.get("type")
            if msg_type == "websocket.disconnect":
                self._closed = True
                break

            raw_bytes = message.get("bytes")
            if raw_bytes is not None:
                if raw_bytes:
                    self._last_activity_at = time.monotonic()
                    self._record_in_chunk(len(raw_bytes))
                    await session.send_realtime_input(
                        audio=types.Blob(data=raw_bytes, mime_type=INPUT_PCM_MIME_TYPE)
                    )
                continue

            raw_text = message.get("text")
            if raw_text is None:
                continue

            try:
                payload = json.loads(raw_text)
                if not isinstance(payload, dict):
                    payload = {"type": "text", "text": str(payload)}
            except json.JSONDecodeError:
                payload = {"type": "text", "text": raw_text}

            kind = str(payload.get("type") or "").strip().lower()
            if kind == "ping":
                await self._send_event({"type": "pong", "ts": time.time()})
                continue

            if kind == "pong":
                continue

            if kind == "telemetry":
                underruns = int(payload.get("playback_underruns") or 0)
                if underruns > 0:
                    delta = max(0, underruns - self._client_playback_underruns)
                    self._client_playback_underruns = max(self._client_playback_underruns, underruns)
                    if delta > 0:
                        with _GEMINI_METRICS_LOCK:
                            _GEMINI_METRICS["total_playback_underruns"] = int(
                                _GEMINI_METRICS.get("total_playback_underruns", 0)
                            ) + delta
                        logger.warning(
                            f"Client playback underrun reported ({self.session_id}): total={self._client_playback_underruns}"
                        )
                continue

            if kind in ("audio_end", "audio_stream_end"):
                self._in_last_at = None
                with _GEMINI_METRICS_LOCK:
                    _GEMINI_METRICS["total_requests"] = int(_GEMINI_METRICS.get("total_requests", 0)) + 1
                _record_usage_delta(requests=1)
                await session.send_realtime_input(audio_stream_end=True)
                continue

            if kind == "audio":
                b64_data = str(payload.get("data") or "").strip()
                mime = str(payload.get("mime_type") or INPUT_PCM_MIME_TYPE).strip() or INPUT_PCM_MIME_TYPE
                if b64_data:
                    pcm_bytes = base64.b64decode(b64_data)
                    self._record_in_chunk(len(pcm_bytes))
                    await session.send_realtime_input(
                        audio=types.Blob(data=pcm_bytes, mime_type=mime)
                    )
                continue

            text_val = str(payload.get("text") or "").strip()
            if text_val:
                end_of_turn = bool(payload.get("end_of_turn", True))
                if end_of_turn:
                    with _GEMINI_METRICS_LOCK:
                        _GEMINI_METRICS["total_requests"] = int(_GEMINI_METRICS.get("total_requests", 0)) + 1
                    _record_usage_delta(requests=1)
                self._enqueue_transcript("user", text_val, {"source": "text_input"})
                await session.send_client_content(
                    turns=types.Content(
                        role="user",
                        parts=[types.Part(text=text_val)],
                    ),
                    turn_complete=end_of_turn,
                )

    async def _gemini_to_client_loop(self, session: Any) -> str:
        """Receives Gemini Live events across multiple turns; returns 'reconnect' on go_away or 'ended'."""
        while not self._closed:
            received_any = False
            async for response in session.receive():
                received_any = True
                if self._closed:
                    break

                if response.session_resumption_update:
                    upd = response.session_resumption_update
                    if upd.new_handle and getattr(upd, "resumable", True) is not False:
                        self._resumption_handle = upd.new_handle
                        _save_resumption_handle(self.session_id, self.auth_user.username, upd.new_handle)

                if response.go_away is not None:
                    logger.info(f"Received Gemini GoAway ({self.session_id}); preparing graceful reconnect.")
                    await self._send_event({"type": "status", "status": "reconnecting", "reason": "go_away"})
                    return "reconnect"

                if response.tool_call_cancellation and response.tool_call_cancellation.ids:
                    for cid in response.tool_call_cancellation.ids:
                        self._cancelled_tool_ids.add(str(cid))

                if response.tool_call and response.tool_call.function_calls:
                    for call in response.tool_call.function_calls:
                        task = asyncio.create_task(self._execute_and_respond_tool(session, call))
                        self._active_tool_tasks.add(task)
                        task.add_done_callback(self._active_tool_tasks.discard)

                content = response.server_content
                if content is None:
                    continue

                # Interruption / Barge-in must clear pending audio immediately before queueing new parts
                if content.interrupted is True:
                    dropped = self._clear_audio_queue()
                    logger.info(
                        f"Barge-in interruption detected ({self.session_id}); dropped {dropped} audio chunks."
                    )
                    self._flush_turn_transcripts()
                    await self._send_event({"type": "interrupt", "reason": "barge_in", "dropped_chunks": dropped})

                if content.model_turn and content.model_turn.parts:
                    self._last_activity_at = time.monotonic()
                    self._assistant_speaking = True
                    for part in content.model_turn.parts:
                        if part.inline_data and part.inline_data.data:
                            await self._queue_audio(bytes(part.inline_data.data))
                        elif part.text:
                            await self._send_event({"type": "model_text", "text": part.text})

                if content.input_transcription and content.input_transcription.text:
                    in_text = content.input_transcription.text
                    self._input_transcript_parts.append(in_text)
                    await self._send_event(
                        {
                            "type": "input_transcription",
                            "text": in_text,
                            "finished": bool(content.input_transcription.finished),
                        }
                    )
                    if content.input_transcription.finished:
                        full_in = " ".join(self._input_transcript_parts).strip()
                        self._input_transcript_parts.clear()
                        self._enqueue_transcript("user", full_in, {"source": "audio_transcription"})

                if content.output_transcription and content.output_transcription.text:
                    out_text = content.output_transcription.text
                    self._output_transcript_parts.append(out_text)
                    await self._send_event(
                        {
                            "type": "output_transcription",
                            "text": out_text,
                            "finished": bool(content.output_transcription.finished),
                        }
                    )
                    if content.output_transcription.finished:
                        full_out = " ".join(self._output_transcript_parts).strip()
                        self._output_transcript_parts.clear()
                        self._enqueue_transcript("assistant", full_out, {"source": "audio_transcription"})

                if content.turn_complete is True:
                    self._assistant_speaking = False
                    self._last_activity_at = time.monotonic()
                    self._out_last_at = None
                    self._flush_turn_transcripts()
                    await self._send_event({"type": "turn_complete", "stats": self._build_diagnostics_snapshot()})

            if not received_any:
                break

        return "ended"

    async def close_superseded(self) -> None:
        self._closed = True
        with contextlib.suppress(Exception):
            await self._send_event(
                {
                    "type": "status",
                    "status": "superseded",
                    "reason": "replaced_by_new_session",
                }
            )
            await self._flush_events(timeout=0.2)
        with contextlib.suppress(Exception):
            await self.websocket.close(code=1000, reason="superseded")

    async def run(self) -> None:
        subprotocol = getattr(getattr(self.websocket, "state", None), "ws_subprotocol", None)
        await self.websocket.accept(subprotocol=subprotocol)
        _enable_tcp_nodelay_on_websocket(self.websocket)

        cooldown_rem = get_quota_cooldown_remaining()
        if cooldown_rem > 0:
            cd_msg = (
                f"محدودیت نرخ یا سهمیه جمینای (429): به مدت {cooldown_rem} ثانیه تلاش مجدد متوقف شد تا مسدودیت تشدید نشود."
            )
            await self.websocket.send_json(
                {
                    "type": "error",
                    "error_code": "GEMINI_QUOTA_EXCEEDED",
                    "error_stage": "gemini_model_response",
                    "retry_after_seconds": cooldown_rem,
                    "message": cd_msg,
                    "detail": cd_msg,
                }
            )
            await self.websocket.close(code=1013, reason="quota_cooldown")
            return

        if not self.cfg.api_key:
            missing_msg = "کلید GEMINI_API_KEY در تنظیمات سرور ثبت نشده است."
            await self.websocket.send_json(
                {
                    "type": "error",
                    "error_code": "GEMINI_API_KEY_MISSING",
                    "message": missing_msg,
                    "detail": missing_msg,
                }
            )
            await self.websocket.close(code=1011)
            return

        floor_ok, floor_err_msg, floor_summary = await asyncio.to_thread(
            check_floor_voice_quota,
            int(self.auth_user.default_floor),
        )
        if not floor_ok:
            await self.websocket.send_json(
                {
                    "type": "error",
                    "error_code": "FLOOR_QUOTA_EXCEEDED",
                    "error_stage": "floor_quota",
                    "quota": floor_summary,
                    "message": floor_err_msg,
                    "detail": floor_err_msg,
                }
            )
            await self.websocket.close(code=1013, reason="floor_quota_exceeded")
            return

        session_started_monotonic = time.monotonic()

        session_key = (self.auth_user.username, int(self.auth_user.default_floor))
        async with _SESSION_REGISTRY_LOCK:
            prev = _ACTIVE_USER_FLOOR_SESSIONS.get(session_key)
            if prev is not None and prev is not self:
                logger.info(
                    f"Closing previous active session {prev.session_id} for {session_key} (singleton enforcement)"
                )
                await prev.close_superseded()
            _ACTIVE_USER_FLOOR_SESSIONS[session_key] = self

        writer_task = asyncio.create_task(self._ws_writer_loop())
        transcript_task = asyncio.create_task(self._transcript_worker())
        # Instant initial handshake acknowledgement so client UI never blocks waiting for upstream Gemini
        await self._send_event(
            {
                "type": "status",
                "status": "session_ready",
                "session_id": self.session_id,
                "resumed": self._resumed_from_client,
                "model": self.cfg.model,
                "voice": self.cfg.voice_name,
                "input_sample_rate": 16000,
                "output_sample_rate": OUTPUT_PCM_SAMPLE_RATE,
                "floor": self.auth_user.default_floor,
                "allowed_floors": list(self.auth_user.allowed_floors),
            }
        )

        try:
            floor_entities = await asyncio.wait_for(
                asyncio.to_thread(get_floor_entities_summary, self.auth_user.default_floor),
                timeout=1.5,
            )
        except Exception:
            floor_entities = []

        attempt = 0
        has_connected_once = False
        session_counted = False
        connect_started = time.monotonic()
        client_host = (self.websocket.client.host if self.websocket.client else "") or "unknown"
        is_lan_peer = client_host.startswith(("192.168.", "10.", "172.", "127.")) or client_host == "::1"
        logger.info(
            f"[Path 1: Phone->AVA] Connected session={self.session_id} user={self.auth_user.username} "
            f"client_ip={client_host} path={'lan' if is_lan_peer else 'remote'}"
        )
        proxy_url_opt, route_mode = resolve_gemini_route()
        tun_active, tun_name = detect_active_tun_vpn()
        with _GEMINI_METRICS_LOCK:
            _GEMINI_METRICS["active_sessions"] += 1
            _GEMINI_METRICS["total_sessions"] += 1
            session_counted = True
        _record_usage_delta(sessions=1)
        try:
            client = create_gemini_client(self.cfg)
            if isinstance(client, genai.Client):
                preflight = await _preflight_google_connectivity(proxy_url_opt, route_mode, timeout=2.5)
                logger.info(
                    f"[Path 2: AVA->Google] Preflight session={self.session_id} ok={preflight['ok']} "
                    f"route={route_mode} tun={tun_name or 'off'} proxy={proxy_url_opt or 'none'} "
                    f"target={preflight['target']} resolved_ip={preflight['resolved_ip'] or '-'} "
                    f"latency_ms={preflight['latency_ms']} err={preflight['error'] or '-'}"
                )
                if not preflight["ok"]:
                    err_code, err_stage, err_msg = classify_gemini_error_stage(
                        ConnectionError(f"voice_unavailable: {preflight['error']}"),
                        stage_hint="server_to_google",
                        route_mode=route_mode,
                        proxy_url=proxy_url_opt or "",
                    )
                    _record_gemini_error(err_msg)
                    await self._send_event(
                        {
                            "type": "error",
                            "error_code": err_code,
                            "error_stage": err_stage,
                            "route_mode": route_mode,
                            "message": err_msg,
                            "detail": err_msg,
                        }
                    )
                    await self._flush_events(timeout=0.5)
                    return
            while not self._closed:
                live_cfg = build_live_connect_config(
                    self.cfg,
                    self.auth_user,
                    floor_entities=floor_entities,
                    resumption_handle=self._resumption_handle,
                )
                connect_started = time.monotonic()
                try:
                    async with client.aio.live.connect(
                        model=self.cfg.model,
                        config=live_cfg,
                    ) as session:
                        attempt = 0
                        has_connected_once = True
                        connect_ms = max(1, int(round((time.monotonic() - connect_started) * 1000)))
                        with _GEMINI_METRICS_LOCK:
                            _GEMINI_METRICS["last_connect_latency_ms"] = connect_ms
                            _GEMINI_METRICS["last_connected_at"] = time.time()
                        await self._send_event(
                            {
                                "type": "status",
                                "status": "connected",
                                "session_id": self.session_id,
                                "resumed": bool(self._resumption_handle),
                                "model": self.cfg.model,
                                "voice": self.cfg.voice_name,
                                "input_sample_rate": 16000,
                                "output_sample_rate": OUTPUT_PCM_SAMPLE_RATE,
                                "floor": self.auth_user.default_floor,
                                "allowed_floors": list(self.auth_user.allowed_floors),
                            }
                        )

                        in_task = asyncio.create_task(self._client_to_gemini_loop(session))
                        out_task = asyncio.create_task(self._gemini_to_client_loop(session))

                        async def _idle_watchdog() -> str:
                            while not self._closed:
                                await asyncio.sleep(1.0)
                                if not self._assistant_speaking and (time.monotonic() - self._last_activity_at) >= self._idle_timeout_seconds:
                                    logger.info(f"Idle timeout ({self._idle_timeout_seconds}s) for session {self.session_id}; closing cleanly.")
                                    await self._send_event(
                                        {"type": "status", "status": "idle_closed", "reason": "idle_timeout"}
                                    )
                                    self._closed = True
                                    return "idle_timeout"
                            return "closed"

                        idle_task = asyncio.create_task(_idle_watchdog())
                        done, pending = await asyncio.wait(
                            {in_task, out_task, idle_task},
                            return_when=asyncio.FIRST_COMPLETED,
                        )
                        for p in pending:
                            p.cancel()
                            with contextlib.suppress(asyncio.CancelledError):
                                await p

                        for d in done:
                            exc = d.exception()
                            if exc is not None:
                                raise exc

                        if out_task in done and not self._closed:
                            res = out_task.result()
                            if res == "reconnect":
                                self._upstream_reconnects += 1
                                with _GEMINI_METRICS_LOCK:
                                    _GEMINI_METRICS["total_upstream_reconnects"] = int(
                                        _GEMINI_METRICS.get("total_upstream_reconnects", 0)
                                    ) + 1
                                continue
                            if res == "ended" and self._resumption_handle and attempt < MAX_WS_RECONNECT_ATTEMPTS:
                                attempt += 1
                                self._upstream_reconnects += 1
                                with _GEMINI_METRICS_LOCK:
                                    _GEMINI_METRICS["total_upstream_reconnects"] = int(
                                        _GEMINI_METRICS.get("total_upstream_reconnects", 0)
                                    ) + 1
                                delay_s = min(float(2 * (2 ** (attempt - 1))), 30.0)
                                await self._send_event(
                                    {
                                        "type": "status",
                                        "status": "reconnecting",
                                        "attempt": attempt,
                                        "delay_seconds": delay_s,
                                        "reason": "stream_ended",
                                    }
                                )
                                await asyncio.sleep(delay_s)
                                continue
                        break

                except WebSocketDisconnect:
                    self._closed = True
                    break
                except (genai_errors.APIError, WebSocketException, ConnectionError, TimeoutError, OSError) as net_exc:
                    if self._closed:
                        break
                    stage_hint = "gemini_model_response" if has_connected_once else "server_to_google"
                    logger.warning(
                        f"[Path 2: AVA->Google] Error session={self.session_id} stage={stage_hint} "
                        f"route={route_mode} proxy={proxy_url_opt or 'none'} attempt={attempt + 1}: "
                        f"{sanitize_for_log(net_exc)}"
                    )
                    err_code, err_stage, err_msg = classify_gemini_error_stage(
                        net_exc,
                        stage_hint=stage_hint,
                        route_mode=route_mode,
                        proxy_url=proxy_url_opt or "",
                    )
                    if err_code == "GEMINI_QUOTA_EXCEEDED":
                        retry_after = trigger_quota_cooldown(60.0)
                        _record_gemini_error(err_msg)
                        await self._send_event(
                            {
                                "type": "error",
                                "error_code": err_code,
                                "error_stage": err_stage,
                                "route_mode": route_mode,
                                "retry_after_seconds": retry_after,
                                "message": err_msg,
                                "detail": err_msg,
                            }
                        )
                        await self._flush_events(timeout=0.5)
                        break

                    if not has_connected_once:
                        _record_gemini_error(err_msg)
                        await self._send_event(
                            {
                                "type": "error",
                                "error_code": err_code,
                                "error_stage": err_stage,
                                "route_mode": route_mode,
                                "message": err_msg,
                                "detail": err_msg,
                            }
                        )
                        await self._flush_events(timeout=0.5)
                        break

                    attempt += 1
                    if attempt > MAX_WS_RECONNECT_ATTEMPTS:
                        _record_gemini_error(err_msg)
                        await self._send_event(
                            {
                                "type": "error",
                                "error_code": "GEMINI_LIVE_DISCONNECTED",
                                "error_stage": err_stage,
                                "route_mode": route_mode,
                                "message": err_msg,
                                "detail": err_msg,
                            }
                        )
                        await self._flush_events(timeout=0.5)
                        break
                    self._upstream_reconnects += 1
                    with _GEMINI_METRICS_LOCK:
                        _GEMINI_METRICS["total_upstream_reconnects"] = int(
                            _GEMINI_METRICS.get("total_upstream_reconnects", 0)
                        ) + 1
                    delay_s = min(float(2 * (2 ** (attempt - 1))), 30.0)
                    await self._send_event(
                        {
                            "type": "status",
                            "status": "reconnecting",
                            "attempt": attempt,
                            "delay_seconds": delay_s,
                        }
                    )
                    await asyncio.sleep(delay_s)
                except asyncio.CancelledError:
                    self._closed = True
                    break
                except Exception as exc:
                    stage_hint = "gemini_model_response" if has_connected_once else "server_to_google"
                    logger.exception(f"Unexpected Gemini Live bridge error ({self.session_id}, stage={stage_hint}): {exc}")
                    err_code, err_stage, err_msg = classify_gemini_error_stage(
                        exc,
                        stage_hint=stage_hint,
                        route_mode=route_mode,
                        proxy_url=proxy_url_opt or "",
                    )
                    retry_after = trigger_quota_cooldown(60.0) if err_code == "GEMINI_QUOTA_EXCEEDED" else 0
                    _record_gemini_error(err_msg)
                    await self._send_event(
                        {
                            "type": "error",
                            "error_code": err_code,
                            "error_stage": err_stage,
                            "route_mode": route_mode,
                            **({"retry_after_seconds": retry_after} if retry_after else {}),
                            "message": err_msg,
                            "detail": err_msg,
                        }
                    )
                    await self._flush_events(timeout=0.5)
                    break
        except Exception as init_exc:
            logger.exception(f"Gemini Live client initialization error ({self.session_id}): {init_exc}")
            err_code, err_stage, err_msg = classify_gemini_error_stage(
                init_exc,
                stage_hint="server_to_google",
                route_mode=route_mode,
                proxy_url=proxy_url_opt or "",
            )
            _record_gemini_error(err_msg)
            await self._send_event(
                {
                    "type": "error",
                    "error_code": err_code,
                    "error_stage": err_stage,
                    "route_mode": route_mode,
                    "message": err_msg,
                    "detail": err_msg,
                }
            )
            await self._flush_events(timeout=0.5)
        finally:
            elapsed_voice_sec = max(0.0, time.monotonic() - session_started_monotonic)
            if has_connected_once and elapsed_voice_sec > 0.2:
                await asyncio.to_thread(
                    record_floor_voice_seconds,
                    int(self.auth_user.default_floor),
                    elapsed_voice_sec,
                )
            with _RESUMPTION_CACHE_LOCK:
                _SESSION_RESUMPTION_CACHE.pop(self.session_id, None)
            async with _SESSION_REGISTRY_LOCK:
                if _ACTIVE_USER_FLOOR_SESSIONS.get(session_key) is self:
                    _ACTIVE_USER_FLOOR_SESSIONS.pop(session_key, None)
            if session_counted:
                with _GEMINI_METRICS_LOCK:
                    _GEMINI_METRICS["active_sessions"] = max(0, int(_GEMINI_METRICS["active_sessions"]) - 1)
            diag = self._build_diagnostics_snapshot()
            logger.info(
                f"Gemini Live session summary ({self.session_id}): "
                f"in={diag['in_chunks']}ch/{diag['in_bytes']}B (avg={diag['in_avg_delta_ms']}ms, max={diag['in_max_delta_ms']}ms, gaps>100ms={diag['in_gaps_gt_100ms']}), "
                f"out={diag['out_chunks']}ch/{diag['out_bytes']}B (avg={diag['out_avg_delta_ms']}ms, max={diag['out_max_delta_ms']}ms, gaps>180ms={diag['out_gaps_gt_180ms']}), "
                f"reconnects={diag['upstream_reconnects']}, underruns={diag['client_playback_underruns']}"
            )
            await self._flush_events(timeout=0.3)
            self._closed = True
            self._flush_turn_transcripts()
            await self._transcript_queue.put(None)
            with contextlib.suppress(asyncio.TimeoutError, Exception):
                await asyncio.wait_for(transcript_task, timeout=1.5)
            for task in list(self._active_tool_tasks):
                task.cancel()
            writer_task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await writer_task
            with contextlib.suppress(Exception):
                await self.websocket.close()
