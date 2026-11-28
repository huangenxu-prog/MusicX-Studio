#!/bin/bash
# Add already verified bundled NetEase sources, preserving the current production configuration.
set -euo pipefail
cd /opt/musicxstudio/lx/studio-repo
DB=/var/lib/musicxstudio/lx-private/inventory.db
BUNDLE=/opt/musicxstudio/lx/engine.js
DROPIN=/etc/systemd/system/musicxstudio-lx.service.d/90-multi.conf
SONG="${1:-3460493895}"
test -f "$DROPIN"
systemctl is-active --quiet musicxstudio-lx
FINGERPRINTS="$(python3 - "$DB" "$DROPIN" <<'PY'
import re,sys
from pathlib import Path
from server.lx_dispatch import bundled_sources,eligible_sources
db=sys.argv[1]
lines=Path(sys.argv[2]).read_text().splitlines()
line=next(l for l in lines if l.startswith("ExecStart=") and len(l)>10)
current=line.split()[-1].split(",")
if not all(re.fullmatch("[a-f0-9]{64}",fp) for fp in current):raise SystemExit("Unexpected worker configuration")
verified={"builtin-hello-world","builtin-fish","builtin-xinghai"}
added=[fp for fp,(meta,_) in bundled_sources(db).items() if meta.get("id") in verified and "wy" in meta.get("requested_platforms",[]) and meta.get("requested_enabled",True) is not False]
if not added:raise SystemExit("No verified bundled source enabled for NetEase in backup preferences")
out=list(dict.fromkeys(current+added))
print(",".join(out))
PY
)"
python3 -m compileall -q server
node --check lx-engine/probe-live.mjs
STAGE=musicxstudio-lx-bundled-stage
BACKUP="$(mktemp /root/musicxstudio-multi.XXXXXXXX)"
cp -a "$DROPIN" "$BACKUP"
changed=0
cleanup() {
    rc=$?
    systemctl stop "$STAGE" >/dev/null 2>&1 || true
    if [ "$rc" -ne 0 ] && [ "$changed" -eq 1 ]; then
        cp -a "$BACKUP" "$DROPIN"
        systemctl daemon-reload
        systemctl restart musicxstudio-lx
        echo "Previous multi-source configuration restored"
    fi
    rm -f "$BACKUP"
}
trap cleanup EXIT
check_socket() {
    local path="$1"
    for i in $(seq 1 30); do [ -S "$path" ] && break; sleep .2; done
    runuser -u musicxstudio -- python3 - "$SONG" "$path" <<'PY'
import json,sys,sqlite3,time
from server.lx_ipc import resolve_local,track_info
song,path=sys.argv[1:]
with sqlite3.connect("file:/var/lib/musicxstudio/studio.db?mode=ro",uri=True) as db:
    row=db.execute("SELECT payload FROM variant WHERE platform='wy' AND kind='song' AND original=?",(song,)).fetchone()
if not row:raise SystemExit("Track not in catalog")
start=time.monotonic()
r=resolve_local(song,track_info(song,json.loads(row[0])),path=path)
if not r or r.get("provider")!="studio-lx":raise SystemExit("Worker validation failed")
print("Worker:",r.get("source_name"),"ms:",round((time.monotonic()-start)*1000))
PY
}
systemd-run --quiet --unit="$STAGE" --property=WorkingDirectory=/opt/musicxstudio/lx/studio-repo \
    --property=RuntimeDirectory=musicxstudio-lx-bundled-stage --property=RuntimeDirectoryMode=0755 \
    --property=UMask=0077 --property=PrivateTmp=yes --property=ProtectSystem=strict --property=ProtectHome=yes \
    --property=MemoryMax=384M --property=TasksMax=96 \
    /usr/bin/python3 -m server.lx_local_worker "$DB" "$BUNDLE" /run/musicxstudio-lx-bundled-stage/resolve.sock "$FINGERPRINTS"
check_socket /run/musicxstudio-lx-bundled-stage/resolve.sock
systemctl stop "$STAGE"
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
check_socket /run/musicxstudio-lx/resolve.sock
curl --max-time 25 -fsS "http://127.0.0.1:8734/api/v1/playback/wy/$SONG" | python3 -c 'import json,sys;r=json.load(sys.stdin);print("API provider:",r.get("provider"),"source:",r.get("source_name"));sys.exit(0 if r.get("provider")=="studio-lx" else 1)'
echo "Configured providers: $(awk -F, '{print NF}' <<<"$FINGERPRINTS")"
changed=0
