import ipaddress
import json
import os
import socket
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import urlparse

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent.parent
load_dotenv(BASE_DIR / ".env")

DEFAULT_GEMINI_PROXY_URL = "http://127.0.0.1:10808"
DEFAULT_NO_PROXY = "127.0.0.1,localhost,::1,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12"
_DISABLED_PROXY_VALUES = {"none", "off", "false", "direct", "0"}
VALID_NETWORK_MODES = ("bridge", "macvlan")
VALID_NETWORK_PREFERENCES = ("auto", "wifi_only", "lan_only", "both")
NETWORK_CONFIG_PATH = BASE_DIR / "config" / "network_config.json"


def load_network_config_file() -> Dict[str, Any]:
    defaults: Dict[str, Any] = {
        "wifi_adapter": "Wi-Fi",
        "ethernet_adapter": "Ethernet",
        "wifi_static_ip": "192.168.1.230",
        "ethernet_static_ip": "192.168.1.231",
        "prefix_length": 24,
        "fallback_gateway": "192.168.1.1",
        "fallback_dns": ["192.168.1.1", "1.1.1.1"],
        "verify_timeout_seconds": 30,
        "network_mode": "auto",
        "set_private_profile": True,
        "start_cloudflare_tunnel": True,
        "server_port": 8000,
    }
    if NETWORK_CONFIG_PATH.exists():
        try:
            loaded = json.loads(NETWORK_CONFIG_PATH.read_text(encoding="utf-8-sig"))
            if isinstance(loaded, dict):
                defaults.update(loaded)
        except Exception:
            pass
    return defaults


def save_network_config_file(updates: Dict[str, Any]) -> Dict[str, Any]:
    cfg = load_network_config_file()
    cfg.update(updates)
    NETWORK_CONFIG_PATH.parent.mkdir(parents=True, exist_ok=True)
    NETWORK_CONFIG_PATH.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")
    return cfg


def get_network_preference() -> str:
    env_pref = os.getenv("AVA_NETWORK_PREFERENCE", "").strip().lower()
    if env_pref in VALID_NETWORK_PREFERENCES:
        return env_pref
    cfg_pref = str(load_network_config_file().get("network_mode") or "auto").strip().lower()
    return cfg_pref if cfg_pref in VALID_NETWORK_PREFERENCES else "auto"


def set_network_preference(pref: str) -> str:
    clean = (pref or "auto").strip().lower()
    if clean not in VALID_NETWORK_PREFERENCES:
        clean = "auto"
    os.environ["AVA_NETWORK_PREFERENCE"] = clean
    save_network_config_file({"network_mode": clean})
    return clean


def get_network_mode() -> str:
    raw = os.getenv("NETWORK_MODE", "bridge").strip().lower()
    return raw if raw in VALID_NETWORK_MODES else "bridge"


def get_gateway_house_id() -> str:
    return os.getenv("GATEWAY_HOUSE_ID", "floor1").strip() or "floor1"


def get_heartbeat_interval_seconds() -> int:
    raw = os.getenv("HEARTBEAT_INTERVAL_SECONDS", "120").strip()
    try:
        val = int(raw)
        return max(15, min(3600, val))
    except ValueError:
        return 120


def is_mdns_enabled() -> bool:
    return os.getenv("MDNS_ENABLED", "true").strip().lower() not in {"false", "0", "no", "off"}


_VIRTUAL_IFACE_MARKERS = (
    "windscribe",
    "arman",
    "wireguard",
    "wintun",
    "vethernet",
    "wsl",
    "loopback",
    "vmware",
    "virtualbox",
    "zerotier",
    "tailscale",
    "tun",
    "tap",
    "docker",
    "br-",
    "hyper-v",
    "bluetooth",
)
_PREFERRED_LAN_MARKERS = ("ethernet", "wi-fi", "wifi", "wlan", "enp", "eth", "ens", "eno")
_TUN_VPN_MARKERS = (
    "arman",
    "wintun",
    "wireguard",
    "windscribe",
    "sing-box",
    "clash",
    "tun",
    "tap",
    "openvpn",
    "tailscale",
    "zerotier",
)


def _classify_lan_iface(iface_lower: str) -> str:
    if any(m in iface_lower for m in ("wi-fi", "wifi", "wlan")):
        return "wifi"
    if any(m in iface_lower for m in ("ethernet", "eth", "enp", "ens", "eno")):
        return "ethernet"
    return "other"


def get_lan_adapters_snapshot() -> List[Dict[str, Any]]:
    """Returns physical Wi-Fi/Ethernet adapters and virtual VPN adapters with live status and IPs."""
    result: List[Dict[str, Any]] = []
    try:
        import psutil

        stats = psutil.net_if_stats()
        active_ips = detect_active_lan_ips()
        primary_ip = active_ips[0] if active_ips else ""
        for iface, addrs in psutil.net_if_addrs().items():
            iface_lower = iface.lower()
            is_tun = any(m in iface_lower for m in _TUN_VPN_MARKERS)
            is_virtual = any(m in iface_lower for m in _VIRTUAL_IFACE_MARKERS)
            if is_virtual and not is_tun:
                continue
            st = stats.get(iface)
            is_up = bool(st.isup) if st is not None else False
            v4_ips: List[str] = []
            mac = ""
            for addr in addrs:
                if addr.family == socket.AF_INET:
                    v4_ips.append(addr.address)
                elif getattr(psutil, "AF_LINK", None) is not None and addr.family == psutil.AF_LINK:
                    mac = addr.address or ""
            if not v4_ips and is_virtual:
                continue
            kind = "vpn" if is_tun else _classify_lan_iface(iface_lower)
            if kind == "other" and not v4_ips:
                continue
            result.append(
                {
                    "name": iface,
                    "kind": kind,
                    "is_up": is_up,
                    "status": "Up" if is_up else "Disconnected",
                    "ips": v4_ips,
                    "primary": bool(primary_ip and primary_ip in v4_ips and is_up),
                    "speed_mbps": int(st.speed) if st is not None else 0,
                    "mac": mac,
                }
            )
    except Exception:
        pass
    return result


def detect_active_lan_ips() -> List[str]:
    """Returns active (isup=True) physical LAN IPv4 addresses ordered by network preference."""
    pref = get_network_preference()
    try:
        import psutil

        stats = psutil.net_if_stats()
        candidates: List[Tuple[int, str]] = []
        for iface, addrs in psutil.net_if_addrs().items():
            iface_lower = iface.lower()
            if any(m in iface_lower for m in _VIRTUAL_IFACE_MARKERS):
                continue
            st = stats.get(iface)
            if st is not None and not st.isup:
                continue
            kind = _classify_lan_iface(iface_lower)
            for addr in addrs:
                if addr.family != socket.AF_INET:
                    continue
                ip = addr.address
                try:
                    ip_obj = ipaddress.IPv4Address(ip)
                except ValueError:
                    continue
                if ip_obj.is_loopback or ip_obj.is_link_local or not ip_obj.is_private:
                    continue
                if ip.startswith(("10.254.", "10.181.", "172.17.", "172.23.", "172.24.", "172.25.", "198.18.", "198.19.")):
                    continue
                score = 0 if any(m in iface_lower for m in _PREFERRED_LAN_MARKERS) else 2
                if pref == "wifi_only":
                    score += 0 if kind == "wifi" else 10
                elif pref == "lan_only":
                    score += 0 if kind == "ethernet" else 10
                if ip.startswith("192.168.137."):
                    score += 3
                candidates.append((score, ip, kind))

        if candidates:
            if pref == "wifi_only":
                only_wifi = [c for c in candidates if c[2] == "wifi"]
                if only_wifi:
                    candidates = only_wifi
            elif pref == "lan_only":
                only_lan = [c for c in candidates if c[2] == "ethernet"]
                if only_lan:
                    candidates = only_lan
            candidates.sort(key=lambda item: item[0])
            ordered: List[str] = []
            for _, ip, _ in candidates:
                if ip not in ordered:
                    ordered.append(ip)
            return ordered
    except Exception:
        pass

    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("192.168.1.1", 80))
            ip = s.getsockname()[0]
            if ip and not ip.startswith("127."):
                return [ip]
    except OSError:
        pass
    return []


def detect_primary_lan_ip() -> str:
    """Returns primary active (UP) physical LAN IPv4 (Ethernet/Wi-Fi), excluding disconnected & VPN/virtual adapters."""
    active_ips = detect_active_lan_ips()
    if active_ips:
        return active_ips[0]
    return "127.0.0.1"


def detect_active_tun_vpn() -> Tuple[bool, str]:
    """Detects whether a system TUN/VPN network adapter is currently UP."""
    try:
        import psutil

        stats = psutil.net_if_stats()
        for iface, addrs in psutil.net_if_addrs().items():
            st = stats.get(iface)
            if st is None or not st.isup:
                continue
            iface_lower = iface.lower()
            has_tun_name = any(m in iface_lower for m in _TUN_VPN_MARKERS)
            has_fake_ip = any(
                addr.family == socket.AF_INET
                and addr.address.startswith(("198.18.", "198.19."))
                for addr in addrs
            )
            if has_tun_name or has_fake_ip:
                return True, iface
    except Exception:
        pass
    return False, ""


def ensure_no_proxy_env() -> str:
    """Ensures loopback and LAN addresses bypass outbound proxies across HTTP/WS libraries."""
    existing = os.getenv("NO_PROXY") or os.getenv("no_proxy") or ""
    merged = []
    seen = set()
    for part in f"{DEFAULT_NO_PROXY},{existing}".split(","):
        cleaned = part.strip()
        if cleaned and cleaned not in seen:
            seen.add(cleaned)
            merged.append(cleaned)
    value = ",".join(merged)
    os.environ["NO_PROXY"] = value
    os.environ["no_proxy"] = value
    return value


def clear_stale_loopback_proxy_env() -> None:
    """Removes process-wide loopback proxy env vars so local/HA traffic stays direct."""
    for key in ("HTTPS_PROXY", "HTTP_PROXY", "https_proxy", "http_proxy", "ALL_PROXY", "all_proxy"):
        val = os.environ.get(key, "")
        if "127.0.0.1" in val or "localhost" in val:
            os.environ.pop(key, None)


def is_tcp_port_open(host: str, port: int, timeout: float = 0.3) -> bool:
    """Checks whether a TCP port is actively listening."""
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


def _read_windows_registry_proxy() -> Optional[str]:
    if os.name != "nt":
        return None
    try:
        import winreg

        with winreg.OpenKey(
            winreg.HKEY_CURRENT_USER,
            r"Software\Microsoft\Windows\CurrentVersion\Internet Settings",
        ) as key:
            enabled, _ = winreg.QueryValueEx(key, "ProxyEnable")
            server, _ = winreg.QueryValueEx(key, "ProxyServer")
            if int(enabled) == 1 and isinstance(server, str) and server.strip():
                return server.strip()
    except Exception:
        return None
    return None


def resolve_gemini_route() -> Tuple[Optional[str], str]:
    """Resolves outbound Gemini route as (proxy_url, route_mode).

    route_mode is one of: 'tun_direct', 'proxy', 'direct'.
    When a system TUN VPN (e.g. Arman VPN TUN) is UP and proxy mode is 'auto'
    (empty or default 127.0.0.1:10808), skips explicit proxy so TUN handles routing
    without double-proxying or loopback proxy conflicts.
    """
    ensure_no_proxy_env()
    tun_active, _tun_name = detect_active_tun_vpn()

    raw_gemini_proxy = os.getenv("GEMINI_PROXY_URL", "").strip()
    if raw_gemini_proxy.lower() in _DISABLED_PROXY_VALUES:
        return None, ("tun_direct" if tun_active else "direct")

    is_auto_mode = (
        not raw_gemini_proxy
        or raw_gemini_proxy.rstrip("/") == DEFAULT_GEMINI_PROXY_URL.rstrip("/")
    )
    if is_auto_mode and tun_active:
        return None, "tun_direct"

    candidate = (
        raw_gemini_proxy
        or (os.getenv("HTTPS_PROXY") or os.getenv("HTTP_PROXY") or "").strip()
        or DEFAULT_GEMINI_PROXY_URL
    )
    if "://" not in candidate:
        candidate = f"http://{candidate}"

    parsed = urlparse(candidate)
    if parsed.hostname in ("127.0.0.1", "localhost") and parsed.port:
        if is_tcp_port_open(parsed.hostname, parsed.port, timeout=0.3):
            return candidate, "proxy"
        # Check Windows registry fallback or Arman VPN local HTTP port if different and open
        reg_proxy = _read_windows_registry_proxy()
        fallback_candidates: List[str] = []
        if reg_proxy:
            fallback_candidates.append(reg_proxy if "://" in reg_proxy else f"http://{reg_proxy}")
        if is_auto_mode:
            fallback_candidates.append("http://127.0.0.1:10810")
        for fb in fallback_candidates:
            fb_parsed = urlparse(fb)
            if (
                fb_parsed.hostname in ("127.0.0.1", "localhost")
                and fb_parsed.port
                and fb_parsed.port != parsed.port
                and is_tcp_port_open(fb_parsed.hostname, fb_parsed.port, timeout=0.3)
            ):
                return fb, "proxy"
        return None, ("tun_direct" if tun_active else "direct")

    return candidate, "proxy"


def resolve_gemini_proxy() -> Optional[str]:
    """Resolves outbound proxy URL for Gemini, returning None when TUN direct or direct applies."""
    proxy_url, _ = resolve_gemini_route()
    return proxy_url
