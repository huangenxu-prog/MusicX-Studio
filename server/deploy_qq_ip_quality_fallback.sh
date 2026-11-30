#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
root=/opt/musicxstudio
api=$root/server
py=$root/venv/bin/python
exec 9>/run/musicxstudio-playback-deploy.lock
flock -n 9
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-native-lx
work=$(mktemp -d "$root/playback-tier-stage.XXXXXX")
backup=$(mktemp -d "$root/playback-tier-backup.XXXXXX")
changed=0
finish(){
  rc=$?
  trap - EXIT
  if (( rc && changed )); then
    set +e
    cp -a "$backup/studio_playback.py" "$api/studio_playback.py"
    systemctl restart musicxstudio
    echo PLAYBACK_TIER_ROLLBACK
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "PLAYBACK_TIER_DEPLOY_EXIT=$rc"
  exit "$rc"
}
trap finish EXIT
python3 - "$api" "$work" <<'PY'
import base64,hashlib,json,pathlib,sys,urllib.request
api,stage=map(pathlib.Path,sys.argv[1:])
def blob(b):return hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()
old="46d66e48a1b4844a093bc2ae5a4b700aa07c9d94"
target="6ebe7a7ca688a4eb950d5b2cebf4778407c3e913"
actual=blob((api/"studio_playback.py").read_bytes())
print("BASELINE studio_playback.py",actual,flush=True)
if actual not in (old,target):raise SystemExit("BASELINE_MISMATCH_NO_CHANGES")
with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+target,timeout=45) as r:
    data=base64.b64decode(json.load(r)["content"])
assert blob(data)==target
(stage/"studio_playback.py").write_bytes(data)
PY
"$py" -m py_compile "$work/studio_playback.py"
(cd "$root" && "$py" - "$work/studio_playback.py" <<'PY'
import importlib.util,sys,os
from unittest.mock import patch
spec=importlib.util.spec_from_file_location("server._playback_candidate",sys.argv[1])
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
item=dict(source="tx",sourceID="123",title="fixture")
os.environ["STUDIO_LX_PLAYBACK"]="1"
for url,quality,expiry,expected,reason in [
("https://audio.example.com/file.flac","flac",0,m.Status.OK,None),
("http://203.0.113.1/file.flac","flac",0,m.Status.ERROR,"ip_host"),
("http://8.8.8.8/file.flac","flac",0,m.Status.NO_MATCH,"ip_host"),
("http://127.0.0.1/file.flac","flac",0,m.Status.ERROR,"ip_host"),
("http://192.168.1.1/file.flac","flac",0,m.Status.ERROR,"ip_host"),
("http://8.8.8.8:8080/file.flac","flac",0,m.Status.ERROR,"port"),
("https://audio.example.com:8443/file.flac","flac",0,m.Status.ERROR,"port"),
("https://audio.example.com/file.flac","unknown",0,m.Status.ERROR,"quality"),
("https://audio.example.com/file.flac","flac",301,m.Status.ERROR,"expiry")]:
    with patch.object(m,"resolve_local",return_value=dict(url=url,quality=quality,expires_in=expiry)):
        result=m.resolve_configured_track("tx","123","flac",item)
        assert result.status==expected
        if reason:assert reason in m.rejection_reasons(m.Result(m.Status.OK,url,quality,expiry))
print("PLAYBACK_TIER_FIXTURES_OK")
PY
)
cp -a "$api/studio_playback.py" "$backup/"
changed=1
install -m 0644 "$work/studio_playback.py" "$api/studio_playback.py"
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
systemctl is-active --quiet musicxstudio-native-lx
changed=0
echo PLAYBACK_TIER_DEPLOY_OK
