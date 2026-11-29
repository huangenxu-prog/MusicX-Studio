#!/usr/bin/env bash
# Install only the hot-search publication path. Playback, native LX and audit stay unchanged.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
root=/opt/musicxstudio
api=$root/server
py=$root/venv/bin/python
db=/var/lib/musicxstudio/studio.db
exec 9>/run/musicxstudio-hot-search-deploy.lock
flock -n 9
for unit in musicxstudio-update musicxstudio-lx-audit; do
  if systemctl is-active --quiet "$unit.service"; then echo "BUSY=$unit NO_CHANGES"; exit 75; fi
done
systemctl is-active --quiet musicxstudio.service
systemctl is-active --quiet musicxstudio-native-lx.service
test -f "$db"
work=$(mktemp -d "$root/hot-search-stage.XXXXXX")
backup=$(mktemp -d "$root/hot-search-backup.XXXXXX")
changed=0
finish(){
  rc=$?
  if (( rc && changed )); then
    set +e
    cp -a "$backup/app.py" "$backup/worker.py" "$api/"
    if [[ -f "$backup/hot_search.py" ]]; then cp -a "$backup/hot_search.py" "$api/"; else rm -f "$api/hot_search.py"; fi
    systemctl restart musicxstudio
    echo HOT_SEARCH_FILE_ROLLBACK
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "HOT_SEARCH_EXIT=$rc"
}
trap finish EXIT
python3 - "$api" "$work" <<'PY'
import hashlib,json,base64,pathlib,sys,urllib.request
api,work=map(pathlib.Path,sys.argv[1:])
files={"app.py":("ddac82118fa3295150e0c60c5f1f7f532eb2faaa","b3503091f9a7ea8c57582379d14a2c5c63a42f65"),
"worker.py":("93244f4b711a61275ccad33450e29c1ec9e90dbc","4eda9403efac64fd1ae93f7e934052e5243893a7"),
"hot_search.py":("e05fd1e875b6b2976f045264e72f0f1ba774a2f6",None)}
# Correct exact known worker baseline from the audited repository tree.
files["worker.py"]=(files["worker.py"][0],"4eda9403efab64fd1ae93f7e934052e5243893a7")
def sha(b):return hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()
for name,(new,old) in files.items():
    path=api/name
    actual=sha(path.read_bytes()) if path.exists() else None
    if actual not in (new,old):raise SystemExit("BASELINE_MISMATCH "+name+" "+str(actual))
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+new,timeout=45) as r:
        data=base64.b64decode(json.load(r)["content"])
    assert sha(data)==new
    (work/name).write_bytes(data)
    print("VERIFIED",name,flush=True)
PY
"$py" -m py_compile "$work/"*.py
mkdir "$work/server"
cp -a "$api/"*.py "$work/server/"
cp "$work/"*.py "$work/server/"
(cd "$work" && "$py" - <<'PY'
import tempfile
from unittest.mock import patch
from server import catalog as c, hot_search as h
with tempfile.TemporaryDirectory() as d:
    db=c.connect(d+"/test.db")
    assert h.read(db)==[]
    with patch("server.providers.request",side_effect=[{"result":{"hots":[{"first":"夜曲"},{"first":"晴天"},{"first":"后来"}]}},{"data":{"hotkey":[{"k":"夜曲"},{"k":"十年"},{"k":"海阔天空"}]}}]):
        assert h.refresh(db)==["夜曲","晴天","十年","后来","海阔天空"]
    db.execute("UPDATE hot_search SET attempt=0");db.commit()
    with patch("server.providers.request",side_effect=OSError("offline")):
        assert h.refresh(db)==["夜曲","晴天","十年","后来","海阔天空"]
    db.close()
print("HOT_SEARCH_FIXTURES_OK")
PY
)
# Prevent a concurrent catalogue worker from reading a partially installed package.
runuser -u musicxstudio -- touch "${db%.db}.lock"
exec 8<>"${db%.db}.lock"
flock -n 8 || { echo CATALOG_WORKER_BUSY_NO_CHANGES; exit 75; }
cp -a "$api/app.py" "$api/worker.py" "$backup/"
if [[ -e "$api/hot_search.py" ]]; then cp -a "$api/hot_search.py" "$backup/"; fi
changed=1
for f in app.py worker.py hot_search.py; do install -m 0644 "$work/$f" "$api/$f"; done
(cd "$root" && runuser -u musicxstudio -- "$py" -c 'import server.app,server.worker,server.hot_search')
flock -u 8
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
# Fetch once immediately; the normal worker subsequently refreshes daily.
(cd "$root" && runuser -u musicxstudio -- env STUDIO_DB="$db" "$py" - <<'PY'
from contextlib import closing
from server import catalog as c, hot_search as h
with closing(c.connect()) as db:
    words=h.refresh(db)
    print("HOT_SEARCH_COUNT="+str(len(words)),flush=True)
    if len(words)<5:print("HOT_SEARCH_UPSTREAM_INCOMPLETE",flush=True)
PY
)
"$py" - <<'PY'
import urllib.request,json
with urllib.request.urlopen("http://127.0.0.1:8734/api/v1/home",timeout=15) as r: obj=json.load(r)
assert isinstance(obj["sections"],list)
assert isinstance(obj["hotSearch"],list) and len(obj["hotSearch"])<=5
print("HOME_FEED_OK")
PY
systemctl is-active --quiet musicxstudio-native-lx.service
changed=0
echo HOT_SEARCH_SERVER_OK
