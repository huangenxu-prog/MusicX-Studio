#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
root=/opt/musicxstudio
api=$root/server
py=$root/venv/bin/python
db=/var/lib/musicxstudio/studio.db
unit=musicxstudio-home-topics-initial
exec 9>/run/musicxstudio-home-topics-deploy.lock
flock -n 9
for u in musicxstudio musicxstudio-native-lx; do systemctl is-active --quiet "$u.service"; done
for u in "$unit" musicxstudio-lx-audit musicxstudio-content-fix musicxstudio-album-deploy; do
  if systemctl is-active --quiet "$u.service"; then echo "BUSY=$u NO_CHANGES"; exit 75; fi
done
test -f "$db"
exec 8<>"${db%.db}.lock"
flock -n 8 || { echo CATALOG_WORKER_BUSY_NO_CHANGES; exit 75; }
work=$(mktemp -d "$root/home-topics-stage.XXXXXX")
backup=$(mktemp -d "$root/home-topics-backup.XXXXXX")
changed=0
finish(){
  rc=$?
  trap - EXIT
  if (( rc && changed )); then
    set +e
    for f in catalog.py providers.py worker.py home_topics.py home_topics_refresh.py lx_metadata_collect.py; do
      if [[ -f "$backup/$f" ]]; then cp -a "$backup/$f" "$api/$f"; else rm -f "$api/$f"; fi
    done
    systemctl restart musicxstudio
    echo HOME_TOPICS_SOURCE_ROLLBACK
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "HOME_TOPICS_DEPLOY_EXIT=$rc"
  exit "$rc"
}
trap finish EXIT
python3 - "$api" "$work" <<'PY'
import base64,hashlib,json,pathlib,sys,urllib.request
api,work=map(pathlib.Path,sys.argv[1:])
files={
"catalog.py":("90aa76db9b3d1db385f616bb90733dad254a4057",{"7566ec90ec6e822b534819d36710578a9abc1af5","1cd58e6628613903efd888135642c01c79abb0c1","2ebed4169d12f4e7eac6cab3e759ed5f10ddafc9"}),
"providers.py":("b1dffc05c070b9300ea6f37507e35a660f142eda",{"ca1b175ddf31d132214e9a3dbe36038c1d8d9b8a","58b122f284bf280de219adac9c9517121399bdf5"}),
"worker.py":("c0a3b3c089b10a9f8c0f2a8360ec9b7cf7f51aef",{"93244f4b711a61275ccad33450e29c1ec9e90dbc"}),
"home_topics.py":("746cc4da41f180ced0e66f102ae1861cbbb382d8",{None,"78d1fd43a3ac8a57896938f882bb0b763ea90040"}),
"home_topics_refresh.py":("4d9c32312518d0c008cf32dff00fd38f44725d65",{None}),
"lx_metadata_collect.py":("eeb379274cc8ecfc04bc02383acf94300b574ff3",{None}),
}
def blob(data):return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
mismatches=[]
for name,(new,old) in files.items():
    path=api/name
    actual=blob(path.read_bytes()) if path.exists() else None
    if actual not in old|{new}:mismatches.append((name,actual))
    print("BASELINE",name,actual,flush=True)
if mismatches:
    for name,actual in mismatches:print("BASELINE_MISMATCH",name,actual,flush=True)
    raise SystemExit("BASELINE_CHECK_FAILED_NO_CHANGES")
for name,(new,old) in files.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+new,timeout=45) as r:
        data=base64.b64decode(json.load(r)["content"])
    if blob(data)!=new:raise ValueError("HASH_MISMATCH "+name)
    (work/name).write_bytes(data)
    print("VERIFIED",name,flush=True)
PY
"$py" -m py_compile "$work/"*.py
mkdir "$work/server"
cp -a "$api/"*.py "$work/server/"
cp "$work/"*.py "$work/server/"
(cd "$work" && "$py" - <<'PY'
import json,tempfile
from unittest.mock import patch
from server import catalog as c,home_topics as h,home_topics_refresh as r,providers as p
assert p.wy_song({'id':1,'name':'test','artists':[{'name':'artist'}],'album':{'id':2,'name':'album'},'duration':180000})['sourceID']=='1'
assert p.song_metadata('tx',{'songid':123})['songId']==123
with tempfile.TemporaryDirectory() as d:
    db=c.connect(d+"/test.db");c.init(db)
    before=c.configs(db,"active")
    old=[{"id":"new","type":"new","name":"原有栏目","items":[{"id":"keep","title":"原有内容"}]}]
    with db:db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(1,c.dump(old),c.dump(before)))
    def collect(p,f):
        kind=next((v[2] for v in h.TOPICS.values() if v[1]==f),"playlist")
        return [dict(source=p,sourceID="123",kind=kind,title="测试 "+f,artist="歌手",album="专辑")]
    with patch("server.providers.collect",side_effect=collect),patch("server.home_topics_refresh.time.sleep"):
        r.initial(db)
    body=json.loads(db.execute("SELECT body FROM release ORDER BY id DESC LIMIT 1").fetchone()[0])
    assert body[:1]==old and len(body)==12
    assert len(c.configs(db,"active"))==23
    assert [x for x in c.configs(db,"active") if x["id"] in {v["id"] for v in before}]==before
    full=dict(source="wy",sourceID="999",kind="album",title="full",artist="a",homeFullAlbum=True,tracks=[{"sourceID":"1"},{"sourceID":"2"}])
    with db:
        rid=c.record(db,full)
        c.record(db,dict(full,homeFullAlbum=False,tracks=[{"sourceID":"1"}]))
    assert len(c.materialize(db,rid,["wy"])["tracks"])==2
    db.close()
print("HOME_TOPICS_FIXTURES_OK",flush=True)
PY
)
for f in catalog.py providers.py worker.py home_topics.py home_topics_refresh.py lx_metadata_collect.py; do
  if [[ -f "$api/$f" ]]; then cp -a "$api/$f" "$backup/"; fi
done
changed=1
install -m 0644 "$work/"*.py "$api/"
(cd "$root" && runuser -u musicxstudio -- "$py" -c 'import server.catalog,server.providers,server.worker,server.home_topics_refresh')
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
systemctl is-active --quiet musicxstudio-native-lx
flock -u 8
systemd-run --unit="$unit" --collect --uid=musicxstudio --working-directory="$root" --setenv="STUDIO_DB=$db" --property=RuntimeMaxSec=1800 "$py" -u -m server.home_topics_refresh
changed=0
echo HOME_TOPICS_DEPLOY_OK
echo HOME_TOPICS_INITIAL_STARTED
