#!/bin/bash
# Stage verified NetEase providers against the existing local playback contract.
set -euo pipefail
cd /opt/musicxstudio/lx/studio-repo
DB=/var/lib/musicxstudio/lx-private/inventory.db
BUNDLE=/opt/musicxstudio/lx/engine.js
SONG="${1:-3460493895}"
FINGERPRINTS="$(python3 - "$DB" <<'PY'
import json,sqlite3,sys
with sqlite3.connect(sys.argv[1]) as db:
    rows=[(fp,json.loads(raw)) for fp,raw in db.execute("SELECT source.fingerprint,source.metadata FROM source JOIN script USING(fingerprint)")]
out=[]
for prefix in ("轻量音源","星澜聚合音源","杰翔聚合音源","星海音乐源"):
    matches=[fp for fp,m in rows if m["name"].startswith(prefix) and "wy" in m.get("requested_platforms",[]) and m.get("requested_enabled",True) is not False]
    if len(matches)>1:raise SystemExit("Ambiguous source: "+prefix)
    out.extend(matches)
if len(out)<2:raise SystemExit("Fewer than two enabled verified NetEase sources")
print(",".join(out))
PY
)"
python3 -m compileall -q server
node --check lx-engine/probe-live.mjs
DROPIN=/etc/systemd/system/musicxstudio-lx.service.d/90-multi.conf
if [ -e "$DROPIN" ]; then echo "Multi-source configuration already exists"; exit 1; fi
systemctl is-active --quiet musicxstudio-lx
STAGE=musicxstudio-lx-stage
changed=0
API_CHANGED=0
BACKUP=""
cleanup() {
    rc=$?
    journalctl -u "$STAGE" --since "$STAGE_START" -n 60 --no-pager -o cat || true
    systemctl stop "$STAGE" >/dev/null 2>&1 || true
    if [ "$rc" -ne 0 ] && [ "$changed" -eq 1 ]; then
        journalctl -u musicxstudio-lx -n 25 --no-pager -o cat || true
        if [ "$API_CHANGED" -eq 1 ]; then
            cp -a "$BACKUP/app.py" /opt/musicxstudio/server/app.py
            if [ -f "$BACKUP/lx_ipc.py" ]; then cp -a "$BACKUP/lx_ipc.py" /opt/musicxstudio/server/lx_ipc.py; else rm -f /opt/musicxstudio/server/lx_ipc.py; fi
            systemctl restart musicxstudio
        fi
        rm -f "$DROPIN"
        systemctl daemon-reload
        systemctl restart musicxstudio-lx
        echo "Restored single-source configuration"
    fi
}
STAGE_START="$(date "+%Y-%m-%d %H:%M:%S")"
trap cleanup EXIT
systemd-run --quiet --unit="$STAGE" --property=WorkingDirectory=/opt/musicxstudio/lx/studio-repo \
    --property=RuntimeDirectory=musicxstudio-lx-stage --property=RuntimeDirectoryMode=0755 \
    --property=UMask=0077 --property=PrivateTmp=yes --property=ProtectSystem=strict --property=ProtectHome=yes \
    --property=MemoryMax=384M --property=TasksMax=96 \
    /usr/bin/python3 -m server.lx_local_worker "$DB" "$BUNDLE" /run/musicxstudio-lx-stage/resolve.sock "$FINGERPRINTS"
for i in $(seq 1 30); do
    [ -S /run/musicxstudio-lx-stage/resolve.sock ] && break
    sleep 0.2
done
runuser -u musicxstudio -- python3 - "$SONG" <<'PY'
import json,socket,sys,time,sqlite3
from server.lx_ipc import track_info
from urllib.parse import urlsplit
start=time.monotonic()
with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
    s.settimeout(20)
    s.connect("/run/musicxstudio-lx-stage/resolve.sock")
    with sqlite3.connect("file:/var/lib/musicxstudio/studio.db?mode=ro",uri=True) as db:
        row=db.execute("SELECT payload FROM variant WHERE platform='wy' AND kind='song' AND original=?",(sys.argv[1],)).fetchone()
    if not row:raise SystemExit("Track missing from catalog")
    info=track_info(sys.argv[1],json.loads(row[0]))
    s.sendall(json.dumps({"track_id":sys.argv[1],"music_info":info},ensure_ascii=False).encode()+b"\n")
    r=json.loads(s.makefile("rb").readline(8193))
if not r or r.get("provider")!="studio-lx" or not r.get("source_name"):
    raise SystemExit("Staged worker returned no verified source; see per-phase logs below")
print("Staged source:",r["source_name"],"host:",urlsplit(r["url"]).hostname,"ms:",round((time.monotonic()-start)*1000))
PY
if [ "${STUDIO_LX_STAGE_ONLY:-0}" = 1 ]; then
    echo "Stage-only test finished; production unchanged"
    exit 0
fi
systemctl stop "$STAGE"
mkdir -p "$(dirname "$DROPIN")"
changed=1
cat >"$DROPIN" <<EOF
[Service]
ExecStart=
ExecStart=/usr/bin/python3 -m server.lx_local_worker $DB $BUNDLE /run/musicxstudio-lx/resolve.sock $FINGERPRINTS
MemoryMax=384M
TasksMax=96
EOF
systemctl daemon-reload
systemctl restart musicxstudio-lx
for i in $(seq 1 30); do
    [ -S /run/musicxstudio-lx/resolve.sock ] && break
    sleep 0.2
done
# Verify the production socket separately before crossing the HTTP boundary.
runuser -u musicxstudio -- python3 - "$SONG" <<'PY'
import json,socket,sys,time,sqlite3
from server.lx_ipc import track_info
start=time.monotonic()
with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
    s.settimeout(20)
    s.connect("/run/musicxstudio-lx/resolve.sock")
    with sqlite3.connect("file:/var/lib/musicxstudio/studio.db?mode=ro",uri=True) as db:
        row=db.execute("SELECT payload FROM variant WHERE platform='wy' AND kind='song' AND original=?",(sys.argv[1],)).fetchone()
    if not row:raise SystemExit("Track missing from catalog")
    info=track_info(sys.argv[1],json.loads(row[0]))
    s.sendall(json.dumps({"track_id":sys.argv[1],"music_info":info},ensure_ascii=False).encode()+b"\n")
    r=json.loads(s.makefile("rb").readline(8193))
print("Production socket:", {k:r.get(k) for k in ("provider","source_name","track_id")} if isinstance(r,dict) else "no result", "ms:",round((time.monotonic()-start)*1000))
if not r or r.get("provider")!="studio-lx" or not r.get("source_name"):
    raise SystemExit("Production socket validation failed")
PY
BACKUP="/opt/musicxstudio/server-before-multi-ipc-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP"
cp -a /opt/musicxstudio/server/app.py "$BACKUP/"
if [ -f /opt/musicxstudio/server/lx_ipc.py ]; then cp -a /opt/musicxstudio/server/lx_ipc.py "$BACKUP/"; fi
API_CHANGED=1
cp server/app.py server/lx_ipc.py /opt/musicxstudio/server/
systemctl restart musicxstudio
sleep 2
python3 - "$SONG" <<'PY'
import json,sys,time,urllib.request
song=sys.argv[1]
for attempt in range(1,3):
    start=time.monotonic()
    try:
        with urllib.request.urlopen("http://127.0.0.1:8734/api/v1/playback/wy/"+song,timeout=25) as resp:
            r=json.load(resp)
        print("API attempt",attempt,{k:r.get(k) for k in ("provider","source_name","track_id")},"ms:",round((time.monotonic()-start)*1000),flush=True)
        if r.get("provider")=="studio-lx" and r.get("source_name"):
            break
    except Exception as exc:
        print("API attempt",attempt,type(exc).__name__,flush=True)
else:
    raise SystemExit("HTTP API did not return a multi-source worker result")
PY
echo "Multi-source worker enabled; configured providers: $(awk -F, '{print NF}' <<<"$FINGERPRINTS")"
changed=0
