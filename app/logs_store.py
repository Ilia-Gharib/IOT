"""Persistent system log, connection telemetry query, and admin audit store."""

from __future__ import annotations

import csv
import io
import json
import logging
import queue
import re
import threading
import time
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

from app.auth import _db_lock, get_db_connection, init_db, sanitize_for_log

_SCHEMA_READY = False
_SYS_INSERT_COUNT = 0
_AUDIT_INSERT_COUNT = 0
_TRIM_INTERVAL = 50
_HANDLER_LOCAL = threading.local()
_LOG_QUEUE: "queue.Queue[Tuple[str, str, str, str, float]]" = queue.Queue(maxsize=1000)
_LOG_WORKER_LOCK = threading.Lock()
_LOG_WORKER_STARTED = False

_SECRET_PATTERNS = [
    re.compile(r"(AQ\.[A-Za-z0-9_-]{8,})"),
    re.compile(r"(AIza[A-Za-z0-9_-]{12,})"),
    re.compile(r"(eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}(?:\.[A-Za-z0-9_-]{6,})?)"),
    re.compile(r"(Bearer\s+[A-Za-z0-9._~+/=-]{10,})", re.IGNORECASE),
    re.compile(
        r"((?:api[_-]?key|token|secret|password|authorization)\s*[=:]\s*['\"]?)([^\s,'\";&]{8,})",
        re.IGNORECASE,
    ),
]

VALID_LEVELS = {"info", "warn", "error"}
VALID_CATEGORIES = {"connection", "gemini", "ha", "network", "auth", "system"}


def redact_secrets(text: Any, *, max_len: int = 800) -> str:
    """Strip credentials, tokens, and control characters from log text."""
    raw = str(text or "").replace("\r", " ").replace("\n", " ").strip()
    if not raw:
        return ""
    cleaned = raw
    cleaned = _SECRET_PATTERNS[0].sub("****", cleaned)
    cleaned = _SECRET_PATTERNS[1].sub("****", cleaned)
    cleaned = _SECRET_PATTERNS[2].sub("****.****", cleaned)
    cleaned = _SECRET_PATTERNS[3].sub("Bearer ****", cleaned)
    cleaned = _SECRET_PATTERNS[4].sub(r"\1****", cleaned)
    return sanitize_for_log(cleaned, max_len=max_len)


def _format_iso(ts: float) -> str:
    try:
        return datetime.fromtimestamp(float(ts), tz=timezone.utc).isoformat()
    except Exception:
        return ""


def init_logs_schema() -> None:
    """Ensure system_logs and admin_audit_logs tables exist in SQLite."""
    global _SCHEMA_READY
    if _SCHEMA_READY:
        return
    init_db()
    with _db_lock:
        if _SCHEMA_READY:
            return
        conn = get_db_connection()
        try:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS system_logs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    created_at REAL NOT NULL,
                    house_id TEXT NOT NULL DEFAULT '',
                    level TEXT NOT NULL DEFAULT 'info',
                    category TEXT NOT NULL DEFAULT 'system',
                    message TEXT NOT NULL,
                    detail TEXT NOT NULL DEFAULT ''
                );
                CREATE INDEX IF NOT EXISTS idx_system_logs_ts ON system_logs(created_at DESC);
                CREATE INDEX IF NOT EXISTS idx_system_logs_filter ON system_logs(house_id, level, category);

                CREATE TABLE IF NOT EXISTS admin_audit_logs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    created_at REAL NOT NULL,
                    username TEXT NOT NULL,
                    action TEXT NOT NULL,
                    target TEXT NOT NULL DEFAULT '',
                    ip_address TEXT NOT NULL DEFAULT '',
                    status TEXT NOT NULL DEFAULT 'ok',
                    detail TEXT NOT NULL DEFAULT ''
                );
                CREATE INDEX IF NOT EXISTS idx_admin_audit_ts ON admin_audit_logs(created_at DESC);
                """
            )
            conn.commit()
            _SCHEMA_READY = True
        finally:
            conn.close()


def reset_logs_cache_for_tests() -> None:
    """Allow tests targeting a fresh SQLite DB path to recreate log tables."""
    global _SCHEMA_READY
    _SCHEMA_READY = False
_SYS_INSERT_COUNT = 0
_AUDIT_INSERT_COUNT = 0
_TRIM_INTERVAL = 50


def normalize_level(level: str) -> str:
    lowered = (level or "info").strip().lower()
    if lowered in {"warning", "warn"}:
        return "warn"
    if lowered in {"error", "critical", "fatal"}:
        return "error"
    return "info"


def normalize_category(category: str) -> str:
    lowered = (category or "system").strip().lower()
    if lowered in VALID_CATEGORIES:
        return lowered
    return "system"


def record_system_log(
    level: str,
    category: str,
    message: str,
    *,
    house_id: str = "",
    detail: str = "",
    created_at: Optional[float] = None,
) -> None:
    """Persist a sanitized structured log entry and trim old rows."""
    init_logs_schema()
    lvl = normalize_level(level)
    cat = normalize_category(category)
    hid = sanitize_for_log(house_id or "", max_len=32)
    msg = redact_secrets(message, max_len=500)
    det = redact_secrets(detail, max_len=800)
    ts = float(created_at if created_at is not None else time.time())
    if not msg:
        return
    global _SYS_INSERT_COUNT
    with _db_lock:
        conn = get_db_connection()
        try:
            conn.execute(
                """
                INSERT INTO system_logs (created_at, house_id, level, category, message, detail)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                (ts, hid, lvl, cat, msg, det),
            )
            _SYS_INSERT_COUNT += 1
            if _SYS_INSERT_COUNT >= _TRIM_INTERVAL:
                _SYS_INSERT_COUNT = 0
                conn.execute(
                    """
                    DELETE FROM system_logs
                    WHERE id NOT IN (
                        SELECT id FROM system_logs ORDER BY id DESC LIMIT 2000
                    )
                    """
                )
            conn.commit()
        finally:
            conn.close()


def record_audit_log(
    username: str,
    action: str,
    *,
    target: str = "",
    ip_address: str = "",
    status: str = "ok",
    detail: str = "",
) -> None:
    """Record an administrative authentication or configuration action."""
    init_logs_schema()
    ts = time.time()
    user_clean = sanitize_for_log(username or "anonymous", max_len=64)
    action_clean = sanitize_for_log(action or "unknown", max_len=64)
    target_clean = sanitize_for_log(target or "", max_len=96)
    ip_clean = sanitize_for_log(ip_address or "", max_len=64)
    status_clean = sanitize_for_log(status or "ok", max_len=24)
    detail_clean = redact_secrets(detail, max_len=500)
    global _AUDIT_INSERT_COUNT
    with _db_lock:
        conn = get_db_connection()
        try:
            conn.execute(
                """
                INSERT INTO admin_audit_logs (created_at, username, action, target, ip_address, status, detail)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (ts, user_clean, action_clean, target_clean, ip_clean, status_clean, detail_clean),
            )
            _AUDIT_INSERT_COUNT += 1
            if _AUDIT_INSERT_COUNT >= _TRIM_INTERVAL:
                _AUDIT_INSERT_COUNT = 0
                conn.execute(
                    """
                    DELETE FROM admin_audit_logs
                    WHERE id NOT IN (
                        SELECT id FROM admin_audit_logs ORDER BY id DESC LIMIT 1000
                    )
                    """
                )
            conn.commit()
        finally:
            conn.close()


def list_audit_logs(*, limit: int = 100) -> List[Dict[str, Any]]:
    """Return latest admin audit log rows."""
    init_logs_schema()
    capped = max(1, min(int(limit or 100), 500))
    with _db_lock:
        conn = get_db_connection()
        try:
            rows = conn.execute(
                """
                SELECT id, created_at, username, action, target, ip_address, status, detail
                FROM admin_audit_logs
                ORDER BY created_at DESC, id DESC
                LIMIT ?
                """,
                (capped,),
            ).fetchall()
        finally:
            conn.close()
    return [
        {
            "id": int(r["id"]),
            "created_at": float(r["created_at"]),
            "timestamp": _format_iso(float(r["created_at"])),
            "username": r["username"],
            "action": r["action"],
            "target": r["target"],
            "ip_address": r["ip_address"],
            "status": r["status"],
            "detail": r["detail"],
        }
        for r in rows
    ]


def list_system_logs(
    *,
    house_id: str = "",
    level: str = "",
    category: str = "",
    q: str = "",
    limit: int = 150,
    include_connection_events: bool = True,
) -> List[Dict[str, Any]]:
    """Query filtered system logs merged with connection telemetry events."""
    init_logs_schema()
    capped = max(1, min(int(limit or 150), 500))
    hid = (house_id or "").strip().lower()
    lvl = normalize_level(level) if (level or "").strip() else ""
    cat = (category or "").strip().lower()
    search = (q or "").strip().lower()

    results: List[Dict[str, Any]] = []
    with _db_lock:
        conn = get_db_connection()
        try:
            clauses = ["1=1"]
            params: List[Any] = []
            if hid:
                clauses.append("LOWER(house_id) = ?")
                params.append(hid)
            if lvl:
                clauses.append("level = ?")
                params.append(lvl)
            if cat and cat in VALID_CATEGORIES:
                clauses.append("category = ?")
                params.append(cat)
            if search:
                clauses.append("(LOWER(message) LIKE ? OR LOWER(detail) LIKE ? OR LOWER(house_id) LIKE ?)")
                like = f"%{search}%"
                params.extend([like, like, like])

            sql = f"""
                SELECT id, created_at, house_id, level, category, message, detail
                FROM system_logs
                WHERE {' AND '.join(clauses)}
                ORDER BY created_at DESC, id DESC
                LIMIT ?
            """
            params.append(capped)
            rows = conn.execute(sql, params).fetchall()
            for r in rows:
                results.append(
                    {
                        "id": f"sys-{r['id']}",
                        "created_at": float(r["created_at"]),
                        "timestamp": _format_iso(float(r["created_at"])),
                        "house_id": r["house_id"],
                        "level": r["level"],
                        "category": r["category"],
                        "message": r["message"],
                        "detail": r["detail"],
                    }
                )

            if include_connection_events and (not cat or cat == "connection") and (not lvl or lvl in {"info", "warn", "error"}):
                has_table = conn.execute(
                    "SELECT 1 FROM sqlite_master WHERE type='table' AND name='connection_events'"
                ).fetchone()
                if has_table:
                    ev_cols = {r["name"] for r in conn.execute("PRAGMA table_info(connection_events)").fetchall()}
                    has_extended = "interface_name" in ev_cols and "success" in ev_cols
                    ev_clauses = ["1=1"]
                    ev_params: List[Any] = []
                    if hid:
                        ev_clauses.append("LOWER(house_id) = ?")
                        ev_params.append(hid)
                    select_cols = (
                        "id, house_id, username, route, duration_ms, local_url, "
                        "interface_name, client_ip, target_url, vpn_active, bound_to_wifi, stage, error_detail, success, created_at"
                        if has_extended
                        else "id, house_id, username, route, duration_ms, local_url, created_at"
                    )
                    ev_rows = conn.execute(
                        f"""
                        SELECT {select_cols}
                        FROM connection_events
                        WHERE {' AND '.join(ev_clauses)}
                        ORDER BY created_at DESC, id DESC
                        LIMIT ?
                        """,
                        ev_params + [capped],
                    ).fetchall()
                    for ev in ev_rows:
                        is_ok = bool(ev["success"]) if has_extended else True
                        if not is_ok:
                            ev_lvl = "error"
                        elif ev["route"] in {"remote", "offline"}:
                            ev_lvl = "warn"
                        else:
                            ev_lvl = "info"
                        if lvl and ev_lvl != lvl:
                            continue
                        dur_txt = f" ({ev['duration_ms']}ms)" if ev["duration_ms"] is not None else ""
                        stage_txt = f" [{ev['stage']}]" if (has_extended and ev["stage"]) else ""
                        status_txt = "اتصال موبایل" if is_ok else "خطای مسیر موبایل"
                        msg = f"{status_txt} از مسیر {ev['route']}{stage_txt}{dur_txt}"
                        det_parts = [
                            f"user={ev['username'] or '-'}",
                            f"url={(ev['target_url'] if has_extended and ev['target_url'] else ev['local_url']) or '-'}",
                        ]
                        if has_extended:
                            if ev["interface_name"]:
                                det_parts.append(f"iface={ev['interface_name']}")
                            if ev["client_ip"]:
                                det_parts.append(f"client_ip={ev['client_ip']}")
                            if ev["vpn_active"] is not None:
                                det_parts.append(f"vpn={'on' if ev['vpn_active'] else 'off'}")
                            if ev["bound_to_wifi"] is not None:
                                det_parts.append(f"wifi_bind={'on' if ev['bound_to_wifi'] else 'off'}")
                            if ev["error_detail"]:
                                det_parts.append(f"err={ev['error_detail']}")
                        det = redact_secrets(" ".join(det_parts), max_len=450)
                        if search:
                            hay = f"{ev['house_id']} {msg} {det}".lower()
                            if search not in hay:
                                continue
                        results.append(
                            {
                                "id": f"conn-{ev['id']}",
                                "created_at": float(ev["created_at"]),
                                "timestamp": _format_iso(float(ev["created_at"])),
                                "house_id": ev["house_id"],
                                "level": ev_lvl,
                                "category": "connection",
                                "message": msg,
                                "detail": det,
                            }
                        )
        finally:
            conn.close()

    results.sort(key=lambda item: float(item["created_at"]), reverse=True)
    return results[:capped]


def export_logs_csv(rows: List[Dict[str, Any]]) -> str:
    """Serialize log rows into UTF-8 CSV (with BOM for Excel Persian support)."""
    buf = io.StringIO()
    buf.write("\ufeff")
    writer = csv.writer(buf)
    writer.writerow(["timestamp", "house_id", "level", "category", "message", "detail"])
    for row in rows:
        writer.writerow(
            [
                row.get("timestamp", ""),
                row.get("house_id", ""),
                row.get("level", ""),
                row.get("category", ""),
                row.get("message", ""),
                row.get("detail", ""),
            ]
        )
    return buf.getvalue()


def export_logs_json(rows: List[Dict[str, Any]]) -> str:
    """Serialize log rows into formatted JSON string."""
    return json.dumps({"count": len(rows), "logs": rows}, ensure_ascii=False, indent=2)


def _infer_category(logger_name: str, message: str) -> str:
    lower_name = (logger_name or "").lower()
    lower_msg = (message or "").lower()
    if "gemini" in lower_name or "gemini" in lower_msg:
        return "gemini"
    if "ha_client" in lower_name or "home assistant" in lower_msg or "floor" in lower_msg and "ha" in lower_msg:
        return "ha"
    if "mdns" in lower_name or "heartbeat" in lower_name or "mdns" in lower_msg or "heartbeat" in lower_msg:
        return "network"
    if "auth" in lower_name or "login" in lower_msg or "token" in lower_msg:
        return "auth"
    if "ws" in lower_msg or "connect" in lower_msg:
        return "connection"
    return "system"


def _extract_house_id(message: str) -> str:
    match = re.search(r"\b(floor\d+|house[_-]?\d+)\b", message or "", re.IGNORECASE)
    return match.group(1).lower() if match else ""


def _sqlite_log_worker() -> None:
    """Drains queued log records to SQLite in a background thread so event loops never block."""
    while True:
        lvl, cat, msg, hid, ts = _LOG_QUEUE.get()
        try:
            record_system_log(lvl, cat, msg, house_id=hid, created_at=ts)
        except Exception:
            pass
        finally:
            _LOG_QUEUE.task_done()


def _ensure_log_worker_started() -> None:
    global _LOG_WORKER_STARTED
    if _LOG_WORKER_STARTED:
        return
    with _LOG_WORKER_LOCK:
        if _LOG_WORKER_STARTED:
            return
        t = threading.Thread(target=_sqlite_log_worker, name="SQLiteLogWorker", daemon=True)
        t.start()
        _LOG_WORKER_STARTED = True


class SQLiteLogHandler(logging.Handler):
    """Non-blocking logging handler forwarding SmartBuildingVoiceGateway logs into SQLite."""

    def emit(self, record: logging.LogRecord) -> None:
        if getattr(_HANDLER_LOCAL, "active", False):
            return
        if record.name.endswith("logs_store"):
            return
        try:
            _HANDLER_LOCAL.active = True
            msg = self.format(record) if self.formatter else record.getMessage()
            level = (
                "error"
                if record.levelno >= logging.ERROR
                else ("warn" if record.levelno >= logging.WARNING else "info")
            )
            cat = _infer_category(record.name, msg)
            hid = _extract_house_id(msg)
            _ensure_log_worker_started()
            item = (level, cat, msg, hid, float(record.created))
            try:
                _LOG_QUEUE.put_nowait(item)
            except queue.Full:
                try:
                    _LOG_QUEUE.get_nowait()
                    _LOG_QUEUE.task_done()
                except queue.Empty:
                    pass
                try:
                    _LOG_QUEUE.put_nowait(item)
                except queue.Full:
                    pass
        except Exception:
            pass
        finally:
            _HANDLER_LOCAL.active = False


def attach_sqlite_log_handler(logger_prefix: str = "SmartBuildingVoiceGateway") -> None:
    """Attach a singleton SQLiteLogHandler to the application root logger."""
    target_logger = logging.getLogger(logger_prefix)
    for handler in target_logger.handlers:
        if isinstance(handler, SQLiteLogHandler):
            return
    handler = SQLiteLogHandler(level=logging.INFO)
    target_logger.addHandler(handler)
