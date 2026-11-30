#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
root=/opt/musicxstudio
api=$root/server
py=$root/venv/bin/python
db=/var/lib/musicxstudio/studio.db
unit=musicxstudio-home-albums-refresh
exec 9>/run/musicxstudio-home-topics-deploy.lock
flock -n 9
for u in musicxstudio musicxstudio-native-lx; do systemctl is-active --quiet "$u.service"; done
for u in "$unit" musicxstudio-home-topics-initial musicxstudio-lx-audit; do
  if systemctl is-active --quiet "$u.service"; then echo "BUSY=$u NO_CHANGES"; exit 75; fi
done
exec 8<>"${db%.db}.lock"
flock -n 8 || { echo CATALOG_WORKER_BUSY_NO_CHANGES; exit 75; }
work=$(mktemp -d "$root/home-albums-stage.XXXXXX")
backup=$(mktemp -d "$root/home-albums-backup.XXXXXX")
changed=0
finish(){
  rc=$?
  trap - EXIT
  if (( rc && changed )); then
    set +e
    for f in catalog.py providers.py home_topics.py home_topics_album_refresh.py; do
      if [[ -f "$backup/$f" ]]; then cp -a "$backup/$f" "$api/$f"; else rm -f "$api/$f"; fi
    done
    systemctl restart musicxstudio
    echo HOME_ALBUM_SOURCE_ROLLBACK
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "HOME_ALBUM_DEPLOY_EXIT=$rc"
  exit "$rc"
}
trap finish EXIT
python3 - "$api" "$work" <<'PY'
import base64,hashlib,json,pathlib,sys,urllib.request
api,work=map(pathlib.Path,sys.argv[1:])
files={
"catalog.py":("d3f8c04f226ea9275bd40562c7a522920a149303",{"90aa76db9b3d1db385f616bb90733dad254a4057"}),
"providers.py":("177f949a33e7c824db625f5c719c21ca34f24ed5",{"b1dffc05c070b9300ea6f37507e35a660f142eda"}),
"home_topics.py":("e2b594624b98e8cd607f8b90ce5baf46ece43e37",{"746cc4da41f180ced0e66f102ae1861cbbb382d8"}),
"home_topics_album_refresh.py":("79885e7085bef88118002dde95b2630bec8dc138",{None}),
}
def blob(data):return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
bad=[]
for name,(new,old) in files.items():
    path=api/name
    actual=blob(path.read_bytes()) if path.exists() else None
    if actual not in old|{new}:bad.append((name,actual))
    print("BASELINE",name,actual,flush=True)
if bad:
    for name,actual in bad:print("BASELINE_MISMATCH",name,actual,flush=True)
    raise SystemExit("BASELINE_CHECK_FAILED_NO_CHANGES")
for name,(new,old) in files.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+new,timeout=45) as r:
        data=base64.b64decode(json.load(r)["content"])
    if blob(data)!=new:raise ValueError("HASH_MISMATCH "+name)
    (work/name).write_bytes(data)
PY
"$py" -m py_compile "$work/"*.py
mkdir "$work/server"
cp -a "$api/"*.py "$work/server/"
cp "$work/"*.py "$work/server/"
(cd "$work" && "$py" - <<'PY'
from unittest.mock import patch
import tempfile,json
from server import catalog as c,home_topics as h,home_topics_album_refresh as r
def album(platform,rid):
    return dict(source=platform,sourceID=rid,kind="album",title=platform+rid,artist="artist",homeFullAlbum=True,tracks=[dict(source=platform,sourceID=rid+"song",kind="song",title=rid,artist="artist")])
def board(platform,feed):
    return [{"tracks":[{"albumID":str(i) if platform=="wy" else "qqmid"+str(i)} for i in range(1,81)]}]
def load_wy(rid):
    if int(rid)>53: return album("wy",rid)
    raise ValueError("unavailable")
with patch("server.providers.board",side_effect=board) as b,patch.object(h,"netease_album",side_effect=load_wy) as wy,patch.object(h,"qq_album",side_effect=lambda rid:album("tx",rid)) as tx:
    rows=h.albums()
    assert len(rows)==12 and wy.call_count==60 and tx.call_count==5
    assert [x["source"] for x in rows]==["wy"]*7+["tx"]*5
with patch("server.providers.board",side_effect=board) as b,patch.object(h,"netease_album",side_effect=lambda rid:album("wy",rid)) as wy,patch.object(h,"qq_album") as tx:
    assert len(h.albums())==12 and wy.call_count==12 and b.call_count==1 and tx.call_count==0
with tempfile.TemporaryDirectory() as d:
    db=c.connect(d+"/test.db");c.init(db);h.seed(db)
    cfg=c.defaults("home_hot_albums",99);cfg["platforms"]=["wy"]
    before=[{"id":"new","type":"new","name":"原有","items":[{"id":"keep","title":"保留"}]}]
    with db:
        db.execute("UPDATE section SET draft=?,active=? WHERE id=?",(c.dump(cfg),c.dump(cfg),cfg["id"]))
        db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(1,c.dump(before),c.dump([cfg])))
    with patch.object(h,"albums",return_value=rows):r.refresh(db)
    body=json.loads(db.execute("SELECT body FROM release ORDER BY id DESC LIMIT 1").fetchone()[0])
    assert body[0]==before[0] and len(body[1]["items"])==12
    assert [x["source"] for x in body[1]["items"]]==["wy"]*7+["tx"]*5
    assert all(x.get("detailID") for x in body[1]["items"])
    db.close()
print("HOME_ALBUM_FIXTURES_OK",flush=True)
PY
)
for f in catalog.py providers.py home_topics.py home_topics_album_refresh.py; do
  if [[ -f "$api/$f" ]]; then cp -a "$api/$f" "$backup/"; fi
done
changed=1
install -m 0644 "$work/"*.py "$api/"
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
systemctl is-active --quiet musicxstudio-native-lx
flock -u 8
systemd-run --unit="$unit" --collect --uid=musicxstudio --working-directory="$root" --setenv="STUDIO_DB=$db" --property=RuntimeMaxSec=3600 "$py" -u -m server.home_topics_album_refresh
changed=0
echo HOME_ALBUM_DEPLOY_OK
