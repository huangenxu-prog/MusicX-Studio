"""Private experimental Coda worker; run only under a dedicated service account."""
import argparse
import json
import os
import re
import socketserver
import stat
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


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        self.connection.settimeout(2)
        try:
            line = self.rfile.readline(MAX_REQUEST + 1)
            if len(line) > MAX_REQUEST or not line.endswith(b"\n"):
                return
            answer = dispatch(json.loads(line))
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
    with socketserver.UnixStreamServer(path, Handler) as server:
        os.chmod(path, 0o660)
        try:
            server.serve_forever()
        finally:
            if os.path.lexists(path) and stat.S_ISSOCK(os.lstat(path).st_mode):
                os.unlink(path)


if __name__ == "__main__":
    main()
