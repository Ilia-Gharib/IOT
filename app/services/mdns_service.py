import logging
import os
import socket
import threading
from typing import Any, Dict, List, Optional

try:
    from zeroconf import IPVersion, ServiceInfo, Zeroconf
except ImportError:  # pragma: no cover
    IPVersion = None  # type: ignore
    ServiceInfo = None  # type: ignore
    Zeroconf = None  # type: ignore

try:
    from app.config import (
        detect_active_lan_ips,
        detect_primary_lan_ip,
        get_gateway_house_id,
        get_network_mode,
        is_mdns_enabled,
    )
    from app.houses import list_houses
except ImportError:
    from config import (  # type: ignore
        detect_active_lan_ips,
        detect_primary_lan_ip,
        get_gateway_house_id,
        get_network_mode,
        is_mdns_enabled,
    )
    from houses import list_houses  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.mDNS")


class MDNSAdvertiser:
    """Publishes ava-gateway.local and ha-<house_id>.local mDNS records on the LAN."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._zc: Optional[Any] = None
        self._infos: List[Any] = []
        self._active = False
        self._registered_hosts: List[str] = []
        self._active_ips: List[str] = []

    @property
    def is_active(self) -> bool:
        return self._active

    @property
    def registered_hosts(self) -> List[str]:
        return list(self._registered_hosts)

    @property
    def active_ips(self) -> List[str]:
        return list(self._active_ips)

    def start(self) -> None:
        if not is_mdns_enabled():
            logger.info("mDNS advertiser disabled via MDNS_ENABLED=false.")
            return
        if Zeroconf is None or ServiceInfo is None:
            logger.warning("zeroconf package not installed; skipping mDNS registration.")
            return

        with self._lock:
            self._stop_locked()
            try:
                active_ips = detect_active_lan_ips()
                lan_ip = active_ips[0] if active_ips else detect_primary_lan_ip()
                if not active_ips or lan_ip == "127.0.0.1":
                    logger.warning("No active physical LAN IPv4 detected for mDNS; binding default IPv4.")
                    self._zc = Zeroconf(ip_version=IPVersion.V4Only)
                    addr_bytes_list = [socket.inet_aton("127.0.0.1")]
                    self._active_ips = []
                else:
                    self._zc = Zeroconf(interfaces=active_ips, ip_version=IPVersion.V4Only)
                    addr_bytes_list = [socket.inet_aton(ip) for ip in active_ips]
                    self._active_ips = list(active_ips)

                port = int(os.getenv("PORT", "8000"))
                net_mode = get_network_mode()
                gw_house_id = get_gateway_house_id()
                houses = list_houses(include_secrets=False, only_enabled=True)

                infos_to_register: List[Any] = []
                hosts: List[str] = []

                # 1) Main gateway mDNS service: ava-gateway.local
                gw_info = ServiceInfo(
                    "_ava-gateway._tcp.local.",
                    f"AVA Gateway ({gw_house_id})._ava-gateway._tcp.local.",
                    addresses=addr_bytes_list,
                    port=port,
                    properties={
                        b"id": gw_house_id.encode("utf-8"),
                        b"type": b"ava-gateway",
                        b"network_mode": net_mode.encode("utf-8"),
                        b"path": b"/api/discover",
                    },
                    server="ava-gateway.local.",
                )
                infos_to_register.append(gw_info)
                hosts.append("ava-gateway.local")

                # 2) Per-house mDNS records: ha-<house_id>.local
                for house in houses:
                    hid = str(house["house_id"])
                    mdns_host = str(house.get("mdns_host") or f"ha-{hid}.local").rstrip(".")
                    if net_mode == "macvlan" and house.get("ha_ip"):
                        try:
                            house_addrs = [socket.inet_aton(str(house["ha_ip"]))]
                        except OSError:
                            house_addrs = addr_bytes_list
                    else:
                        house_addrs = addr_bytes_list

                    house_svc = ServiceInfo(
                        "_ava-gateway._tcp.local.",
                        f"AVA House {hid}._ava-gateway._tcp.local.",
                        addresses=house_addrs,
                        port=port,
                        properties={
                            b"id": hid.encode("utf-8"),
                            b"house_id": hid.encode("utf-8"),
                            b"type": b"ava-gateway",
                            b"ha_port": str(house.get("ha_port", 8123)).encode("utf-8"),
                            b"network_mode": net_mode.encode("utf-8"),
                        },
                        server=f"{mdns_host}.",
                    )
                    infos_to_register.append(house_svc)
                    hosts.append(mdns_host)

                for info in infos_to_register:
                    try:
                        self._zc.register_service(info, allow_name_change=True)
                        self._infos.append(info)
                    except Exception as reg_exc:
                        logger.warning(f"mDNS service registration failed for {info.name}: {reg_exc}")

                self._registered_hosts = hosts
                self._active = bool(self._infos)
                logger.info(f"mDNS advertiser active on {active_ips or [lan_ip]}:{port} -> {hosts}")
            except Exception as exc:
                logger.warning(f"Failed starting mDNS advertiser: {exc}")
                self._stop_locked()

    def refresh(self) -> None:
        self.start()

    def _stop_locked(self) -> None:
        if self._zc is not None:
            for info in self._infos:
                try:
                    self._zc.unregister_service(info)
                except Exception:
                    pass
            try:
                self._zc.close()
            except Exception:
                pass
        self._zc = None
        self._infos = []
        self._active = False
        self._registered_hosts = []
        self._active_ips = []

    def stop(self) -> None:
        with self._lock:
            self._stop_locked()


mdns_advertiser = MDNSAdvertiser()
