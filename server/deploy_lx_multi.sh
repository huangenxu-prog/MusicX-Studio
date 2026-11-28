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
cleanup() {
    rc=$?
    systemctl stop "$STAGE" >/dev/null 2>&1 || true
    if [ "$rc" -ne 0 ] && [ "$changed" -eq 1 ]; then
        rm -f "$DROPIN"
        systemctl daemon-reload
        systemctl restart musicxstudio-lx
        echo "Restored single-source configuration"
    fi
}
trap cleanup EXIT
systemd-run --quiet --unit="$STAGE" --property=WorkingDirectory=/opt/musicxstudio/lx/studio-repo \
    --property=RuntimeDirectory=musicxstudio-lx-stage --property=RuntimeDirectoryMode=0755 \
    --property=PrivateTmp=yes --property=ProtectSystem=strict --property=ProtectHome=yes \
    --property=MemoryMax=384M --property=TasksMax=96 \
    /usr/bin/python3 -m server.lx_local_worker "$DB" "$BUNDLE" /run/musicxstudio-lx-stage/resolve.sock "$FINGERPRINTS"
for i in $(seq 1 30); do
    [ -S /run/musicxstudio-lx-stage/resolve.sock ] && break
    sleep 0.2
done
runuser -u musicxstudio -- python3 - "$SONG" <<'PY'
import json,socket,sys,time
from urllib.parse import urlsplit
start=time.monotonic()
with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
    s.settimeout(20)
    s.connect("/run/musicxstudio-lx-stage/resolve.sock")
    s.sendall(json.dumps({"track_id":sys.argv[1]}).encode()+b"\n")
    r=json.loads(s.makefile("rb").readline(8193))
assert r and r["provider"]=="studio-lx" and r.get("source_name"),"Staged worker failed"
print("Staged source:",r["source_name"],"host:",urlsplit(r["url"]).hostname,"ms:",round((time.monotonic()-start)*1000))
PY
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
curl --max-time 25 -fsS "http://127.0.0.1:8734/api/v1/playback/wy/$SONG" | python3 -c 'import json,sys; r=json.load(sys.stdin); assert r["provider"]=="studio-lx" and r.get("source_name"); print("API source:",r["source_name"])'
echo "Multi-source worker enabled; configured providers: $(awk -F, '{print NF}' <<<"$FINGERPRINTS")"
changed=0
