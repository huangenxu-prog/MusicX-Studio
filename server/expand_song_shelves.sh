#!/usr/bin/env bash
# Expand only the new and recommendation shelves; no API restart.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
for u in musicxstudio-album-deploy musicxstudio-content-fix musicxstudio-official-media musicxstudio-artist-fix musicxstudio-artist-expand; do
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
import os,json,time,fcntl
from pathlib import Path
from contextlib import closing
from server import catalog as cat
target=12
kinds=("new","guess")
path=Path(os.environ["STUDIO_DB"])
with path.with_suffix(".lock").open("a") as lock:
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    with closing(cat.connect(path)) as db, db:
        db.execute("BEGIN IMMEDIATE")
        prev=db.execute("SELECT id,body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
        if not prev:raise RuntimeError("missing release")
        body=json.loads(prev["body"])
        config=json.loads(prev["config"])
        active=cat.configs(db,"active")
        for kind in kinds:
            matches=[s for s in active if s["type"]==kind and s["enabled"]]
            if len(matches)!=1:raise RuntimeError("expected one enabled section: "+kind)
            original=matches[0]
            if original["mode"]=="manual":raise RuntimeError("manual section; no automatic override: "+kind)
            c=dict(original,count=max(target,original["count"]))
            # Use the existing eligible feed pool and honor exclusions/pinned choices.
            # Compose up to the candidate-pool size, then fill with distinct song identities.
            expanded=cat.compose(db,dict(c,count=max(c["count"],len(cat.pool(db,c))+len(c["choices"]))))
            selected=[]; seen=set()
            for item in expanded["items"]:
                key=(cat.norm(item.get("title")),cat.norm(item.get("artist")))
                if item.get("kind")!="song" or not all(key) or key in seen:continue
                seen.add(key);selected.append(item)
                if len(selected)>=c["count"]:break
            if len(selected)<target:raise RuntimeError(f"{kind}: only {len(selected)} distinct eligible songs; transaction cancelled")
            positions=[i for i,s in enumerate(body) if s["id"]==c["id"] and s["type"]==kind]
            if len(positions)!=1:raise RuntimeError("missing published section: "+kind)
            expanded["items"]=selected
            body[positions[0]]=expanded
            for s in config:
                if s["id"]==c["id"]:s["count"]=c["count"]
            draft=json.loads(db.execute("SELECT draft FROM section WHERE id=?",(c["id"],)).fetchone()[0])
            draft["count"]=max(target,draft["count"])
            db.execute("UPDATE section SET active=?,draft=? WHERE id=?",(cat.dump(c),cat.dump(draft),c["id"]))
            db.execute("INSERT OR REPLACE INTO refreshed VALUES(?,?)",(c["id"],int(time.time())))
            print("SONG_SHELF_READY",kind,len(selected),flush=True)
        if cat.dump(body)!=prev["body"] or cat.dump(config)!=prev["config"]:
            rev=db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(int(time.time()),cat.dump(body),cat.dump(config))).lastrowid
        else:rev=prev["id"]
        print("SONG_SHELF_RELEASE",rev,flush=True)
PY
"$py" - <<'PY'
import json,urllib.request,unicodedata
with urllib.request.urlopen("http://127.0.0.1:8734/api/v1/home",timeout=15) as r:data=json.load(r)
for kind in ("new","guess"):
    s=next(s for s in data["sections"] if s["type"]==kind)
    def norm(s):return " ".join(unicodedata.normalize("NFKC",s or "").casefold().split())
    keys=[(norm(x["title"]),norm(x["artist"])) for x in s["items"]]
    assert len(keys)>=12 and len(keys)==len(set(keys)),(kind,len(keys))
    print("SONG_SHELF_API_OK",kind,len(keys),flush=True)
PY
systemctl is-active --quiet musicxstudio-native-lx
echo SONG_SHELF_EXPAND_OK
