#!/usr/bin/env bash
# Expand three home shelves to 24 unique entries; no API restart.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
for u in musicxstudio-album-deploy musicxstudio-content-fix musicxstudio-official-media musicxstudio-artist-fix musicxstudio-artist-expand musicxstudio-song-expand; do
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
api=/opt/musicxstudio/server
old=$(git hash-object "$api/catalog.py")
case "$old" in
a4214d5db7a2391fb6c6b9f47dad61b01aa5d18e|ce402131f50d3547376e2ba978117919030e6091|ee4c9ec745fc460ec52ff8be9a5d3800dfa6808f|7566ec90ec6e822b534819d36710578a9abc1af5) ;;
*) echo "CATALOG_BASELINE_MISMATCH=$old"; exit 1;;
esac
work=$(mktemp -d /opt/musicxstudio/shelf24-stage.XXXXXX)
trap 'rm -rf "$work"' EXIT
python3 - "$work" <<'PY'
import urllib.request,json,hashlib,base64,pathlib,sys
sha="7566ec90ec6e822b534819d36710578a9abc1af5"
with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
    b=base64.b64decode(json.load(r)["content"])
assert hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()==sha
(pathlib.Path(sys.argv[1])/"catalog.py").write_bytes(b)
print("CATALOG_VERIFIED",flush=True)
PY
"$py" -m py_compile "$work/catalog.py"
chmod 755 "$work"
chmod 644 "$work/catalog.py"
runuser -u musicxstudio -- env STUDIO_DB="$db" PYTHONPATH="$root" CATALOG_PATCH="$work/catalog.py" "$py" - <<'PY'
import os,json,time,fcntl,importlib.util
from pathlib import Path
from contextlib import closing
from server.providers import collect
spec=importlib.util.spec_from_file_location("server.catalog_candidate",os.environ["CATALOG_PATCH"])
cat=importlib.util.module_from_spec(spec)
spec.loader.exec_module(cat)
target=24
kinds=("artists","new","guess")
path=Path(os.environ["STUDIO_DB"])
with path.with_suffix(".lock").open("a") as lock:
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    with closing(cat.connect(path)) as db:
        active=cat.configs(db,"active")
        sections={}
        for kind in kinds:
            matches=[s for s in active if s["type"]==kind and s["enabled"]]
            if len(matches)!=1 or matches[0]["mode"]=="manual":raise RuntimeError("expected one automatic enabled section: "+kind)
            sections[kind]=matches[0]
        def choose(c):
            expanded=cat.compose(db,dict(c,count=max(target,len(cat.pool(db,c))+len(c["choices"]))))
            selected=[];seen=set()
            for row in expanded["items"]:
                key=(cat.norm(row.get("title")),) if c["type"]=="artists" else (cat.norm(row.get("title")),cat.norm(row.get("artist")))
                if not all(key) or key in seen:continue
                if row.get("kind")!=("artist" if c["type"]=="artists" else "song"):continue
                seen.add(key);selected.append(row)
                if len(selected)==target:break
            return dict(expanded,items=selected)
        needed=set()
        for kind,c in sections.items():
            n=len(choose(c)["items"])
            print("SHELF_POOL",kind,n,flush=True)
            if n<target:needed.update(cat.eligible(c))
        fetched=[]
        for p,f in sorted(needed):
            try:
                items=collect(p,f)
                if items:fetched.append((p,f,items));print("SHELF_SOURCE_OK",p,f,len(items),flush=True)
            except Exception as exc:print("SHELF_SOURCE_UNAVAILABLE",p,f,type(exc).__name__,flush=True)
        with db:
            db.execute("BEGIN IMMEDIATE")
            prev=db.execute("SELECT id,body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
            if not prev:raise RuntimeError("missing release")
            body=json.loads(prev["body"]);config=json.loads(prev["config"])
            for p,f,items in fetched:
                cat.ingest(db,p,f,items)
                now=int(time.time())
                db.execute("INSERT OR REPLACE INTO health VALUES(?,?,?,?,NULL)",(p,f,now,now))
            for kind,original in sections.items():
                row=db.execute("SELECT active,draft FROM section WHERE id=?",(original["id"],)).fetchone()
                if json.loads(row[0])!=original:raise RuntimeError("configuration changed")
                c=dict(original,count=target)
                result=choose(c)
                if len(result["items"])!=target:raise RuntimeError(f"{kind}: insufficient unique candidates ({len(result['items'])}); no changes committed")
                positions=[i for i,s in enumerate(body) if s["id"]==c["id"] and s["type"]==kind]
                if len(positions)!=1:raise RuntimeError("missing published section: "+kind)
                body[positions[0]]=result
                for s in config:
                    if s["id"]==c["id"]:s["count"]=target
                draft=json.loads(row[1]);draft["count"]=target
                db.execute("UPDATE section SET active=?,draft=? WHERE id=?",(cat.dump(c),cat.dump(draft),c["id"]))
                db.execute("INSERT OR REPLACE INTO refreshed VALUES(?,?)",(c["id"],int(time.time())))
                print("SHELF_READY",kind,target,flush=True)
            if cat.dump(body)!=prev["body"] or cat.dump(config)!=prev["config"]:
                rev=db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(int(time.time()),cat.dump(body),cat.dump(config))).lastrowid
            else:rev=prev["id"]
        print("SHELF_RELEASE_COMMITTED",rev,flush=True)
PY
# Future worker runs will load the new deduplication rules; the running API serves the new release from SQLite.
backup=$(mktemp -d /opt/musicxstudio/shelf24-backup.XXXXXX)
cp -a "$api/catalog.py" "$backup/"
install -m 0644 "$work/catalog.py" "$api/catalog.py.new"
mv -f "$api/catalog.py.new" "$api/catalog.py"
"$py" - <<'PY'
import json,urllib.request,unicodedata
with urllib.request.urlopen("http://127.0.0.1:8734/api/v1/home",timeout=15) as r:data=json.load(r)
def norm(s):return " ".join(unicodedata.normalize("NFKC",s or "").casefold().split())
for kind in ("artists","new","guess"):
    s=next(s for s in data["sections"] if s["type"]==kind)
    keys=[(norm(x["title"]),) if kind=="artists" else (norm(x["title"]),norm(x["artist"])) for x in s["items"]]
    assert len(keys)==len(set(keys))==24,(kind,len(keys))
    print("SHELF_API_OK",kind,len(keys),flush=True)
PY
systemctl is-active --quiet musicxstudio-native-lx
echo SHELF_24_OK
echo "BACKUP=$backup"
