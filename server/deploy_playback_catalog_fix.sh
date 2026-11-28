#!/bin/bash
set -Eeuo pipefail
cd /opt/musicxstudio/lx/studio-repo
[[ $(id -u) == 0 ]]
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
api=/opt/musicxstudio/server
backup=$(mktemp -d /opt/musicxstudio/catalog-fix-backup.XXXXXX)
chmod 700 "$backup"
for file in app.py studio_playback.py; do cp -a "$api/$file" "$backup/"; done
changed=0
rollback() {
  rc=$?
  if (( rc != 0 && changed )); then
    set +e
    cp -a "$backup/app.py" "$backup/studio_playback.py" "$api/"
    systemctl restart musicxstudio
    echo "ROLLED_BACK: $backup"
  fi
}
trap rollback EXIT
python3 -m py_compile server/app.py server/studio_playback.py
changed=1
for file in app.py studio_playback.py; do install -m 0644 "server/$file" "$api/$file"; done
(cd /opt/musicxstudio && runuser -u musicxstudio -- /opt/musicxstudio/venv/bin/python -c 'import server.app')
systemctl restart musicxstudio
for i in $(seq 1 40); do
  if curl -fsS --max-time 3 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep 0.25
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
changed=0
echo "LX_METADATA_ADAPTER_UPDATED"
echo "Backup: $backup"
