"""Guarded web browser tool for Gemini Live when a page must be opened/read beyond Google Search."""

from __future__ import annotations

import asyncio
import html
import ipaddress
import logging
import os
import re
import socket
import subprocess
from pathlib import Path
from typing import Any, Dict, Optional, Tuple
from urllib.parse import urlparse

import httpx

try:
    from app.config import resolve_gemini_proxy
except ImportError:
    from config import resolve_gemini_proxy  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.BrowserTool")

_CHROME_CANDIDATES = [
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
]

_MAX_EXTRACT_CHARS = 3500


def _find_local_browser_binary() -> Optional[str]:
    custom = os.getenv("AVA_BROWSER_PATH", "").strip()
    if custom and Path(custom).exists():
        return custom
    for candidate in _CHROME_CANDIDATES:
        if Path(candidate).exists():
            return candidate
    return None


def _is_forbidden_ip_obj(ip_obj: ipaddress._BaseAddress) -> bool:
    return (
        ip_obj.is_private
        or ip_obj.is_loopback
        or ip_obj.is_link_local
        or ip_obj.is_multicast
        or ip_obj.is_reserved
        or ip_obj.is_unspecified
    )


def _validate_public_http_url(raw_url: str) -> Tuple[bool, str]:
    """Ensures URL is public http(s) and does not target localhost or private LAN ranges."""
    clean = (raw_url or "").strip()
    if not clean:
        return False, "آدرس صفحه وب خالی است."
    if "://" not in clean:
        clean = f"https://{clean}"

    parsed = urlparse(clean)
    if parsed.scheme.lower() not in ("http", "https") or not parsed.hostname:
        return False, "فقط آدرس‌های معتبر http و https مجاز هستند."
    if parsed.username or parsed.password:
        return False, "استفاده از نام کاربری/رمز در آدرس وب مجاز نیست."

    host = parsed.hostname.strip().lower()
    if host in ("localhost", "localhost.localdomain") or host.endswith(".local") or host.endswith(".internal"):
        return False, "دسترسی به آدرس‌های محلی مجاز نیست."

    # Always block IP literals pointing to private/loopback/link-local ranges, even behind a proxy
    try:
        literal_ip = ipaddress.ip_address(host.split("%")[0])
        if _is_forbidden_ip_obj(literal_ip):
            return False, "دسترسی به آدرس‌های شبکه داخلی یا خصوصی مجاز نیست."
        return True, clean
    except ValueError:
        pass

    try:
        infos = socket.getaddrinfo(host, parsed.port or (443 if parsed.scheme == "https" else 80), type=socket.SOCK_STREAM)
        for info in infos:
            ip_str = info[4][0].split("%")[0]
            ip_obj = ipaddress.ip_address(ip_str)
            if _is_forbidden_ip_obj(ip_obj):
                return False, "دسترسی به آدرس‌های شبکه داخلی یا خصوصی مجاز نیست."
    except OSError:
        # Allow proxy-resolved external hostnames when local DNS cannot resolve directly
        if not resolve_gemini_proxy():
            return False, f"نام دامنه '{host}' قابل شناسایی نیست."

    return True, clean


def _extract_title_and_text(raw_html: str) -> Tuple[str, str]:
    title_match = re.search(r"<title[^>]*>([\s\S]*?)</title>", raw_html, flags=re.IGNORECASE)
    title = html.unescape(re.sub(r"\s+", " ", title_match.group(1)).strip()) if title_match else ""

    cleaned = re.sub(r"<script[\s\S]*?</script>", " ", raw_html, flags=re.IGNORECASE)
    cleaned = re.sub(r"<style[\s\S]*?</style>", " ", cleaned, flags=re.IGNORECASE)
    cleaned = re.sub(r"<noscript[\s\S]*?</noscript>", " ", cleaned, flags=re.IGNORECASE)
    cleaned = re.sub(r"<[^>]+>", " ", cleaned)
    cleaned = html.unescape(cleaned)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    if len(cleaned) > _MAX_EXTRACT_CHARS:
        cleaned = cleaned[:_MAX_EXTRACT_CHARS].rstrip() + "..."
    return title, cleaned


def _browse_with_headless_chrome(url: str, proxy_url: Optional[str]) -> Optional[Tuple[str, str]]:
    binary = _find_local_browser_binary()
    if not binary:
        return None
    cmd = [
        binary,
        "--headless=new",
        "--disable-gpu",
        "--no-first-run",
        "--no-default-browser-check",
        "--disable-extensions",
        "--virtual-time-budget=3500",
        "--dump-dom",
    ]
    if proxy_url:
        cmd.append(f"--proxy-server={proxy_url}")
    cmd.append(url)
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=14,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout and len(proc.stdout) > 80:
            title, text = _extract_title_and_text(proc.stdout)
            if text:
                return title, text
    except Exception as exc:
        logger.debug(f"Headless Chrome fallback skipped for {url}: {exc}")
    return None


async def browse_web_page(url: str) -> Dict[str, Any]:
    """Opens an external web page (Playwright -> Headless Chrome -> httpx) and returns clean text."""
    ok, target_or_err = await asyncio.to_thread(_validate_public_http_url, url)
    if not ok:
        return {
            "ok": False,
            "error_code": "INVALID_OR_FORBIDDEN_URL",
            "detail": target_or_err,
        }

    target_url = target_or_err
    proxy_url = resolve_gemini_proxy()

    # 1) Playwright if installed
    try:
        from playwright.async_api import async_playwright  # type: ignore

        launch_kwargs: Dict[str, Any] = {"headless": True}
        chrome_bin = _find_local_browser_binary()
        if chrome_bin:
            launch_kwargs["executable_path"] = chrome_bin
        if proxy_url:
            launch_kwargs["proxy"] = {"server": proxy_url}

        async with async_playwright() as p:
            browser = await p.chromium.launch(**launch_kwargs)
            try:
                page = await browser.new_page()

                async def _guard_route(route) -> None:
                    req_url = route.request.url
                    if req_url.startswith(("http://", "https://")):
                        allowed, _ = await asyncio.to_thread(_validate_public_http_url, req_url)
                        if not allowed:
                            await route.abort()
                            return
                    await route.continue_()

                await page.route("**/*", _guard_route)
                await page.goto(target_url, wait_until="domcontentloaded", timeout=12000)
                allowed_final, _ = await asyncio.to_thread(_validate_public_http_url, page.url)
                if not allowed_final:
                    return {
                        "ok": False,
                        "error_code": "INVALID_OR_FORBIDDEN_URL",
                        "detail": "ریدایرکت به آدرس داخلی یا غیرمجاز مسدود شد.",
                    }
                title = (await page.title()) or ""
                text = await page.inner_text("body")
                cleaned = re.sub(r"\s+", " ", text or "").strip()
                if len(cleaned) > _MAX_EXTRACT_CHARS:
                    cleaned = cleaned[:_MAX_EXTRACT_CHARS].rstrip() + "..."
                return {
                    "ok": True,
                    "engine": "playwright",
                    "url": target_url,
                    "title": title.strip(),
                    "content": cleaned,
                }
            finally:
                await browser.close()
    except ImportError:
        pass
    except Exception as exc:
        logger.warning(f"Playwright browse error for {target_url}: {exc}")

    # 2) Local Chrome/Edge headless --dump-dom
    chrome_res = await asyncio.to_thread(_browse_with_headless_chrome, target_url, proxy_url)
    if chrome_res is not None:
        title, text = chrome_res
        return {
            "ok": True,
            "engine": "chrome_headless",
            "url": target_url,
            "title": title,
            "content": text,
        }

    # 3) Lightweight async httpx fallback (validate redirect targets manually against SSRF)
    try:
        from urllib.parse import urljoin

        current_url = target_url
        async with httpx.AsyncClient(
            proxy=proxy_url if proxy_url else None,
            timeout=10.0,
            follow_redirects=False,
            headers={"User-Agent": "Mozilla/5.0 (compatible; AvaAssistant/2.0)"},
        ) as client:
            resp = None
            for _ in range(4):
                resp = await client.get(current_url)
                if resp.is_redirect:
                    loc = resp.headers.get("location")
                    if not loc:
                        break
                    next_url = urljoin(current_url, loc)
                    ok_redir, validated_or_err = await asyncio.to_thread(_validate_public_http_url, next_url)
                    if not ok_redir:
                        return {
                            "ok": False,
                            "error_code": "INVALID_OR_FORBIDDEN_URL",
                            "detail": validated_or_err,
                        }
                    current_url = validated_or_err
                    continue
                break
            assert resp is not None
            resp.raise_for_status()
            title, text = _extract_title_and_text(resp.text)
            return {
                "ok": True,
                "engine": "httpx",
                "url": str(resp.url),
                "title": title,
                "content": text,
            }
    except Exception as exc:
        logger.warning(f"HTTP browse error for {target_url}: {exc}")
        return {
            "ok": False,
            "error_code": "BROWSER_FETCH_FAILED",
            "detail": f"خواندن صفحه وب ناموفق بود: {exc}",
        }
