import hmac
import ipaddress
import logging
import os
import re
import secrets
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

try:
    from app.auth import DB_PATH, _db_lock, get_db_connection, init_db
    from app.config import BASE_DIR, detect_primary_lan_ip, get_network_mode
except ImportError:
    from auth import DB_PATH, _db_lock, get_db_connection, init_db  # type: ignore
    from config import BASE_DIR, detect_primary_lan_ip, get_network_mode  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.Houses")

HOUSE_ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{1,31}$")
_SAFE_IFACE_RE = re.compile(r"^[a-zA-Z0-9._-]{1,32}$")
RESERVED_SYSTEM_PORTS = {8000, 8001, 10808}
_HOUSES_SCHEMA_DB_PATH: Optional[Path] = None

_HA_CONFIG_TEMPLATE = """homeassistant:
  name: "{name}"
  unit_system: metric
  time_zone: Asia/Tehran

default_config:

http:
  use_x_forwarded_for: true
  trusted_proxies:
    - 127.0.0.1
    - ::1
    - 172.16.0.0/12

demo:
"""


def mask_secret(secret: str) -> str:
    clean = (secret or "").strip()
    if not clean:
        return ""
    if len(clean) <= 4:
        return "****"
    return f"****{clean[-4:]}"


def _ensure_houses_table() -> None:
    global _HOUSES_SCHEMA_DB_PATH
    try:
        from app import auth as _auth_mod
        current_db = Path(_auth_mod.DB_PATH).resolve()
    except Exception:
        current_db = Path(DB_PATH).resolve()
    if _HOUSES_SCHEMA_DB_PATH == current_db and current_db.exists():
        return
    init_db()
    with _db_lock:
        if _HOUSES_SCHEMA_DB_PATH == current_db and current_db.exists():
            return
        conn = get_db_connection()
        try:
            with conn:
                conn.execute(
                    """
                    CREATE TABLE IF NOT EXISTS houses (
                        house_id TEXT PRIMARY KEY,
                        name TEXT NOT NULL,
                        floor_number INTEGER NOT NULL UNIQUE,
                        ha_port INTEGER NOT NULL UNIQUE,
                        ha_ip TEXT NOT NULL DEFAULT '',
                        ha_subnet TEXT NOT NULL DEFAULT '192.168.1.0/24',
                        ha_gateway TEXT NOT NULL DEFAULT '192.168.1.1',
                        vlan_iface TEXT NOT NULL DEFAULT 'eth0',
                        vlan_id INTEGER,
                        ha_token TEXT NOT NULL DEFAULT '',
                        discovery_token TEXT NOT NULL DEFAULT '',
                        mdns_host TEXT NOT NULL,
                        local_url TEXT NOT NULL DEFAULT '',
                        last_heartbeat_at REAL,
                        last_connect_route TEXT DEFAULT '',
                        last_connect_ms INTEGER,
                        enabled INTEGER NOT NULL DEFAULT 1,
                        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
                    )
                    """
                )
                # Migrate existing houses table to include discovery_token if missing
                cols = {r["name"] for r in conn.execute("PRAGMA table_info(houses)").fetchall()}
                if "discovery_token" not in cols:
                    conn.execute("ALTER TABLE houses ADD COLUMN discovery_token TEXT NOT NULL DEFAULT ''")

                cur = conn.execute("SELECT COUNT(*) FROM houses")
                if cur.fetchone()[0] == 0:
                    t1 = (os.getenv("HA_TOKEN_FLOOR1", "").strip() or os.getenv("HA_FLOOR1_TOKEN", "").strip())
                    t2 = (os.getenv("HA_TOKEN_FLOOR2", "").strip() or os.getenv("HA_FLOOR2_TOKEN", "").strip())
                    conn.executemany(
                        """
                        INSERT INTO houses
                        (house_id, name, floor_number, ha_port, ha_ip, ha_subnet, ha_gateway, vlan_iface, vlan_id, ha_token, discovery_token, mdns_host, enabled)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)
                        """,
                        [
                            ("floor1", "طبقه اول", 1, 8124, "192.168.1.241", "192.168.1.0/24", "192.168.1.1", "eth0.10", 10, t1, secrets.token_urlsafe(32), "ha-floor1.local"),
                            ("floor2", "طبقه دوم", 2, 8125, "192.168.1.242", "192.168.1.0/24", "192.168.1.1", "eth0.20", 20, t2, secrets.token_urlsafe(32), "ha-floor2.local"),
                        ],
                    )
                    logger.info("Seeded default houses (floor1, floor2) in SQLite houses table.")
                else:
                    # Ensure every house has a unique per-house discovery_token
                    rows_missing = conn.execute(
                        "SELECT house_id FROM houses WHERE discovery_token IS NULL OR discovery_token = ''"
                    ).fetchall()
                    for rm in rows_missing:
                        conn.execute(
                            "UPDATE houses SET discovery_token = ? WHERE house_id = ?",
                            (secrets.token_urlsafe(32), rm["house_id"]),
                        )

                conn.execute(
                    """
                    CREATE TABLE IF NOT EXISTS connection_events (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        house_id TEXT NOT NULL,
                        username TEXT DEFAULT '',
                        route TEXT NOT NULL,
                        duration_ms INTEGER,
                        local_url TEXT DEFAULT '',
                        interface_name TEXT DEFAULT '',
                        client_ip TEXT DEFAULT '',
                        target_url TEXT DEFAULT '',
                        vpn_active INTEGER,
                        bound_to_wifi INTEGER,
                        stage TEXT DEFAULT '',
                        error_detail TEXT DEFAULT '',
                        success INTEGER NOT NULL DEFAULT 1,
                        created_at REAL NOT NULL
                    )
                    """
                )
                ev_cols = {r["name"] for r in conn.execute("PRAGMA table_info(connection_events)").fetchall()}
                for col_name, col_def in (
                    ("interface_name", "TEXT DEFAULT ''"),
                    ("client_ip", "TEXT DEFAULT ''"),
                    ("target_url", "TEXT DEFAULT ''"),
                    ("vpn_active", "INTEGER"),
                    ("bound_to_wifi", "INTEGER"),
                    ("stage", "TEXT DEFAULT ''"),
                    ("error_detail", "TEXT DEFAULT ''"),
                    ("success", "INTEGER NOT NULL DEFAULT 1"),
                ):
                    if col_name not in ev_cols:
                        conn.execute(f"ALTER TABLE connection_events ADD COLUMN {col_name} {col_def}")
            _HOUSES_SCHEMA_DB_PATH = current_db
        finally:
            conn.close()


def _row_to_house_dict(row: Any, *, include_secrets: bool = False) -> Dict[str, Any]:
    d = dict(row)
    raw_token = str(d.get("ha_token") or "")
    raw_disc = str(d.get("discovery_token") or "")
    d["token_configured"] = bool(raw_token.strip())
    d["ha_token_masked"] = mask_secret(raw_token)
    d["discovery_token_masked"] = mask_secret(raw_disc)
    if not include_secrets:
        d.pop("ha_token", None)
        d.pop("discovery_token", None)
    d["enabled"] = bool(d.get("enabled", 1))
    mode = get_network_mode()
    if mode == "macvlan" and d.get("ha_ip"):
        d["effective_ha_url"] = f"http://{d['ha_ip']}:8123"
    else:
        d["effective_ha_url"] = f"http://127.0.0.1:{d['ha_port']}"
    return d


def list_houses(*, include_secrets: bool = False, only_enabled: bool = False) -> List[Dict[str, Any]]:
    _ensure_houses_table()
    with _db_lock:
        conn = get_db_connection()
        try:
            sql = "SELECT * FROM houses"
            if only_enabled:
                sql += " WHERE enabled = 1"
            sql += " ORDER BY floor_number ASC"
            rows = conn.execute(sql).fetchall()
            return [_row_to_house_dict(r, include_secrets=include_secrets) for r in rows]
        finally:
            conn.close()


def get_house_by_id(house_id: str, *, include_secrets: bool = False) -> Optional[Dict[str, Any]]:
    _ensure_houses_table()
    clean = (house_id or "").strip().lower()
    if not clean:
        return None
    with _db_lock:
        conn = get_db_connection()
        try:
            row = conn.execute("SELECT * FROM houses WHERE house_id = ?", (clean,)).fetchone()
            return _row_to_house_dict(row, include_secrets=include_secrets) if row else None
        finally:
            conn.close()


def get_house_by_floor(floor_number: int, *, include_secrets: bool = False) -> Optional[Dict[str, Any]]:
    _ensure_houses_table()
    with _db_lock:
        conn = get_db_connection()
        try:
            row = conn.execute("SELECT * FROM houses WHERE floor_number = ?", (int(floor_number),)).fetchone()
            return _row_to_house_dict(row, include_secrets=include_secrets) if row else None
        finally:
            conn.close()


def _validate_house_inputs(
    house_id: str,
    floor_number: int,
    ha_port: int,
    ha_ip: str,
    *,
    vlan_iface: str = "eth0",
    ha_subnet: str = "192.168.1.0/24",
    ha_gateway: str = "192.168.1.1",
) -> None:
    if not HOUSE_ID_RE.fullmatch(house_id):
        raise ValueError("شناسه خانه (house_id) باید ۲ تا ۳۲ کاراکتر انگلیسی کوچک، عدد، خط تیره یا زیرخط باشد.")
    if floor_number < 1 or floor_number > 100:
        raise ValueError("شماره طبقه/واحد باید بین ۱ تا ۱۰۰ باشد.")
    if ha_port < 1024 or ha_port > 65535:
        raise ValueError("پورت Home Assistant باید بین 1024 تا 65535 باشد.")
    gateway_port = int(os.getenv("PORT", "8000"))
    if ha_port in RESERVED_SYSTEM_PORTS or ha_port == gateway_port:
        raise ValueError(f"پورت {ha_port} توسط سرویس سیستم رزرو شده است.")
    if vlan_iface and not _SAFE_IFACE_RE.fullmatch(vlan_iface):
        raise ValueError("نام اینترفیس شبکه (vlan_iface) نامعتبر است.")
    if ha_subnet:
        try:
            net_obj = ipaddress.IPv4Network(ha_subnet, strict=False)
            if not net_obj.is_private:
                raise ValueError("ساب‌نت شبکه باید در رنج خصوصی (RFC1918) باشد.")
        except ValueError as exc:
            raise ValueError(f"فرمت ساب‌نت نامعتبر است: {ha_subnet}") from exc
    if ha_gateway:
        try:
            gw_obj = ipaddress.IPv4Address(ha_gateway)
            if gw_obj.is_loopback or not gw_obj.is_private:
                raise ValueError("گیت‌وی شبکه باید یک IP خصوصی معتبر باشد.")
        except ipaddress.AddressValueError as exc:
            raise ValueError(f"فرمت آی‌پی گیت‌وی نامعتبر است: {ha_gateway}") from exc
    if ha_ip:
        try:
            ip_obj = ipaddress.IPv4Address(ha_ip)
            if ip_obj.is_loopback or not ip_obj.is_private:
                raise ValueError("IP استاتیک کانتینر باید در رنج شبکه خصوصی (RFC1918) باشد.")
        except ipaddress.AddressValueError as exc:
            raise ValueError(f"فرمت آی‌پی نامعتبر است: {ha_ip}") from exc


def ensure_house_ha_config_dir(house: Dict[str, Any]) -> Path:
    house_id = house["house_id"]
    target_dir = BASE_DIR / "docker" / f"ha-{house_id}"
    target_dir.mkdir(parents=True, exist_ok=True)
    cfg_path = target_dir / "configuration.yaml"
    if not cfg_path.exists():
        safe_name = re.sub(r"[\r\n\x00-\x1f\"\\]+", " ", str(house.get("name") or house_id)).strip() or house_id
        cfg_path.write_text(
            _HA_CONFIG_TEMPLATE.format(name=safe_name),
            encoding="utf-8",
        )
    return cfg_path


def add_house(
    *,
    name: str,
    house_id: str,
    ha_port: int,
    ha_ip: str = "",
    floor_number: Optional[int] = None,
    vlan_iface: str = "eth0",
    vlan_id: Optional[int] = None,
    ha_subnet: str = "192.168.1.0/24",
    ha_gateway: str = "192.168.1.1",
    ha_token: str = "",
) -> Dict[str, Any]:
    _ensure_houses_table()
    clean_id = house_id.strip().lower()
    clean_name = name.strip()
    if not clean_name:
        raise ValueError("نام خانه الزامی است.")
    clean_ip = ha_ip.strip()

    with _db_lock:
        conn = get_db_connection()
        try:
            if floor_number is None:
                row = conn.execute("SELECT COALESCE(MAX(floor_number), 0) AS max_f FROM houses").fetchone()
                floor_number = int(row["max_f"]) + 1

            _validate_house_inputs(
                clean_id,
                floor_number,
                int(ha_port),
                clean_ip,
                vlan_iface=vlan_iface.strip() or "eth0",
                ha_subnet=ha_subnet.strip() or "192.168.1.0/24",
                ha_gateway=ha_gateway.strip() or "192.168.1.1",
            )

            conflict = conn.execute(
                "SELECT house_id, floor_number, ha_port FROM houses WHERE house_id = ? OR floor_number = ? OR ha_port = ?",
                (clean_id, floor_number, int(ha_port)),
            ).fetchone()
            if conflict:
                if conflict["house_id"] == clean_id:
                    raise ValueError(f"خانه با شناسه '{clean_id}' قبلاً ثبت شده است.")
                if int(conflict["ha_port"]) == int(ha_port):
                    raise ValueError(f"پورت {ha_port} تکراری است و به خانه '{conflict['house_id']}' اختصاص دارد.")
                raise ValueError(f"شماره طبقه/واحد {floor_number} تکراری است.")

            mdns_host = f"ha-{clean_id}.local"
            disc_token = secrets.token_urlsafe(32)
            with conn:
                conn.execute(
                    """
                    INSERT INTO houses
                    (house_id, name, floor_number, ha_port, ha_ip, ha_subnet, ha_gateway, vlan_iface, vlan_id, ha_token, discovery_token, mdns_host, enabled)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)
                    """,
                    (
                        clean_id,
                        clean_name,
                        int(floor_number),
                        int(ha_port),
                        clean_ip,
                        ha_subnet.strip() or "192.168.1.0/24",
                        ha_gateway.strip() or "192.168.1.1",
                        vlan_iface.strip() or "eth0",
                        vlan_id,
                        ha_token.strip(),
                        disc_token,
                        mdns_host,
                    ),
                )
                # Ensure matching floor exists in floors table for resident/token compatibility
                invite_code = f"FL{floor_number}-{secrets.randbelow(9000) + 1000}"
                conn.execute(
                    "INSERT OR IGNORE INTO floors (floor_number, name, invite_code) VALUES (?, ?, ?)",
                    (int(floor_number), clean_name, invite_code),
                )

            created = get_house_by_id(clean_id, include_secrets=False)
            assert created is not None
            ensure_house_ha_config_dir(created)
            sync_docker_compose_files()
            return created
        finally:
            conn.close()


def update_house(
    house_id: str,
    *,
    name: Optional[str] = None,
    ha_port: Optional[int] = None,
    ha_ip: Optional[str] = None,
    vlan_iface: Optional[str] = None,
    vlan_id: Optional[int] = None,
    ha_token: Optional[str] = None,
    enabled: Optional[bool] = None,
) -> Dict[str, Any]:
    _ensure_houses_table()
    clean_id = house_id.strip().lower()
    with _db_lock:
        conn = get_db_connection()
        try:
            existing = conn.execute("SELECT * FROM houses WHERE house_id = ?", (clean_id,)).fetchone()
            if not existing:
                raise KeyError(clean_id)

            new_name = name.strip() if name is not None and name.strip() else existing["name"]
            new_port = int(ha_port) if ha_port is not None else int(existing["ha_port"])
            new_ip = ha_ip.strip() if ha_ip is not None else existing["ha_ip"]
            new_iface = vlan_iface.strip() if vlan_iface is not None and vlan_iface.strip() else existing["vlan_iface"]
            new_vlan = vlan_id if vlan_id is not None else existing["vlan_id"]
            new_token = ha_token.strip() if ha_token is not None else existing["ha_token"]
            new_enabled = (1 if enabled else 0) if enabled is not None else int(existing["enabled"])

            _validate_house_inputs(
                clean_id,
                int(existing["floor_number"]),
                new_port,
                new_ip,
                vlan_iface=new_iface,
            )

            port_conflict = conn.execute(
                "SELECT house_id FROM houses WHERE ha_port = ? AND house_id != ?",
                (new_port, clean_id),
            ).fetchone()
            if port_conflict:
                raise ValueError(f"پورت {new_port} تکراری است (متعلق به '{port_conflict['house_id']}').")

            with conn:
                conn.execute(
                    """
                    UPDATE houses
                    SET name = ?, ha_port = ?, ha_ip = ?, vlan_iface = ?, vlan_id = ?, ha_token = ?, enabled = ?
                    WHERE house_id = ?
                    """,
                    (new_name, new_port, new_ip, new_iface, new_vlan, new_token, new_enabled, clean_id),
                )
            sync_docker_compose_files()
            updated = get_house_by_id(clean_id, include_secrets=False)
            assert updated is not None
            return updated
        finally:
            conn.close()


def delete_house(house_id: str) -> bool:
    _ensure_houses_table()
    clean_id = house_id.strip().lower()
    with _db_lock:
        conn = get_db_connection()
        try:
            with conn:
                cur = conn.execute("DELETE FROM houses WHERE house_id = ?", (clean_id,))
            if cur.rowcount > 0:
                sync_docker_compose_files()
                return True
            return False
        finally:
            conn.close()


def verify_house_discovery_token(house_id: str, presented_token: str) -> Optional[Dict[str, Any]]:
    """Constant-time verification of per-house discovery/heartbeat token."""
    clean_id = (house_id or "").strip().lower()
    clean_tok = (presented_token or "").strip()
    if not clean_id or not clean_tok:
        return None
    house = get_house_by_id(clean_id, include_secrets=True)
    if not house:
        return None
    expected = str(house.get("discovery_token") or "").strip()
    if not expected or not hmac.compare_digest(clean_tok.encode("utf-8"), expected.encode("utf-8")):
        return None
    return get_house_by_id(clean_id, include_secrets=False)


def record_connection_telemetry(
    *,
    house_id: str,
    username: str,
    route: str,
    duration_ms: Optional[int] = None,
    local_url: str = "",
    interface_name: str = "",
    client_ip: str = "",
    target_url: str = "",
    vpn_active: Optional[bool] = None,
    bound_to_wifi: Optional[bool] = None,
    stage: str = "",
    error_detail: str = "",
    success: bool = True,
) -> None:
    _ensure_houses_table()
    now = time.time()
    clean_id = (house_id or "").strip().lower()
    clean_route = (route or "").strip().lower() or "unknown"
    vpn_int = None if vpn_active is None else (1 if vpn_active else 0)
    bound_int = None if bound_to_wifi is None else (1 if bound_to_wifi else 0)
    success_int = 1 if success else 0
    with _db_lock:
        conn = get_db_connection()
        try:
            with conn:
                if success:
                    conn.execute(
                        """
                        UPDATE houses
                        SET last_connect_route = ?, last_connect_ms = ?, local_url = CASE WHEN ? != '' THEN ? ELSE local_url END
                        WHERE house_id = ?
                        """,
                        (clean_route, duration_ms, local_url, local_url, clean_id),
                    )
                conn.execute(
                    """
                    INSERT INTO connection_events (
                        house_id, username, route, duration_ms, local_url,
                        interface_name, client_ip, target_url, vpn_active,
                        bound_to_wifi, stage, error_detail, success, created_at
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        clean_id,
                        username,
                        clean_route,
                        duration_ms,
                        local_url,
                        (interface_name or "")[:64],
                        (client_ip or "")[:64],
                        (target_url or local_url or "")[:256],
                        vpn_int,
                        bound_int,
                        (stage or "")[:48],
                        (error_detail or "")[:400],
                        success_int,
                        now,
                    ),
                )
        finally:
            conn.close()


def record_house_heartbeat(
    house_id: str,
    local_url: str,
    *,
    route: Optional[str] = None,
    latency_ms: Optional[int] = None,
) -> None:
    _ensure_houses_table()
    now = time.time()
    with _db_lock:
        conn = get_db_connection()
        try:
            with conn:
                if route is not None:
                    conn.execute(
                        """
                        UPDATE houses
                        SET local_url = ?, last_heartbeat_at = ?, last_connect_route = ?, last_connect_ms = ?
                        WHERE house_id = ?
                        """,
                        (local_url, now, route, latency_ms, house_id.strip().lower()),
                    )
                else:
                    conn.execute(
                        "UPDATE houses SET local_url = ?, last_heartbeat_at = ? WHERE house_id = ?",
                        (local_url, now, house_id.strip().lower()),
                    )
        finally:
            conn.close()


def generate_bridge_compose_yaml(houses: List[Dict[str, Any]]) -> str:
    lines = ["services:"]
    for h in houses:
        if not h.get("enabled", True):
            continue
        hid = h["house_id"]
        port = h["ha_port"]
        lines.extend(
            [
                f"  ha-{hid}:",
                "    image: ghcr.io/home-assistant/home-assistant:stable",
                f"    container_name: ava-ha-{hid}",
                "    restart: unless-stopped",
                "    ports:",
                f'      - "127.0.0.1:{port}:8123"',
                "    volumes:",
                f"      - ./ha-{hid}:/config",
                "    environment:",
                "      - TZ=Asia/Tehran",
                f"      - AVA_HOUSE_ID={hid}",
                "",
            ]
        )
    return "\n".join(lines).rstrip() + "\n"


def generate_macvlan_compose_yaml(houses: List[Dict[str, Any]]) -> str:
    lines = ["services:"]
    net_blocks = ["", "networks:"]
    for h in houses:
        if not h.get("enabled", True):
            continue
        hid = h["house_id"]
        ip = h.get("ha_ip") or f"192.168.1.{240 + int(h['floor_number'])}"
        subnet = h.get("ha_subnet") or "192.168.1.0/24"
        gateway = h.get("ha_gateway") or "192.168.1.1"
        parent_iface = h.get("vlan_iface") or "eth0"
        net_name = f"net_{hid}"

        lines.extend(
            [
                f"  ha-{hid}:",
                "    image: ghcr.io/home-assistant/home-assistant:stable",
                f"    container_name: ava-ha-{hid}",
                "    restart: unless-stopped",
                f"    hostname: ha-{hid}",
                "    networks:",
                f"      {net_name}:",
                f"        ipv4_address: {ip}",
                "    volumes:",
                f"      - ./ha-{hid}:/config",
                "    environment:",
                "      - TZ=Asia/Tehran",
                f"      - AVA_HOUSE_ID={hid}",
                "",
            ]
        )
        net_blocks.extend(
            [
                f"  {net_name}:",
                "    driver: macvlan",
                "    driver_opts:",
                f"      parent: {parent_iface}",
                "    ipam:",
                "      config:",
                f"        - subnet: {subnet}",
                f"          gateway: {gateway}",
            ]
        )
    return "\n".join(lines + net_blocks).rstrip() + "\n"


def sync_docker_compose_files() -> None:
    """Writes both Windows/Bridge docker-compose.yml and Linux/macvlan docker-compose.macvlan.yml."""
    houses = list_houses(include_secrets=False)
    docker_dir = BASE_DIR / "docker"
    docker_dir.mkdir(parents=True, exist_ok=True)
    (docker_dir / "docker-compose.yml").write_text(generate_bridge_compose_yaml(houses), encoding="utf-8")
    (docker_dir / "docker-compose.macvlan.yml").write_text(generate_macvlan_compose_yaml(houses), encoding="utf-8")
