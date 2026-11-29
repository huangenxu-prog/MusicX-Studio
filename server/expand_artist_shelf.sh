#!/usr/bin/env bash
# Update only the published artist shelf and its active/draft count; no API restart.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
for u in musicxstudio-album-deploy musicxstudio-content-fix musicxstudio-official-media musicxstudio-artist-fix; do
  if systemctl is-active --quiet "$u.service"; then echo "OTHER_DEPLOY_ACTIVE=$u"; exit 75; fi
done
pid=$(systemctl show -p MainPID --value musicxstudio.service)
[[ "$pid" -gt 1 ]]
cd "$(readlink -f "/proc/$pid/cwd")"
root=$(pwd)
db=$(python3 - "$pid" <<'PY'
import pathlib,sys
env=dict(x.split(b"=",1) for x in pathlib.Path("/proc/"+sys.argv[1]+"/environ").read_bytes().split(b"\0") if b"=" in x)
p=pathlib.Path(env.get(b"STUDIO_DB",b"state/studio.db").decode())
print(p.resolve())
PY
)
[[ -f "$db" ]]
py=/opt/musicxstudio/venv/bin/python
runuser -u musicxstudio -- env STUDIO_DB="$db" PYTHONPATH="$root" "$py" - <<'PY'
import json,time,fcntl,hashlib
from pathlib import Path
from contextlib import closing
from server import catalog as cat
from server.providers import collect
import os
target=12
path=Path(os.environ["STUDIO_DB"])
with path.with_suffix(".lock").open("a") as lock:
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    with closing(cat.connect(path)) as db:
        sections=[c for c in cat.configs(db,"active") if c["type"]=="artists" and c["enabled"]]
        if len(sections)!=1:raise RuntimeError("expected one enabled artist section")
        original=sections[0]
        if original["mode"]=="manual":raise RuntimeError("manual artist selection; no automatic override")
        c=dict(original,count=target)
        rows=cat.compose(db,c)["items"]
        print("ARTIST_POOL_BEFORE",len(rows),flush=True)
        fetched=[]
        if len(rows)<target:
            for p,f in cat.eligible(c):
                try:
                    items=collect(p,f)
                    if items:
                        fetched.append((p,f,items))
                        print("ARTIST_SOURCE_OK",p,len(items),flush=True)
                except Exception as exc:
                    print("ARTIST_SOURCE_UNAVAILABLE",p,type(exc).__name__,flush=True)
        with db:
            db.execute("BEGIN IMMEDIATE")
            row=db.execute("SELECT active,draft FROM section WHERE id=?",(c["id"],)).fetchone()
            if json.loads(row[0])!=original:raise RuntimeError("configuration changed")
            for p,f,items in fetched:
                cat.ingest(db,p,f,items)
                now=int(time.time())
                db.execute("INSERT OR REPLACE INTO health VALUES(?,?,?,?,NULL)",(p,f,now,now))
            artist_section=cat.compose(db,c)
            names=[cat.norm(x["title"]) for x in artist_section["items"]]
            if len(names)!=target or len(set(names))!=target:raise RuntimeError("not enough unique artists; no changes saved")
            previous=db.execute("SELECT id,body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
            if not previous:raise RuntimeError("missing release")
            body=json.loads(previous["body"])
            matches=[i for i,s in enumerate(body) if s["id"]==c["id"] and s["type"]=="artists"]
            if len(matches)!=1:raise RuntimeError("missing artist section")
            body[matches[0]]=artist_section
            config=json.loads(previous["config"])
            for s in config:
                if s["id"]==c["id"]:s["count"]=target
            draft=json.loads(row[1])
            draft["count"]=target
            db.execute("UPDATE section SET active=?,draft=? WHERE id=?",(cat.dump(c),cat.dump(draft),c["id"]))
            db.execute("INSERT OR REPLACE INTO refreshed VALUES(?,?)",(c["id"],int(time.time())))
            if cat.dump(body)!=previous["body"] or cat.dump(config)!=previous["config"]:
                rev=db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(int(time.time()),cat.dump(body),cat.dump(config))).lastrowid
            else:rev=previous["id"]
            print("ARTIST_RELEASE_OK",rev,len(names),flush=True)
PY
"$py" - <<'PY'
import json,urllib.request,unicodedata
with urllib.request.urlopen("http://127.0.0.1:8734/api/v1/home",timeout=15) as r:data=json.load(r)
sections=[s for s in data["sections"] if s["type"]=="artists"]
assert len(sections)==1
names=[" ".join(unicodedata.normalize("NFKC",i["title"]).casefold().split()) for i in sections[0]["items"]]
assert len(names)==len(set(names))==12,names
print("ARTIST_HOME_12_OK",flush=True)
PY
systemctl is-active --quiet musicxstudio-native-lx
echo ARTIST_EXPAND_OK
