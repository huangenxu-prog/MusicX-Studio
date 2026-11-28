#!/bin/bash
# Explicit first rollout. A successful HEAD-only worker test is required before
# enabling LX in the running API. No audio download or URL logging.
set -euo pipefail
cd /opt/musicxstudio/lx/studio-repo
DB=/var/lib/musicxstudio/lx-private/inventory.db
BUNDLE=/opt/musicxstudio/lx/engine.js
SONG="${1:-3460493895}"
FINGERPRINT="$(python3 - "$DB" <<'PY'
import json,sqlite3,sys
with sqlite3.connect(sys.argv[1]) as db:
    rows=db.execute("SELECT source.fingerprint,source.metadata FROM source JOIN script USING(fingerprint)").fetchall()
matches=[fp for fp,raw in rows if json.loads(raw)["name"].startswith("轻量音源")]
if len(matches)!=1:raise SystemExit("Expected exactly one imported light source")
print(matches[0])
PY
)"
python3 -m compileall -q server
node --check lx-engine/probe-live.mjs
cat >/etc/systemd/system/musicxstudio-lx.service <<EOF
[Unit]
Description=MusicX Studio local LX resolver
After=network-online.target
[Service]
Type=simple
User=root
WorkingDirectory=/opt/musicxstudio/lx/studio-repo
ExecStart=/usr/bin/python3 -m server.lx_local_worker $DB $BUNDLE /run/musicxstudio-lx/resolve.sock $FINGERPRINT
RuntimeDirectory=musicxstudio-lx
RuntimeDirectoryMode=0755
UMask=0077
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
MemoryMax=256M
TasksMax=64
Restart=on-failure
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl restart musicxstudio-lx
for i in $(seq 1 20); do
  [ -S /run/musicxstudio-lx/resolve.sock ] && break
  sleep 0.2
done
# Exercise the worker under exactly the API's Unix account.
if ! runuser -u musicxstudio -- python3 - "$SONG" <<'PY'
import json,socket,sys
from urllib.parse import urlsplit
with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
    s.settimeout(20)
    s.connect("/run/musicxstudio-lx/resolve.sock")
    s.sendall(json.dumps({"track_id":sys.argv[1]}).encode()+b"\n")
    result=json.loads(s.makefile("rb").readline(8193))
if not result or result.get("provider")!="studio-lx":
    raise SystemExit("LX worker did not return a verified playback URL; API unchanged")
print("LX worker HEAD check passed:",urlsplit(result["url"]).hostname)
PY
then
  systemctl stop musicxstudio-lx
  exit 1
fi
BACKUP="/opt/musicxstudio/server-before-lx-$(date +%Y%m%d-%H%M%S)"
cp -a /opt/musicxstudio/server "$BACKUP"
DROPIN=/etc/systemd/system/musicxstudio.service.d/90-lx-playback.conf
if [ -e "$DROPIN" ]; then
  echo "LX API drop-in already exists; not overwriting"
  exit 1
fi
rollback() {
  rm -f "$DROPIN"
  cp -a "$BACKUP/." /opt/musicxstudio/server/
  systemctl daemon-reload
  systemctl restart musicxstudio
  systemctl stop musicxstudio-lx
  echo "API restored from backup"
}
cp -a server/. /opt/musicxstudio/server/
mkdir -p "$(dirname "$DROPIN")"
printf '[Service]\nEnvironment=STUDIO_LX_PLAYBACK=1\n' >"$DROPIN"
systemctl daemon-reload
if ! systemctl restart musicxstudio; then rollback; exit 1; fi
sleep 2
if ! curl --max-time 25 -fsS "http://127.0.0.1:8734/api/v1/playback/wy/$SONG" | python3 -c 'import json,sys; from urllib.parse import urlsplit; r=json.load(sys.stdin); assert r["provider"]=="studio-lx", "API fell back to native"; print("API provider:",r["provider"],"host:",urlsplit(r["url"]).hostname)'; then
  rollback
  exit 1
fi
systemctl enable musicxstudio-lx
echo "LX playback API enabled; audio remains direct to CDN"
