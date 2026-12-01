"""Read-only engine registration and local transport status.

No track input, media requests, provider credentials, playback routing, or
automatic failover. A connected socket is not evidence of provider readiness.
"""
import errno
import os
import socket
import subprocess
from threading import Lock
from time import monotonic

_LOCK = Lock()
_CACHE = None
_TTL = 15.0


def probe(path):
    """Connect and close without sending a request."""
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(0.2)
            conn.connect(path)
        return "reachable"
    except OSError as exc:
        if exc.errno in (errno.ENOENT, errno.ECONNREFUSED):
            return "unavailable"
        return "unknown"


def standby_service_state():
    """Read fixed systemd unit state without accessing its playback socket."""
    try:
        result = subprocess.run(
            ["/usr/bin/systemctl", "show", "--no-pager",
             "--property=ActiveState", "--value", "musicxstudio-coda.service"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            text=True, timeout=0.5, check=False)
        state = result.stdout.strip()
        if result.returncode == 0 and state in (
                "active", "inactive", "failed", "activating", "deactivating",
                "reloading", "maintenance", "refreshing"):
            return state
    except (OSError, subprocess.SubprocessError):
        pass
    return "unknown"


def status():
    global _CACHE
    checks = os.environ.get("STUDIO_ENGINE_HEALTH_CHECKS") == "1"
    primary_path = os.environ.get("STUDIO_LX_SOCKET", "/run/musicxstudio-lx/resolve.sock")
    lx_configured = os.environ.get("STUDIO_LX_PLAYBACK") == "1"
    key = (checks, primary_path, lx_configured)
    with _LOCK:
        now = monotonic()
        if _CACHE is not None and _CACHE[0] == key and now < _CACHE[1]:
            return _CACHE[2]
        result = {
            "mode": "primary_only",
            "health_checks_enabled": checks,
            "automatic_failover": False,
            "engines": [
                {"name": "native_lx", "role": "primary",
                 "lx_configured": lx_configured,
                 "transport": probe(primary_path) if checks and lx_configured else "not_checked"},
                {"name": "coda", "role": "standby",
                 "transport": "not_checked",
                 "service_state": standby_service_state() if checks else "not_checked",
                 "playback_enabled": False}
            ],
            "scope": "primary_socket_and_standby_systemd_state",
        }
        _CACHE = (key, monotonic() + _TTL, result)
        return result
