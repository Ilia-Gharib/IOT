"""Safe atomic .env updater that also refreshes live os.environ immediately."""

from __future__ import annotations

import os
import re
import tempfile
import threading
from pathlib import Path
from typing import Dict, Optional

from app.config import BASE_DIR

_ENV_LOCK = threading.Lock()
_ENV_KEY_RE = re.compile(r"^[A-Z0-9_]{2,64}$")


def _sanitize_env_value(value: str) -> str:
    cleaned = str(value or "").replace("\r", "").replace("\n", "").strip()
    return cleaned


def update_env_vars(updates: Dict[str, str], *, env_path: Optional[Path] = None) -> None:
    """Atomically updates keys in .env while preserving comments and updates os.environ live."""
    target = env_path or (BASE_DIR / ".env")
    sanitized: Dict[str, str] = {}
    for k, v in updates.items():
        key = str(k or "").strip()
        if not _ENV_KEY_RE.fullmatch(key):
            raise ValueError(f"نام متغیر محیطی نامعتبر است: {key}")
        sanitized[key] = _sanitize_env_value(v)

    if not sanitized:
        return

    with _ENV_LOCK:
        existing_lines = (
            target.read_text(encoding="utf-8").splitlines(keepends=False)
            if target.exists()
            else []
        )
        seen_keys = set()
        new_lines = []
        for line in existing_lines:
            stripped = line.strip()
            if not stripped or stripped.startswith("#") or "=" not in line:
                new_lines.append(line)
                continue
            key_part = line.split("=", 1)[0].strip()
            if key_part in sanitized:
                if key_part not in seen_keys:
                    new_lines.append(f"{key_part}={sanitized[key_part]}")
                    seen_keys.add(key_part)
            else:
                new_lines.append(line)

        for key, val in sanitized.items():
            if key not in seen_keys:
                new_lines.append(f"{key}={val}")

        content = "\n".join(new_lines).rstrip() + "\n"
        target.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(prefix=".env_", suffix=".tmp", dir=target.parent)
        try:
            with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(content)
            os.replace(tmp_name, target)
        except Exception:
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
            raise

        for key, val in sanitized.items():
            os.environ[key] = val
