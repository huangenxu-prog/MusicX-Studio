#!/usr/bin/env bash
# Local metadata-only update for iOS #254. Preserve playback, audit and other published shelves.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
root=/opt/musicxstudio
api=$root/server
py=$root/venv/bin/python
db=/var/lib/musicxstudio/studio.db
exec 9>/run/musicxstudio-ui254-deploy.lock
flock -n 9
for u in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$u.service"; done
for u in musicxstudio-album-deploy musicxstudio-content-fix musicxstudio-official-media musicxstudio-lx-audit; do
  if systemctl is-active --quiet "$u.service"; then echo "BUSY=$u NO_CHANGES"; exit 75; fi
done
# Share the worker's existing lock; never race publication or replace the database.
exec 8>"${db%.db}.lock"
flock -n 8 || { echo CATALOG_WORKER_BUSY_NO_CHANGES; exit 75; }
work=$(mktemp -d "$root/ui254-stage.XXXXXX")
backup=$(mktemp -d "$root/ui254-backup.XXXXXX")
changed=0
finish(){
  rc=$?
  trap - EXIT
  if (( rc && changed )); then
    set +e
    cp -a "$backup/"*.py "$api/"
    systemctl restart musicxstudio
    if systemctl is-active --quiet musicxstudio; then echo UI254_ROLLBACK_OK; else echo UI254_ROLLBACK_CHECK_REQUIRED; fi
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "UI254_EXIT=$rc"
  exit "$rc"
}
trap finish EXIT
python3 - "$api" "$work" <<'PY'
import base64,hashlib,json,pathlib,sys,urllib.request
api,work=map(pathlib.Path,sys.argv[1:])
files={
 "official_metadata.py":("66269534393a54a83412bc819305e7e4ac27deeb",{"d2984381c0871bb9b59b61d5e93140db7464adb5"}),
 "studio_content.py":("eeb47ad274fbb267e97e08ed875af8dfdc5cfe89",{"c8e0ae337d072d0371ae8087462b192236a02fed"}),
 "catalog.py":("1cd58e6628613903efd888135642c01c79abb0c1",{"7566ec90ec6e822b534819d36710578a9abc1af5","a4214d5db7a2391fb6c6b9f47dad61b01aa5d18e"})
}
def blob(b):return hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()
for name,(sha,old) in files.items():
    actual=blob((api/name).read_bytes())
    if actual not in old|{sha}:raise SystemExit("BASELINE_MISMATCH "+name+" "+actual)
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=40) as r:
        b=base64.b64decode(json.load(r)["content"])
    assert blob(b)==sha
    (work/name).write_bytes(b)
    print("VERIFIED",name,flush=True)
PY
"$py" -m py_compile "$work/"*.py
cp -a "$api/official_metadata.py" "$api/studio_content.py" "$api/catalog.py" "$backup/"
changed=1
install -m 0644 "$work/"*.py "$api/"
(cd "$root" && "$py" - <<'PY'
from unittest.mock import patch
from server import official_metadata as o, studio_content as s
good={"name":"Track","singer":"Artist","isLocal":False,"meta":{"source":"kg","musicId":"id_1","hash":"hash"}}
with patch.object(o,"request",return_value={"list":[{},good,None]}):
    assert [x["sourceID"] for x in o.search("kg","Track",1,30)]==["id_1"]
with patch.object(o,"search",return_value=[]),patch.object(s,"search",return_value=[{"source":"kg","sourceID":"1"}]) as fallback:
    assert s.official_query("search","kg","","夜曲",1,50)[0]["sourceID"]=="1"
    fallback.assert_called_once_with("kg","夜曲",1,30,False)
print("SEARCH_FIXTURES_OK",flush=True)
PY
)
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
"$py" - <<'PY'
import json,urllib.request,urllib.parse
q=urllib.parse.urlencode(dict(operation="search",platform="kg",keyword="夜曲",page=1,limit=30,refresh="true"))
with urllib.request.urlopen("http://127.0.0.1:8734/api/v1/content?"+q,timeout=120) as r:rows=json.load(r)
assert isinstance(rows,list) and rows,"KG_EMPTY"
assert all(x.get("source")=="kg" and isinstance(x.get("sourceID"),str) and isinstance(x.get("title"),str) for x in rows)
print("KG_SEARCH_OK",len(rows),flush=True)
PY
for u in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$u.service"; done
# Update only the requested guess shelf, preserving the other published items and drafts.
# No external I/O or global publication while holding the write transaction.
(cd "$root" && runuser -u musicxstudio -- "$py" - "$db" <<'PY'
import json,sys,time
from contextlib import closing
from server import catalog as cat
with closing(cat.connect(sys.argv[1])) as db, db:
    db.execute("BEGIN IMMEDIATE")
    row=db.execute("SELECT body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
    assert row,"NO_PUBLISHED_HOME"
    body,config=map(json.loads,row)
    active={c["id"]:c for c in cat.configs(db,"active") if c["type"]=="guess" and c["enabled"]}
    draft={c["id"]:c for c in cat.configs(db,"draft")}
    assert active,"NO_ACTIVE_GUESS_SHELF"
    for key,c in active.items():
        c["count"]=24
        d=draft.get(key)
        if d:
            d["count"]=24
            db.execute("UPDATE section SET draft=? WHERE id=?",(cat.dump(d),key))
        db.execute("UPDATE section SET active=? WHERE id=?",(cat.dump(c),key))
        fresh=cat.compose(db,c)
        old=next((x for x in body if x["id"]==key),None)
        if old is not None:
            if len(fresh["items"])>=min(24,len(old["items"])):
                old["items"]=fresh["items"]
            else:
                old["items"]=old["items"][:24]
            actual=len(old["items"])
        else:
            body.append(fresh)
            actual=len(fresh["items"])
        for cc in config:
            if cc["id"]==key:cc["count"]=24
        db.execute("INSERT OR REPLACE INTO refreshed VALUES(?,?)",(key,int(time.time())))
        print("GUESS_TARGET=24 ACTUAL="+str(actual),flush=True)
    raw=cat.dump(body);cfg=cat.dump(config)
    if raw!=row[0] or cfg!=row[1]:
        db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(int(time.time()),raw,cfg))
PY
)
changed=0
echo UI254_SERVER_OK
echo PLAYBACK_AND_AUDIT_UNCHANGED
