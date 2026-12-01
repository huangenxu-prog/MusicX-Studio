"""Private experimental Coda worker; run only under a dedicated service account."""
import argparse
import json
import os
import re
import socketserver
import stat
from collections import OrderedDict
from math import floor
from time import monotonic
from .engine_contract import Result, Status, valid_result
from .coda_qq import resolve_qq
from .coda_wy import resolve_wy

MAX_REQUEST = 8192


def dispatch(request, resolver=resolve_qq, wy_resolver=resolve_wy):
    response = {"version": 1, "status": "error"}
    if not isinstance(request, dict) or request.get("version") != 1:
        return response
    platform, source_id, quality = (request.get(k) for k in ("platform", "source_id", "quality"))
    if not isinstance(source_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", source_id):
        return response
    if platform not in ("tx", "wy") or quality != "128k":
        return {"version": 1, "status": "no_match"}
    result = (resolver if platform == 'tx' else wy_resolver)(source_id, quality)
    return dict(result, version=1, platform=platform, source_id=source_id)


class WorkerPolicy:
    """Serial, process-local policy; no disk cache or stale URL fallback."""
    def __init__(self, clock=monotonic, cache_seconds=8, capacity=128,
                 failure_limit=3, cooldown=10):
        self.clock = clock
        self.cache_seconds = cache_seconds
        self.capacity = capacity
        self.failure_limit = failure_limit
        self.cooldown = cooldown
        self.cache = OrderedDict()
        self.failures = {}
        self.open_until = {}

    def resolve(self, request, call=dispatch):
        if not isinstance(request, dict) or request.get("version") != 1:
            return call(request)
        platform, sid, quality = (request.get(k) for k in ("platform", "source_id", "quality"))
        if (platform not in ("wy", "tx") or quality != "128k"
                or not isinstance(sid, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", sid)):
            return call(request)
        key = (platform, sid, quality)
        now = self.clock()
        for k, (deadline, _, _) in list(self.cache.items()):
            if deadline <= now:
                del self.cache[k]
        if self.open_until.get(platform, 0) > now:
            # Do not serve cached addresses during an upstream failure circuit.
            return dict(version=1, platform=platform, source_id=sid, status="error")
        if platform in self.open_until:
            self.open_until.pop(platform)
            self.failures.pop(platform, None)
        entry = self.cache.get(key)
        if entry:
            deadline, url_expiry, answer = entry
            ttl = floor(url_expiry - now)
            if deadline > now and ttl > 1:
                self.cache.move_to_end(key)
                return dict(answer, expires_in=ttl)
            self.cache.pop(key, None)
        answer = call(request)
        now = self.clock()
        status = answer.get("status")
        if status in ("error", "timeout"):
            self.failures[platform] = self.failures.get(platform, 0) + 1
            if self.failures[platform] >= self.failure_limit:
                self.open_until[platform] = now + self.cooldown
                for k in list(self.cache):
                    if k[0] == platform:
                        del self.cache[k]
        else:
            self.failures.pop(platform, None)
        if status == "ok" and answer.get("public_full_track_verified") is True:
            ttl = answer.get("expires_in")
            if (type(ttl) is int and ttl > 2 and answer.get("quality") == quality
                    and answer.get("platform") == platform and answer.get("source_id") == sid
                    and valid_result(Result(Status.OK, answer.get("url"), quality, ttl))):
                # Subtract one second as a conservative rounding margin.
                expiry = now + ttl - 1
                deadline = min(now + self.cache_seconds, expiry - 1)
                if deadline > now:
                    self.cache[key] = (deadline, expiry, dict(answer))
                    self.cache.move_to_end(key)
                    while len(self.cache) > self.capacity:
                        self.cache.popitem(last=False)
        return answer


class PilotServer(socketserver.UnixStreamServer):
    # Keep the worker serial and bound the pending socket queue.
    request_queue_size = 4

    def __init__(self, path, handler):
        self.policy = WorkerPolicy()
        super().__init__(path, handler)


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        self.connection.settimeout(2)
        try:
            line = self.rfile.readline(MAX_REQUEST + 1)
            if len(line) > MAX_REQUEST or not line.endswith(b"\n"):
                return
            request = json.loads(line)
            policy = getattr(self.server, "policy", None)
            answer = policy.resolve(request) if policy is not None else dispatch(request)
            self.wfile.write(json.dumps(answer, separators=(",", ":")).encode() + b"\n")
        except (ValueError, OSError, TypeError):
            return


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--socket", required=True)
    args = parser.parse_args()
    path = args.socket
    if os.path.lexists(path):
        raise SystemExit("socket already exists; stop old service and remove stale socket explicitly")
    os.umask(0o117)
    with PilotServer(path, Handler) as server:
        os.chmod(path, 0o660)
        try:
            server.serve_forever()
        finally:
            if os.path.lexists(path) and stat.S_ISSOCK(os.lstat(path).st_mode):
                os.unlink(path)


if __name__ == "__main__":
    main()
