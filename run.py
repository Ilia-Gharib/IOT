import base64
import json
import os
import re
import socket
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path

from dotenv import load_dotenv
import uvicorn

# Ensure the project root is at the head of sys.path
BASE_DIR = Path(__file__).resolve().parent
if str(BASE_DIR) not in sys.path:
    sys.path.insert(0, str(BASE_DIR))

# Load .env variables before reading host and port
load_dotenv(BASE_DIR / ".env")


def is_hotspot_ip_active() -> bool:
    """Checks if 192.168.137.1 is active on any local interface."""
    try:
        host = socket.gethostname()
        for info in socket.getaddrinfo(host, None, socket.AF_INET):
            if info[4][0] == "192.168.137.1":
                return True
    except Exception:
        pass
    return False


def ensure_offline_hotspot() -> None:
    """Verifies Loopback Adapter (10.254.254.1), locks registry to 192.168.137.1, and starts Windows Mobile Hotspot."""
    if sys.platform != "win32":
        return

    if is_hotspot_ip_active():
        print("[HOTSPOT] [✓] Ava-IoT Offline Hotspot already active on http://192.168.137.1:8000", flush=True)
        return

    script_path = BASE_DIR / "scripts" / "start_offline_hotspot.ps1"
    if not script_path.exists():
        return

    try:
        print("[HOTSPOT] Initializing Ava-IoT Offline Hotspot & locking IP 192.168.137.1...", flush=True)
        cmd = [
            "powershell.exe",
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(script_path),
        ]
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=45)
        for line in result.stdout.splitlines():
            line_str = line.strip()
            if line_str:
                print(line_str)
        if result.returncode != 0 and result.stderr:
            print(f"[HOTSPOT] Notice: {result.stderr.strip()}")

        # Verify whether 192.168.137.1 is bound
        if is_hotspot_ip_active():
            print("[HOTSPOT] [✓] Ava-IoT Offline Hotspot verified active on http://192.168.137.1:8000", flush=True)
        else:
            for _ in range(5):
                time.sleep(1.0)
                if is_hotspot_ip_active():
                    print("[HOTSPOT] [✓] Ava-IoT Offline Hotspot bound to http://192.168.137.1:8000", flush=True)
                    break
    except Exception as exc:
        print(f"[HOTSPOT] Notice during mobile hotspot trigger: {exc}")


class CloudflareTunnelSupervisor:
    """Supervises Cloudflare Tunnel with persistent HTTP/2 protocol and auto-reconnect."""

    def __init__(self, port: int = 8000, target_host: str = "127.0.0.1") -> None:
        self.port = port
        self.target_host = target_host
        self.target_url = f"http://{target_host}:{port}"
        self.token = os.getenv("CLOUDFLARE_TUNNEL_TOKEN", "").strip()
        self.public_url = os.getenv("CLOUDFLARE_PUBLIC_URL", "").strip().rstrip("/")
        self.discovery_url = os.getenv("AVA_DISCOVERY_URL", "").strip()
        self.discovery_key = os.getenv("AVA_DISCOVERY_KEY", "").strip()
        self.url_file = BASE_DIR / "scripts" / "tunnel_url.txt"
        self.log_file = BASE_DIR / "scripts" / "cloudflared.log"
        self._stop_event = threading.Event()
        self._process: subprocess.Popen | None = None
        self._thread: threading.Thread | None = None
        self._heartbeat_thread: threading.Thread | None = None
        self.current_url: str | None = None
        self._synced_url: str | None = None
        self._sync_lock = threading.Lock()

    def start(self) -> None:
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._run_loop, name="CloudflareSupervisor", daemon=True)
        self._thread.start()
        self._heartbeat_thread = threading.Thread(target=self._heartbeat_loop, name="CloudflareHeartbeat", daemon=True)
        self._heartbeat_thread.start()

    def _heartbeat_loop(self) -> None:
        """Sends periodic lightweight health checks every 20s and recycles tunnel on HTTP 530/404."""
        if self._stop_event.wait(timeout=10.0):
            return

        direct_opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        while not self._stop_event.is_set():
            try:
                req = urllib.request.Request(
                    f"{self.target_url}/health",
                    headers={"User-Agent": "CloudflareTunnelHeartbeat/1.0"},
                )
                with direct_opener.open(req, timeout=3.0) as resp:
                    pass
            except Exception:
                pass

            # Check public Cloudflare edge for HTTP 530/404/502 (only recycle on explicit HTTP edge errors)
            if self.current_url and self._process and self._process.poll() is None:
                import urllib.error

                pub_health = f"{self.current_url}/api/health"
                for opener in (direct_opener, urllib.request.build_opener()):
                    try:
                        req = urllib.request.Request(
                            pub_health,
                            headers={"User-Agent": "CloudflareEdgeWatchdog/1.0"},
                        )
                        with opener.open(req, timeout=4.0) as resp:
                            if resp.status == 200:
                                break
                    except urllib.error.HTTPError as http_err:
                        if http_err.code in (530, 502, 503, 404):
                            print(
                                f"[TUNNEL] [!] Public edge returned HTTP {http_err.code}; recycling tunnel immediately...",
                                flush=True,
                            )
                            try:
                                self._process.terminate()
                            except Exception:
                                pass
                        break
                    except Exception:
                        continue

            if self._stop_event.wait(timeout=20.0):
                break

    def stop(self) -> None:
        self._stop_event.set()
        if self._process:
            try:
                self._process.terminate()
                self._process.wait(timeout=3)
            except Exception:
                try:
                    self._process.kill()
                except Exception:
                    pass

    def _find_cloudflared(self) -> str:
        candidates = [
            "cloudflared",
            r"C:\Program Files (x86)\cloudflared\cloudflared.exe",
            r"C:\Program Files\cloudflared\cloudflared.exe",
            os.path.expandvars(r"%LOCALAPPDATA%\Microsoft\WinGet\Packages\Cloudflare.cloudflared_Microsoft.Winget.Source_8wekyb3d8bbwe\cloudflared.exe"),
        ]
        for candidate in candidates:
            if candidate != "cloudflared" and not Path(candidate).exists():
                continue
            try:
                out = subprocess.run(
                    [candidate, "--version"],
                    capture_output=True,
                    text=True,
                    timeout=4,
                )
                if out.returncode == 0:
                    return candidate
            except Exception:
                continue
        return "cloudflared"

    def _check_local_health(self) -> bool:
        """Quickly checks if local backend server is responding (HTTP 200)."""
        health_url = f"{self.target_url}/health"
        try:
            req = urllib.request.Request(health_url, headers={"User-Agent": "TunnelSupervisor"})
            with urllib.request.urlopen(req, timeout=2.0) as resp:
                return resp.status == 200
        except Exception:
            return False

    def _wait_for_backend_health(self, timeout: float = 90.0) -> bool:
        health_url = f"{self.target_url}/health"
        print(f"[TUNNEL] Waiting for backend server to become healthy ({health_url})...", flush=True)
        start = time.time()
        while not self._stop_event.is_set():
            if self._check_local_health():
                print(f"[TUNNEL] Backend server is healthy (HTTP 200). Initializing Cloudflare Tunnel...", flush=True)
                return True
            if time.time() - start > timeout:
                print(f"[TUNNEL] Warning: Backend server health check timed out after {timeout}s.", flush=True)
                return False
            if self._stop_event.wait(timeout=1.0):
                return False
        return False

    def _print_banner(self, url: str) -> None:
        banner = f"""
======================================================================
  [CLOUDFLARE TUNNEL LIVE] Protocol: HTTP/2
  Public URL : {url}
  Local Target: {self.target_url}
  Status     : Operational & Connected
  Saved To   : {self.url_file}
======================================================================
"""
        print(banner, flush=True)

    def _verify_public_health(self, url: str, max_attempts: int = 3, delay: float = 2.0) -> bool:
        """Optionally checks public health endpoint of the active Cloudflare tunnel without blocking."""
        health_url = f"{url}/health"
        print(f"[TUNNEL] (Optional) Checking public tunnel reachability ({health_url})...", flush=True)
        for attempt in range(1, max_attempts + 1):
            if self._stop_event.is_set():
                return False
            try:
                req = urllib.request.Request(
                    health_url,
                    headers={"User-Agent": "CloudflareHealthCheck/1.0"},
                )
                with urllib.request.urlopen(req, timeout=3.0) as resp:
                    if resp.status == 200:
                        print(f"[TUNNEL] [✓] Public tunnel endpoint verified healthy (HTTP 200) on attempt {attempt}.", flush=True)
                        return True
            except Exception:
                pass
            if self._stop_event.wait(timeout=delay):
                return False
        print(f"[TUNNEL] [i] Notice: Public health check at {health_url} did not respond directly. This is expected on domestic networks in Iran due to trycloudflare.com filtering; Discovery Gateway registration remains active and valid.", flush=True)
        return False

    def _sync_to_discovery(self, url: str) -> bool:
        """Sends POST request with X-AVA-Key to AVA_DISCOVERY_URL (proxy-resilient with retries)."""
        disc_url = os.getenv("AVA_DISCOVERY_URL", "").strip() or self.discovery_url
        disc_key = os.getenv("AVA_DISCOVERY_KEY", "").strip() or self.discovery_key

        if not disc_url or not disc_key:
            print("[TUNNEL] Notice: AVA_DISCOVERY_URL or AVA_DISCOVERY_KEY not set. Skipping discovery sync.", flush=True)
            return False

        print(f"[TUNNEL] Syncing active tunnel URL ({url}) to Discovery Gateway ({disc_url})...", flush=True)
        openers = [
            ("direct", urllib.request.build_opener(urllib.request.ProxyHandler({}))),
            ("default", urllib.request.build_opener()),
        ]
        for attempt in range(1, 6):
            payload = json.dumps({"url": url}).encode("utf-8")
            for mode_name, opener in openers:
                try:
                    req = urllib.request.Request(
                        disc_url,
                        data=payload,
                        headers={
                            "Content-Type": "application/json",
                            "X-AVA-Key": disc_key,
                            "User-Agent": "AvaDiscoveryClient/1.0",
                        },
                        method="POST",
                    )
                    with opener.open(req, timeout=10.0) as resp:
                        resp_data = resp.read().decode("utf-8")
                        if resp.status == 200:
                            print(
                                f"[TUNNEL] [✓] Registered on Discovery Gateway ({mode_name}, attempt {attempt}): {resp_data.strip()}",
                                flush=True,
                            )
                            return True
                        print(f"[TUNNEL] [!] Discovery Gateway ({mode_name}) HTTP {resp.status}: {resp_data.strip()}", flush=True)
                except Exception as exc:
                    print(f"[TUNNEL] [!] Attempt {attempt}/5 ({mode_name}) - Discovery sync error: {exc}", flush=True)
            if self._stop_event.wait(timeout=2.0):
                return False
        return False

    def _trigger_discovery_sync(self, reason: str = "") -> None:
        """Immediately triggers Discovery sync without blocking on public health checks."""
        if not self.current_url:
            return

        with self._sync_lock:
            if self._synced_url == self.current_url:
                return
            self._synced_url = self.current_url

        def _do_sync(url: str, sync_reason: str) -> None:
            if sync_reason:
                print(f"[TUNNEL] Triggering Discovery sync ({sync_reason})...", flush=True)
            # 1. Immediate sync to Discovery Gateway
            self._sync_to_discovery(url)
            # 2. Non-blocking optional public health check
            self._verify_public_health(url)

        threading.Thread(
            target=_do_sync,
            args=(self.current_url, reason),
            name="DiscoverySyncWorker",
            daemon=True,
        ).start()

    def _run_loop(self) -> None:
        cf_bin = self._find_cloudflared()
        self.url_file.parent.mkdir(parents=True, exist_ok=True)

        url_regex = re.compile(r"https://(?!api\.)[a-zA-Z0-9-]+\.trycloudflare\.com")

        # 1. Wait for backend server to become healthy
        if not self._wait_for_backend_health(timeout=90.0):
            if self._stop_event.is_set():
                return
            print("[TUNNEL] Backend did not report healthy. Tunnel startup aborted.", flush=True)
            return

        while not self._stop_event.is_set():
            token = os.getenv("CLOUDFLARE_TUNNEL_TOKEN", "").strip()
            public_url = os.getenv("CLOUDFLARE_PUBLIC_URL", "").strip().rstrip("/") or self.public_url
            proc_env = os.environ.copy()

            if token and len(token) > 10 and not token.startswith("#"):
                proc_env["TUNNEL_TOKEN"] = token
                cmd = [
                    cf_bin,
                    "tunnel",
                    "--no-autoupdate",
                    "--edge-ip-version",
                    "4",
                    "--protocol",
                    "http2",
                    "run",
                ]
                if public_url.startswith("https://"):
                    self.current_url = public_url
                    try:
                        self.url_file.write_text(self.current_url, encoding="utf-8")
                    except Exception:
                        pass
            else:
                proc_env.pop("TUNNEL_TOKEN", None)
                cmd = [
                    cf_bin,
                    "tunnel",
                    "--no-autoupdate",
                    "--edge-ip-version",
                    "4",
                    "--protocol",
                    "http2",
                    "--url",
                    self.target_url,
                ]

            try:
                print(f"[TUNNEL] Launching Cloudflare Tunnel process ({cf_bin}) -> {self.target_url}...", flush=True)
                self._process = subprocess.Popen(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    env=proc_env,
                    text=True,
                    bufsize=1,
                )

                found_url = bool(token and not token.startswith("#"))
                recent_lines: list[str] = []
                assert self._process.stdout is not None
                for raw_line in iter(self._process.stdout.readline, ""):
                    if self._stop_event.is_set():
                        break
                    line = raw_line.strip()
                    if not line:
                        continue
                    recent_lines.append(line)
                    if len(recent_lines) > 25:
                        recent_lines.pop(0)

                    match = url_regex.search(line)
                    if match and not found_url:
                        self.current_url = match.group(0)
                        found_url = True
                        try:
                            self.url_file.write_text(self.current_url, encoding="utf-8")
                        except Exception:
                            pass
                        self._print_banner(self.current_url)

                        # Immediately trigger discovery sync if local health is confirmed
                        if self._check_local_health():
                            self._trigger_discovery_sync("Local health confirmed")

                    # Print critical registration, connection or error lines
                    line_lower = line.lower()
                    if any(k in line_lower for k in ("registered tunnel connection", "registered connection", "error", "failed", "status 429", "warning", "fatal")):
                        print(f"[TUNNEL:cloudflared] {line}", flush=True)

                    # Trigger sync as soon as cloudflared registers tunnel connection
                    if ("registered tunnel connection" in line_lower or "registered connection" in line_lower) and self.current_url:
                        self._trigger_discovery_sync("Registered tunnel connection confirmed")

                    # Auto-recover if Cloudflare edge expires the session or returns 530/429
                    if (
                        "unauthorized: tunnel not found" in line_lower
                        or "register tunnel error" in line_lower
                        or "control stream encountered an error" in line_lower
                        or ("530" in line_lower and "error" in line_lower)
                    ):
                        print("[TUNNEL] Detected dead/530 Quick Tunnel on Cloudflare edge. Recycling cloudflared...", flush=True)
                        with self._sync_lock:
                            self._synced_url = None
                        try:
                            self._process.terminate()
                        except Exception:
                            pass
                        break

                self._process.wait()
                exit_code = self._process.returncode
                if self._stop_event.is_set():
                    break

                print(f"[TUNNEL] Warning: cloudflared process terminated with exit code {exit_code}.", flush=True)
                if exit_code != 0 and recent_lines:
                    print("[TUNNEL] Details from cloudflared output / stderr:", flush=True)
                    for diag in recent_lines[-8:]:
                        print(f"  | {diag}", flush=True)

                is_rate_limited = any("429" in l or "tunnelstore request failed" in l.lower() for l in recent_lines)
                wait_sec = 20 if is_rate_limited else 5
                print(f"[TUNNEL] Re-establishing tunnel in {wait_sec}s...", flush=True)
                if self._stop_event.wait(timeout=wait_sec):
                    break
            except Exception as exc:
                if self._stop_event.is_set():
                    break
                print(f"[TUNNEL] Error during tunnel execution: {exc}. Retrying in 5s...", flush=True)
                if self._stop_event.wait(timeout=5):
                    break


def create_dual_stack_socket(host: str, port: int) -> socket.socket:
    """Creates a dual-stack socket that accepts both IPv4 and IPv6 connections on Windows."""
    if host in ("::", "::0", ""):
        sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        except OSError:
            pass
        sock.bind((host or "::", port))
        sock.set_inheritable(True)
        return sock

    config = uvicorn.Config("app.main:app", host=host, port=port)
    return config.bind_socket()


def main() -> None:
    # 1. Ensure Offline Loopback & Start Windows Mobile Hotspot
    ensure_offline_hotspot()

    # 2. Host & Port Configuration
    host = os.getenv("HOST", "0.0.0.0").strip() or "0.0.0.0"
    port = int(os.getenv("PORT", "8000"))

    # 3. Start Cloudflare Tunnel Supervisor with HTTP/2 protocol
    tunnel_supervisor = CloudflareTunnelSupervisor(port=port, target_host="127.0.0.1")
    tunnel_supervisor.start()

    # 4. Run Uvicorn Server
    reload_env = os.getenv("UVICORN_RELOAD", "").strip().lower()
    reload = reload_env == "true" if reload_env else False

    try:
        if reload:
            uvicorn.run("app.main:app", host=host, port=port, reload=True)
        else:
            server_socket = create_dual_stack_socket(host, port)
            config = uvicorn.Config("app.main:app")
            server = uvicorn.Server(config)
            server.run(sockets=[server_socket])
    finally:
        tunnel_supervisor.stop()


if __name__ == "__main__":
    main()
