#!/usr/bin/env bash
# Promote the verified isolated audit host to a persistent metadata-only service.
# No changes to the API, playback services, production database or iOS.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
stage=$(realpath "${1:?pass the previously audited directory}")
[[ "$stage" =~ ^/opt/musicxstudio/metadata-audit\.[A-Za-z0-9]+$ && -d "$stage/host" && -d "$stage/rpc" && -d "$stage/data" ]]
account=musicxmetadata
data="$stage/data"
host=musicxstudio-metadata-host.service
bridge=musicxstudio-metadata-bridge.service
hostfile=/etc/systemd/system/$host
bridgefile=/etc/systemd/system/$bridge
sock=/run/musicxstudio-metadata/query.sock
node=$(command -v node)
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-native-lx
test -S /run/musicxstudio-native-lx/resolve.sock
test -z "$(ss -H -ltn 'sport = :9501')"
test ! -e "$hostfile"
test ! -e "$bridgefile"
test "$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)" -ge 524288
entry=$(find "$stage/host" -maxdepth 3 -type f -name index.cjs -print -quit)
test -n "$entry"
runuser -u "$account" -- test -r "$data/config.cjs"
runuser -u "$account" -- test -w "$data/app"
echo "5eb355e46a89b92ef1d44ecd42ab427c3665251d9b9e43f1ed7fb75f8636fb3e  $stage/online-metadata_v0.4.11.alix" | sha256sum -c -
python3 - "$stage" <<'PY'
import base64,hashlib,json,sys,urllib.request,pathlib
stage=pathlib.Path(sys.argv[1])
for name,sha in {"official_metadata_worker.mjs":"e9f3bd31c7ab9c8b4089b24d30defa3428d6dbbb","official_metadata.py":"15ddaea2b9d4fbe088a017e45e07a07224a20051"}.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
        blob=base64.b64decode(json.load(r)["content"])
    assert hashlib.sha1(("blob "+str(len(blob))+"\0").encode()+blob).hexdigest()==sha
    p=stage/name
    p.write_bytes(blob)
    p.chmod(0o644)
    print("VERIFIED",name,flush=True)
PY
"$node" --check "$stage/official_metadata_worker.mjs"
python3 -m py_compile "$stage/official_metadata.py"
changed=0
cleanup(){
  rc=$?
  if (( rc && changed )); then
    set +e
    systemctl disable --now "$bridge" "$host" >/dev/null 2>&1
    rm -f "$bridgefile" "$hostfile"
    systemctl daemon-reload
    echo METADATA_STAGE_ROLLED_BACK
  fi
  echo "STAGE_EXIT=$rc"
}
trap cleanup EXIT
changed=1
cat >"$hostfile" <<EOF
[Unit]
Description=MusicX Studio official metadata host (Any Listen v0.12.1)
After=network-online.target
Wants=network-online.target
[Service]
User=$account
Group=$account
WorkingDirectory=$(dirname "$entry")
Environment=NODE_ENV=production
Environment=DATA_PATH=$data
Environment=BIND_IP=127.0.0.1
Environment=PORT=9501
ExecStart=$node $entry
Restart=on-failure
RestartSec=3
MemoryMax=512M
TasksMax=100
UMask=0077
PrivateTmp=yes
NoNewPrivileges=yes
ProtectHome=yes
StandardOutput=append:$data/metadata-service.log
StandardError=inherit
[Install]
WantedBy=multi-user.target
EOF
install -m 0600 -o "$account" -g "$account" /dev/null "$data/metadata-service.log"
cat >"$bridgefile" <<EOF
[Unit]
Description=MusicX Studio official metadata-only Unix socket
Requires=$host
After=$host
[Service]
User=$account
Group=musicxstudio
Environment=STUDIO_METADATA_DATA=$data
Environment=STUDIO_METADATA_PORT=9501
Environment=STUDIO_METADATA_RPC_PACKAGE=$stage/rpc/package.json
ExecStart=$node $stage/official_metadata_worker.mjs $sock
RuntimeDirectory=musicxstudio-metadata
RuntimeDirectoryMode=0750
UMask=0077
Restart=on-failure
RestartSec=3
MemoryMax=192M
TasksMax=40
NoNewPrivileges=yes
PrivateTmp=yes
ProtectHome=yes
ProtectSystem=strict
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl start "$host"
for i in $(seq 1 90); do
  if grep -Fq 'App initialized successfully' "$data/metadata-service.log" && curl -fsS --max-time 2 http://127.0.0.1:9501/ -o /dev/null 2>/dev/null; then break; fi
  sleep 1
done
grep -Fq 'App initialized successfully' "$data/metadata-service.log"
if grep -Fq SQLITE_CANTOPEN "$data/metadata-service.log"; then echo DATABASE_OPEN_FAILED; exit 1; fi
systemctl start "$bridge"
for i in $(seq 1 90); do
  if [[ -S "$sock" ]] && systemctl is-active --quiet "$bridge"; then break; fi
  sleep 1
done
test -S "$sock"
runuser -u musicxstudio -- python3 "$stage/official_metadata.py"
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-native-lx
systemctl is-active --quiet "$host"
systemctl is-active --quiet "$bridge"
systemctl enable "$host" "$bridge"
changed=0
echo OFFICIAL_METADATA_STAGE_OK
echo "SOCKET=$sock"
echo "PRODUCTION_GATEWAY_UNCHANGED"
