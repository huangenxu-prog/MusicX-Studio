#!/bin/bash
# Test the actual API and worker on private temporary endpoints; no production changes.
set -euo pipefail
cd /opt/musicxstudio/lx/studio-repo
worker=musicxstudio-four-stage-worker
api=musicxstudio-four-stage-api
socket=/run/musicxstudio-four-stage-worker/resolve.sock
db=/var/lib/musicxstudio/lx-private/inventory.db
bundle=/opt/musicxstudio/lx/engine.js
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
if systemctl is-active --quiet "$worker" || systemctl is-active --quiet "$api"; then
  echo "Stage already active; no changes made"; exit 1
fi
cleanup() {
  rc=$?
  systemctl stop "$api" "$worker" >/dev/null 2>&1 || true
  if [ "$rc" != 0 ]; then
    journalctl -u "$worker" -u "$api" --since "$start" -n 35 --no-pager -o cat || true
  fi
}
start="$(date '+%Y-%m-%d %H:%M:%S')"
trap cleanup EXIT
python3 -m compileall -q server
node --check lx-engine/probe-live.mjs
fps="$(python3 -c 'from server.lx_acceptance_matrix import sources; print(",".join(m["fingerprint"] for m,_,_ in sources()))')"
test -n "$fps"
systemd-run --quiet --unit="$worker" --property=WorkingDirectory=/opt/musicxstudio/lx/studio-repo \
  --property=RuntimeDirectory=musicxstudio-four-stage-worker --property=RuntimeDirectoryMode=0755 \
  --property=PrivateTmp=yes --property=ProtectSystem=strict --property=ProtectHome=yes \
  --property=MemoryMax=384M --property=TasksMax=96 \
  /usr/bin/python3 -m server.lx_local_worker "$db" "$bundle" "$socket" "$fps"
for i in $(seq 1 40); do [ -S "$socket" ] && break; sleep 0.2; done
test -S "$socket"
systemd-run --quiet --unit="$api" --uid=musicxstudio --property=WorkingDirectory=/opt/musicxstudio/lx/studio-repo \
  --property=MemoryMax=192M --property=NoNewPrivileges=yes \
  --setenv=STUDIO_DB=/var/lib/musicxstudio/studio.db --setenv=STUDIO_LX_PLAYBACK=1 --setenv=STUDIO_LX_SOCKET="$socket" \
  /opt/musicxstudio/venv/bin/uvicorn server.app:app --host 127.0.0.1 --port 18734 --no-access-log
for i in $(seq 1 40); do curl -s -o /dev/null http://127.0.0.1:18734/openapi.json && break; sleep 0.25; done
python3 - <<'PY'
import json,urllib.request,urllib.error,time
from urllib.parse import urlsplit
from concurrent.futures import ThreadPoolExecutor
# Previously tested samples only; never print URLs.
samples={"wy":"3460493895","tx":"0001oIjs0YFIf7","kw":"102428","kg":"1108314197"}
def check(pair):
    platform,song=pair
    t=time.monotonic()
    try:
        with urllib.request.urlopen("http://127.0.0.1:18734/api/v1/playback/"+platform+"/"+song,timeout=24) as response:
            data=json.load(response)
        ok=(data.get("track_id")==song and data.get("resolved_source")==platform and
            urlsplit(data.get("url","")).scheme=="https")
        print(json.dumps(dict(platform=platform,ok=ok,provider=data.get("provider"),ms=round((time.monotonic()-t)*1000))),flush=True)
        return ok
    except Exception as exc:
        print(json.dumps(dict(platform=platform,ok=False,error=type(exc).__name__,http=getattr(exc,"code",None))),flush=True)
        return False
results=[check(pair) for pair in samples.items()]
print("STAGE_API_SUMMARY",sum(results),"/",len(results),flush=True)
if not all(results):raise SystemExit(1)
PY
echo "STAGE_COMPLETE: production unchanged"
