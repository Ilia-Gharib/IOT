import json
import logging
import os
import threading
import time
import urllib.request
from typing import Any, Dict, Optional

try:
    from app.config import (
        BASE_DIR,
        detect_active_lan_ips,
        detect_primary_lan_ip,
        get_heartbeat_interval_seconds,
        get_network_mode,
    )
    from app.houses import list_houses, record_house_heartbeat
    from app.services.mdns_service import mdns_advertiser
except ImportError:
    from config import (  # type: ignore
        BASE_DIR,
        detect_active_lan_ips,
        detect_primary_lan_ip,
        get_heartbeat_interval_seconds,
        get_network_mode,
    )
    from houses import list_houses, record_house_heartbeat  # type: ignore
    from services.mdns_service import mdns_advertiser  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.Heartbeat")


class HeartbeatManager:
    """Periodically updates local house URLs in SQLite and pushes minimal per-house heartbeats to AVA_DISCOVERY_URL."""

    def __init__(self) -> None:
        self._stop_event = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self._lock = threading.Lock()
        self._last_status: Dict[str, Any] = {
            "last_run_at": None,
            "remote_sync_ok": False,
            "remote_sync_at": None,
            "remote_error": None,
            "lan_ip": None,
            "local_url": None,
        }

    def get_status(self) -> Dict[str, Any]:
        with self._lock:
            return dict(self._last_status)

    def start(self) -> None:
        if self._thread is not None and self._thread.is_alive():
            return
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._loop, name="AvaHeartbeatLoop", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        if self._thread is not None:
            self._thread.join(timeout=2.0)
            self._thread = None

    def _post_minimal_house_heartbeat(
        self,
        *,
        disc_url: str,
        disc_key: str,
        house_id: str,
        house_token: str,
        local_url: str,
        remote_url: str,
        timestamp: float,
    ) -> Optional[str]:
        """Sends ONLY house_id, local_url, and timestamp (never tokens or secrets in body)."""
        payload: Dict[str, Any] = {
            "house_id": house_id,
            "local_url": local_url,
            "timestamp": timestamp,
        }
        if remote_url:
            payload["url"] = remote_url
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")

        headers: Dict[str, str] = {
            "Content-Type": "application/json",
            "X-House-Id": house_id,
            "X-House-Token": house_token,
            "User-Agent": "AvaHeartbeat/1.0",
        }
        if disc_key:
            headers["X-AVA-Key"] = disc_key

        last_err: Optional[str] = None
        for opener in (
            urllib.request.build_opener(urllib.request.ProxyHandler({})),
            urllib.request.build_opener(),
        ):
            try:
                req = urllib.request.Request(
                    disc_url,
                    data=body,
                    headers=headers,
                    method="POST",
                )
                with opener.open(req, timeout=6.0) as resp:
                    if 200 <= resp.status < 300:
                        return None
                    last_err = f"HTTP {resp.status}"
            except Exception as exc:
                last_err = str(exc)
        return last_err

    def run_once(self) -> Dict[str, Any]:
        port = int(os.getenv("PORT", "8000"))
        active_ips = detect_active_lan_ips()
        lan_ip = active_ips[0] if active_ips else detect_primary_lan_ip()
        if active_ips and mdns_advertiser.is_active and set(active_ips) != set(mdns_advertiser.active_ips):
            logger.info(f"Active LAN IPs changed ({mdns_advertiser.active_ips} -> {active_ips}); refreshing mDNS.")
            mdns_advertiser.refresh()
        net_mode = get_network_mode()
        gateway_local_url = f"http://{lan_ip}:{port}" if lan_ip != "127.0.0.1" else "http://192.168.137.1:8000"

        houses = list_houses(include_secrets=True, only_enabled=True)
        now = time.time()

        remote_url = ""
        tunnel_file = BASE_DIR / "scripts" / "tunnel_url.txt"
        if tunnel_file.exists():
            try:
                txt = tunnel_file.read_text(encoding="utf-8").strip()
                if txt.startswith(("http://", "https://")):
                    remote_url = txt
            except Exception:
                pass
        if not remote_url:
            remote_url = os.getenv("CLOUDFLARE_PUBLIC_URL", "").strip()

        disc_url = os.getenv("AVA_DISCOVERY_URL", "").strip()
        disc_key = os.getenv("AVA_DISCOVERY_KEY", "").strip()

        any_remote_ok = False
        last_remote_err: Optional[str] = None

        for h in houses:
            hid = str(h["house_id"])
            house_local = (
                f"http://{h['ha_ip']}:8123"
                if (net_mode == "macvlan" and h.get("ha_ip"))
                else gateway_local_url
            )
            record_house_heartbeat(hid, house_local)

            if disc_url and (disc_key or h.get("discovery_token")):
                err = self._post_minimal_house_heartbeat(
                    disc_url=disc_url,
                    disc_key=disc_key,
                    house_id=hid,
                    house_token=str(h.get("discovery_token") or ""),
                    local_url=house_local,
                    remote_url=remote_url,
                    timestamp=now,
                )
                if err is None:
                    any_remote_ok = True
                else:
                    last_remote_err = err

        with self._lock:
            self._last_status = {
                "last_run_at": now,
                "remote_sync_ok": any_remote_ok,
                "remote_sync_at": now if any_remote_ok else self._last_status.get("remote_sync_at"),
                "remote_error": None if any_remote_ok else last_remote_err,
                "lan_ip": lan_ip,
                "local_url": gateway_local_url,
                "house_count": len(houses),
            }
            return dict(self._last_status)

    def _loop(self) -> None:
        last_ips: List[str] = []
        next_full_run = 0.0
        while not self._stop_event.is_set():
            try:
                now = time.monotonic()
                cur_ips = detect_active_lan_ips()
                ips_changed = cur_ips != last_ips
                if ips_changed or now >= next_full_run:
                    if last_ips and ips_changed:
                        logger.info(f"Network interface change detected ({last_ips} -> {cur_ips}); updating discovery & mDNS.")
                    self.run_once()
                    last_ips = list(cur_ips)
                    next_full_run = now + float(get_heartbeat_interval_seconds())
            except Exception as exc:
                logger.debug(f"Heartbeat loop error: {exc}")
            if self._stop_event.wait(timeout=5.0):
                break


heartbeat_manager = HeartbeatManager()
