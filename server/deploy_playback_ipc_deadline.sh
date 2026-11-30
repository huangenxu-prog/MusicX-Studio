#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
root=/opt/musicxstudio
api=$root/server
py=$root/venv/bin/python
exec 9>/run/musicxstudio-playback-deploy.lock
flock -n 9
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-native-lx
work=$(mktemp -d "$root/playback-stage.XXXXXX")
backup=$(mktemp -d "$root/playback-backup.XXXXXX")
changed=0
finish(){
  rc=$?
  trap - EXIT
  if (( rc && changed )); then
    set +e
    for f in app.py lx_ipc.py; do cp -a "$backup/$f" "$api/$f"; done
    systemctl restart musicxstudio
    echo PLAYBACK_ROLLBACK
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "PLAYBACK_DEPLOY_EXIT=$rc"
  exit "$rc"
}
trap finish EXIT
mkdir "$work/server"
cp -a "$api/"*.py "$work/server/"
python3 - "$api" "$work/server" <<'PY'
import base64,hashlib,json,pathlib,sys,urllib.request
api,stage=map(pathlib.Path,sys.argv[1:])
files={
"app.py":("d5d87e0d53e53b9abca5a916d7b8e2096cbe5384","ddac82118fa3295150e0c60c5f1f7f532eb2faaa"),
"lx_ipc.py":("aab8700e17e8e8cc6e01db6564d2071e10e73f85","aee0626de36d3df633cffcc6b4b949d8d728f97d"),
"test_playback_ipc_deadline.py":("f2daccf1aa513ea0d13e763ee12409819f90929e",None),
}
def blob(b):return hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()
bad=[]
for name,(target,old) in files.items():
    p=api/name
    actual=blob(p.read_bytes()) if p.exists() else None
    print("BASELINE",name,actual,flush=True)
    if actual not in (old,target):bad.append(name)
if bad:raise SystemExit("BASELINE_MISMATCH_NO_CHANGES "+",".join(bad))
for name,(target,old) in files.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+target,timeout=45) as r:
        data=base64.b64decode(json.load(r)["content"])
    assert blob(data)==target,name
    (stage/name).write_bytes(data)
PY
(cd "$work" && "$py" -m unittest server.test_playback_ipc_deadline -v)
(cd "$work" && STUDIO_DB="$work/test.db" STUDIO_LX_PLAYBACK=1 "$py" - <<'PY'
from unittest.mock import patch
from fastapi import HTTPException
from server import app as a,catalog as c
db=c.connect();c.init(db);db.close()
for p in ("wy","tx","kw","kg"):
    target="server.lx_ipc.resolve_local" if p=="wy" else "server.studio_playback.resolve_local"
    call=lambda: a.playback("123",title="fixture") if p=="wy" else a.platform_playback(p,"123",title="fixture")
    for result,status in ((TimeoutError("fixture"),503),(None,404)):
        kw={"side_effect":result} if isinstance(result,Exception) else {"return_value":result}
        with patch(target,**kw):
            try:call()
            except HTTPException as e:assert e.status_code==status,(p,e.status_code,status)
            else:raise AssertionError((p,status))
    with patch(target,return_value={"url":"https://audio.example.com/fixture.mp3","track_id":"123","resolved_source":p,"quality":"128k","expires_in":30}):
        assert call().status_code==200,p
print("PLAYBACK_HTTP_CONTRACT_OK",flush=True)
PY
)
for f in app.py lx_ipc.py; do cp -a "$api/$f" "$backup/$f"; done
changed=1
for f in app.py lx_ipc.py; do install -m 0644 "$work/server/$f" "$api/$f"; done
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
systemctl is-active --quiet musicxstudio-native-lx
changed=0
echo PLAYBACK_SERVER_DEPLOY_OK
