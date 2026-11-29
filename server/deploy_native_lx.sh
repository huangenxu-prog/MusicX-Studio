#!/bin/bash
# Replace only the playback transport and adapter; no catalog/source changes.
set -Eeuo pipefail
umask 022
cd "$(dirname "$0")/.."
root="$PWD"
[[ $(id -u) == 0 ]]
revision=$(git rev-parse HEAD)
node=$(command -v node)
api=/opt/musicxstudio/server
release="/opt/musicxstudio/native-lx/$revision"
host=musicxstudio-reference-anylisten.service
old=musicxstudio-lx.service
new=musicxstudio-native-lx.service
unit="/etc/systemd/system/$new"
drop=/etc/systemd/system/musicxstudio.service.d/99-native-lx.conf
socket=/run/musicxstudio-native-lx/resolve.sock
files=(app.py lx_ipc.py lx_catalog_metadata.py engine_contract.py studio_playback.py)
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet "$host"
systemctl is-active --quiet "$old"
[[ ! -e "$unit" && ! -e "$drop" && ! -e "$release" ]]
runuser -u musicxref -- test -r /var/lib/musicxstudio-reference-anylisten/config.cjs
runuser -u musicxref -- test -r /opt/musicxstudio-reference/rpc-client/package.json
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
python3 -m py_compile "${files[@]/#/server/}"
node --check server/lx_native_worker.mjs
backup=$(mktemp -d /opt/musicxstudio/native-backup.XXXXXX)
chmod 0700 "$backup"
mkdir "$backup/server"
for file in "${files[@]}"; do
  if [[ -e "$api/$file" ]]; then cp -a "$api/$file" "$backup/server/"; fi
done
old_enabled=$(systemctl is-enabled "$old" 2>/dev/null || true)
changed=0
rollback() {
  rc=$?
  if (( rc != 0 )); then
    set +e
    if (( changed )); then
      systemctl stop musicxstudio
      rm -f "$drop"
      for file in "${files[@]}"; do
        if [[ -e "$backup/server/$file" ]]; then cp -a "$backup/server/$file" "$api/$file"; else rm -f "$api/$file"; fi
      done
      systemctl daemon-reload
      if [[ "$old_enabled" == enabled ]]; then systemctl enable "$old"; fi
      systemctl start "$old"
      systemctl restart musicxstudio
    fi
    systemctl disable --now "$new" 2>/dev/null || true
    rm -f "$unit"
    systemctl daemon-reload
    if systemctl is-active --quiet musicxstudio && systemctl is-active --quiet "$old"; then echo NATIVE_LX_ROLLBACK_OK; else echo NATIVE_LX_ROLLBACK_CHECK_REQUIRED; fi
    echo "Backup: $backup"
  fi
}
trap rollback EXIT
install -d -m 0755 "$release/server"
install -m 0644 server/lx_native_worker.mjs "$release/"
install -m 0644 server/{lx_ipc,lx_catalog_metadata,engine_contract}.py "$release/server/"
cat >"$unit" <<EOF
[Unit]
Description=MusicX Studio native LX RPC transport
Requires=$host
After=$host
[Service]
User=musicxref
Group=musicxstudio
ExecStart=$node $release/lx_native_worker.mjs $socket
RuntimeDirectory=musicxstudio-native-lx
RuntimeDirectoryMode=0750
UMask=0077
Restart=on-failure
RestartSec=2
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl start "$new"
for i in $(seq 1 40); do
  if [[ -S "$socket" ]]; then break; fi
  sleep .25
done
test -S "$socket"
systemctl is-active --quiet "$new"
# Confirm the service account can resolve the same three previously successful tracks.
# This sends metadata only; never opens the returned media URL.
cd "$release"
runuser -u musicxstudio -- python3 - "$socket" <<'PY'
import json, socket, sqlite3, sys, time
from server.lx_ipc import resolve_local
from server.engine_contract import Result, Status, valid_result
samples={"wy":"3460493895","kw":"102428","kg":"1108314197"}
with sqlite3.connect("file:/var/lib/musicxstudio/studio.db?mode=ro",uri=True) as db:
    for platform,track in samples.items():
        row=db.execute("SELECT payload FROM variant WHERE platform=? AND kind='song' AND original=?",(platform,track)).fetchone()
        if not row:raise RuntimeError("Catalog sample missing: "+platform)
        started=time.monotonic()
        r=resolve_local(track,json.loads(row[0]),path=sys.argv[1],platform=platform,quality="128k")
        if not r or not valid_result(Result(Status.OK,r.get("url"),r.get("quality"),r.get("expires_in",0))):
            raise RuntimeError("Native socket sample failed: "+platform)
        print("NATIVE_SOCKET_OK",platform,round((time.monotonic()-started)*1000),"ms",flush=True)
PY
cd "$root"
changed=1
for file in "${files[@]}"; do install -m 0644 "server/$file" "$api/$file"; done
(cd /opt/musicxstudio && runuser -u musicxstudio -- /opt/musicxstudio/venv/bin/python -c 'import server.app')
install -d -m 0755 "$(dirname "$drop")"
cat >"$drop" <<EOF
[Unit]
Wants=$new
After=$new
[Service]
Environment=STUDIO_LX_PLAYBACK=1
Environment=STUDIO_LX_SOCKET=$socket
EOF
systemctl daemon-reload
systemctl restart musicxstudio
for i in $(seq 1 40); do
  if curl -fsS --max-time 3 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .25
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
python3 - <<'PY'
import json,time,urllib.request
from server.engine_contract import Result,Status,valid_result
samples={"wy":"3460493895","kw":"102428","kg":"1108314197"}
for platform,track in samples.items():
    start=time.monotonic()
    with urllib.request.urlopen(f"http://127.0.0.1:8734/api/v1/playback/{platform}/{track}?quality=128k",timeout=25) as resp:
        r=json.load(resp)
    if r.get("provider")!="studio-lx" or r.get("track_id")!=track or r.get("resolved_source")!=platform or not valid_result(Result(Status.OK,r.get("url"),r.get("quality"),r.get("expires_in",0))):
        raise RuntimeError("Native API sample failed: "+platform)
    print("NATIVE_API_OK",platform,round((time.monotonic()-start)*1000),"ms",flush=True)
PY
systemctl enable "$new"
# Keep the previous files/configuration available for rollback but stop execution.
systemctl stop "$old"
if [[ "$old_enabled" == enabled ]]; then systemctl disable "$old"; fi
systemctl is-active --quiet "$host"
systemctl is-active --quiet "$new"
systemctl is-active --quiet musicxstudio
echo "NATIVE_LX_PRODUCTION_OK revision=$revision"
echo "Backup: $backup"
echo "QQ catalog sample unavailable; device acceptance still required."
