"""Opt-in boundary for a future isolated Coda-derived resolver.

This adapter is not a media provider. The independently deployed worker must
verify public full-track playback permission, exact identity, actual quality,
CDN ownership and URL expiry before returning a successful result.
"""
import json
import os
import re
import socket
from time import monotonic

from .engine_contract import Result, Status, valid_result

_MAX_REPLY = 16384
_PLATFORMS = frozenset(("tx", "wy"))
_QUALITIES = frozenset(("128k", "320k", "flac", "flac24bit"))


class CodaEngine:
    name = "coda"

    def __init__(self, path="/run/musicxstudio-coda/resolve.sock",
                 enabled=False, timeout=2.0, exchange=None):
        self.path = path
        self.enabled = enabled
        self.timeout = min(5.0, max(0.1, float(timeout)))
        self.exchange = exchange or self._exchange

    @classmethod
    def from_environment(cls):
        return cls(path=os.environ.get("STUDIO_CODA_SOCKET",
                                      "/run/musicxstudio-coda/resolve.sock"),
                   enabled=os.environ.get("STUDIO_CODA_ENABLED") == "1")

    def _exchange(self, request):
        deadline = monotonic() + self.timeout
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(self.timeout)
            conn.connect(self.path)
            conn.settimeout(max(0.001, deadline - monotonic()))
            conn.sendall(json.dumps(request, separators=(",", ":")).encode() + b"\n")
            buffer = bytearray()
            while b"\n" not in buffer:
                remaining = deadline - monotonic()
                if remaining <= 0:
                    raise TimeoutError("coda deadline")
                conn.settimeout(remaining)
                chunk = conn.recv(min(4096, _MAX_REPLY + 1 - len(buffer)))
                if not chunk:
                    raise ValueError("incomplete response")
                buffer.extend(chunk)
                if len(buffer) > _MAX_REPLY:
                    raise ValueError("oversized response")
            line, trailing = bytes(buffer).split(b"\n", 1)
            if trailing.strip():
                raise ValueError("unexpected response data")
            return json.loads(line)

    def resolve(self, track):
        if not self.enabled:
            return Result(Status.DISABLED)
        if (track.platform not in _PLATFORMS or track.quality not in _QUALITIES
                or not isinstance(track.source_id, str)
                or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", track.source_id)):
            return Result(Status.NO_MATCH)
        try:
            reply = self.exchange(dict(version=1, platform=track.platform,
                                       source_id=track.source_id, quality=track.quality))
            if not isinstance(reply, dict) or reply.get("version") != 1:
                return Result(Status.ERROR)
            status = Status(reply.get("status"))
            if status != Status.OK:
                return Result(status) if not reply.get("url") else Result(Status.ERROR)
            if (reply.get("platform") != track.platform
                    or reply.get("source_id") != track.source_id
                    or reply.get("quality") != track.quality
                    or reply.get("public_full_track_verified") is not True
                    or type(reply.get("expires_in")) is not int):
                return Result(Status.ERROR)
            result = Result(Status.OK, reply.get("url"), reply["quality"],
                            reply["expires_in"])
            return result if valid_result(result) else Result(Status.ERROR)
        except TimeoutError:
            return Result(Status.TIMEOUT)
        except (OSError, ValueError, TypeError, KeyError):
            return Result(Status.ERROR)
