#!/usr/bin/env bash
set -Eeuo pipefail
# Run on the Studio host from a checkout of the tested revision.
[[ $(id -u) == 0 && -f server/studio_content.py ]]
api=/opt/musicxstudio/server
python=/opt/musicxstudio/venv/bin/python
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
backup=$(mktemp -d /opt/musicxstudio/content-refactor-backup.XXXXXX)
chmod 700 "$backup"
cp -a "$api/app.py" "$backup/"
if [[ -f "$api/studio_content.py" ]]; then cp -a "$api/studio_content.py" "$backup/"; fi
changed=0
rollback() {
  rc=$?
  if (( rc != 0 && changed )); then
    set +e
    cp -a "$backup/app.py" "$api/"
    if [[ -f "$backup/studio_content.py" ]]; then cp -a "$backup/studio_content.py" "$api/"; else rm -f "$api/studio_content.py"; fi
    systemctl restart musicxstudio
    echo "ROLLED_BACK: $backup"
  fi
}
trap rollback EXIT
"$python" -m py_compile server/app.py server/studio_content.py
changed=1
install -m 0644 server/app.py server/studio_content.py "$api/"
(cd /opt/musicxstudio && runuser -u musicxstudio -- "$python" -c 'import server.app; import server.studio_content')
systemctl restart musicxstudio
for i in $(seq 1 40); do
  if curl -fsS --max-time 3 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep 0.25
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
# 422 proves the new route is installed without hitting an upstream provider.
[[ $(curl -sS -o /dev/null -w '%{http_code}' 'http://127.0.0.1:8734/api/v1/content?operation=playlist&platform=all') == 422 ]]
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
changed=0
echo "STUDIO_CONTENT_GATEWAY_READY backup=$backup"
