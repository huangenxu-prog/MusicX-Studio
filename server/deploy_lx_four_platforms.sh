#!/bin/bash
# Promote the exact four-platform stage-tested revision. No database migration.
set -Eeuo pipefail
umask 022
cd /opt/musicxstudio/lx/studio-repo
[[ $(id -u) == 0 ]]
revision=124ce409b6ac0f057c1f4458ff4d05679adc909e
git cat-file -e "$revision^{commit}"
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
socket=/run/musicxstudio-lx/resolve.sock
db=/var/lib/musicxstudio/lx-private/inventory.db
bundle=/opt/musicxstudio/lx/engine.js
api_dir=/opt/musicxstudio/server
release=/opt/musicxstudio/lx/releases/$revision
worker_drop=/etc/systemd/system/musicxstudio-lx.service.d/95-four-platforms.conf
api_drop=/etc/systemd/system/musicxstudio.service.d/95-four-platforms.conf
if [[ -e "$worker_drop" || -e "$api_drop" || -e "$release" ]]; then
  echo "Four-platform release/configuration already exists; inspect before redeployment"; exit 1
fi
backup=$(mktemp -d /opt/musicxstudio/four-platform-backup.XXXXXX)
chmod 0700 "$backup"
files=(app.py lx_ipc.py lx_catalog_metadata.py engine_contract.py studio_playback.py)
mkdir "$backup/server"
for file in "${files[@]}"; do
  if [[ -e "$api_dir/$file" ]]; then cp -a "$api_dir/$file" "$backup/server/"; fi
done
systemctl cat musicxstudio >"$backup/api.unit"
systemctl cat musicxstudio-lx >"$backup/worker.unit"
changed=0
rollback() {
  rc=$?
  if (( rc != 0 )); then
    echo "Deployment failed (exit $rc)"
    if (( changed )); then
      set +e
      systemctl stop musicxstudio
      rm -f "$worker_drop" "$api_drop"
      for file in "${files[@]}"; do
        if [[ -e "$backup/server/$file" ]]; then
          cp -a "$backup/server/$file" "$api_dir/$file"
        else
          rm -f "$api_dir/$file"
        fi
      done
      systemctl daemon-reload
      systemctl restart musicxstudio-lx
      systemctl restart musicxstudio
      if systemctl is-active --quiet musicxstudio-lx && systemctl is-active --quiet musicxstudio; then
        echo "ROLLBACK_SERVICES_ACTIVE"
      else
        echo "ROLLBACK_REQUIRES_ATTENTION"
      fi
    fi
    echo "Backup: $backup"
  fi
}
trap rollback EXIT
# Freeze the successful stage implementation independently of future git pulls.
install -d -m 0755 "$release"
git archive "$revision" server lx-engine MusicX/Resources/BundledLXSources.json | tar -x -C "$release"
cd "$release"
python3 -m compileall -q server
node --check lx-engine/probe-live.mjs
fps="$(python3 -c 'from server.lx_acceptance_matrix import sources; s=sources(); assert len(s)==9 and sum(len(p) for _,_,p in s)==28; print(",".join(m["fingerprint"] for m,_,_ in s))')"
test -s "$db"
test -s "$bundle"
# Existing home endpoint must be available before the update.
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
changed=1
for file in "${files[@]}"; do install -m 0644 "$release/server/$file" "$api_dir/$file"; done
(cd /opt/musicxstudio && runuser -u musicxstudio -- /opt/musicxstudio/venv/bin/python -c 'import server.app')
install -d -m 0755 "$(dirname "$worker_drop")" "$(dirname "$api_drop")"
cat >"$worker_drop" <<EOF
[Service]
WorkingDirectory=$release
ExecStart=
ExecStart=/usr/bin/python3 -m server.lx_local_worker $db $bundle $socket $fps
MemoryMax=384M
TasksMax=96
EOF
cat >"$api_drop" <<EOF
[Service]
Environment=STUDIO_LX_PLAYBACK=1
Environment=STUDIO_LX_SOCKET=$socket
EOF
systemctl daemon-reload
systemctl restart musicxstudio-lx
for i in $(seq 1 40); do [[ -S "$socket" ]] && break; sleep 0.25; done
test -S "$socket"
systemctl is-active --quiet musicxstudio-lx
systemctl restart musicxstudio
for i in $(seq 1 40); do
  if curl -fsS --max-time 3 http://127.0.0.1:8734/api/v1/home -o /dev/null; then break; fi
  sleep 0.25
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
python3 - <<'PY'
import json,time,urllib.request
from urllib.parse import urlsplit
samples={"wy":"3460493895","tx":"0001oIjs0YFIf7","kw":"102428","kg":"1108314197"}
count=0
for platform,song in samples.items():
    started=time.monotonic()
    try:
        with urllib.request.urlopen("http://127.0.0.1:8734/api/v1/playback/"+platform+"/"+song,timeout=24) as response:
            r=json.load(response)
        ok=(r.get("provider")=="studio-lx" and r.get("resolved_source")==platform and
            r.get("track_id")==song and urlsplit(r.get("url","")).scheme=="https")
        print(json.dumps(dict(platform=platform,ok=ok,ms=round((time.monotonic()-started)*1000))),flush=True)
        count+=int(ok)
    except Exception as exc:
        print(json.dumps(dict(platform=platform,ok=False,error=type(exc).__name__,http=getattr(exc,"code",None))),flush=True)
print("PRODUCTION_API_SUMMARY",count,"/",len(samples),flush=True)
if count!=len(samples):raise SystemExit(1)
PY
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
changed=0
echo "PRODUCTION_DEPLOY_COMPLETE"
echo "Release: $revision"
echo "Backup: $backup"
