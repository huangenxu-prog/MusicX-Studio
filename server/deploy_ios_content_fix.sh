#!/usr/bin/env bash
# Correct iOS metadata wire types and editorial scene queries. Preserve any album deployment outcome.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
api=/opt/musicxstudio/server
python=/opt/musicxstudio/venv/bin/python
# The album installer has its own rollback. Do not race its write or restart.
if systemctl is-active --quiet musicxstudio-album-deploy.service; then
  echo ALBUM_DEPLOY_ACTIVE_NO_CHANGES
  exit 75
fi
for s in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$s"; done
test -S /run/musicxstudio-native-lx/resolve.sock
test -S /run/musicxstudio-metadata/query.sock
old=$(git hash-object "$api/studio_content.py")
case "$old" in
  2b1665194a2a979248bc38aff1b8da21b4ff4a44|d26654e5def2c64051174f1b4a959a6fc576f0af|60f6d7a1b3f655088d82b867c650318691beb3d2) ;;
  *) echo "UNEXPECTED_CONTENT_BASELINE=$old"; exit 1;;
esac
test "$(git hash-object "$api/official_metadata.py")" = 15ddaea2b9d4fbe088a017e45e07a07224a20051
work=$(mktemp -d /opt/musicxstudio/content-fix-stage.XXXXXX)
backup=$(mktemp -d /opt/musicxstudio/content-fix-backup.XXXXXX)
cp -a "$api/official_metadata.py" "$api/studio_content.py" "$backup/"
changed=0
finish(){
  rc=$?
  if (( rc && changed )); then
    set +e
    cp -a "$backup/official_metadata.py" "$backup/studio_content.py" "$api/"
    systemctl restart musicxstudio
    if systemctl is-active --quiet musicxstudio && systemctl is-active --quiet musicxstudio-native-lx; then echo CONTENT_FIX_ROLLBACK_OK; else echo CONTENT_FIX_ROLLBACK_CHECK_REQUIRED; fi
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "CONTENT_FIX_EXIT=$rc"
}
trap finish EXIT
python3 - "$work" <<'PY'
import urllib.request,json,base64,hashlib,pathlib,sys
root=pathlib.Path(sys.argv[1])
for name,sha in {"official_metadata.py":"d2984381c0871bb9b59b61d5e93140db7464adb5","studio_content.py":"c8e0ae337d072d0371ae8087462b192236a02fed"}.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
        b=base64.b64decode(json.load(r)["content"])
    assert hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()==sha
    (root/name).write_bytes(b)
    print("VERIFIED",name,flush=True)
PY
"$python" -m py_compile "$work/"*.py
PYTHONPATH="$work" "$python" - <<'PY'
from official_metadata import song
for raw in ("42",42):
    row=song("tx",{"name":"Track","singer":"Artist","isLocal":False,"meta":{"source":"tx","musicId":"mid","songId":raw}})
    assert type(row["songId"]) is int and row["songId"]==42
print("SWIFT_WIRE_FIXTURE_OK",flush=True)
PY
# Ensure album deployment has not started again while downloading.
if systemctl is-active --quiet musicxstudio-album-deploy.service; then echo ALBUM_DEPLOY_ACTIVE_NO_CHANGES; exit 75; fi
test "$(git hash-object "$api/studio_content.py")" = "$old"
changed=1
install -m 0644 "$work/official_metadata.py" "$work/studio_content.py" "$api/"
(cd /opt/musicxstudio && runuser -u musicxstudio -- "$python" -c 'import server.studio_content; import server.app')
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
"$python" - <<'PY'
import json,urllib.parse,urllib.request,time,math,unicodedata
base="http://127.0.0.1:8734/api/v1/content"
def get(operation,platform="all",limit=50,**extra):
    start=time.monotonic()
    q=dict(operation=operation,platform=platform,limit=limit,refresh="true",**extra)
    with urllib.request.urlopen(base+"?"+urllib.parse.urlencode(q),timeout=100) as r:rows=json.load(r)
    assert isinstance(rows,list) and rows,(operation,platform,"empty")
    for row in rows:
        assert row.get("source") in ("wy","tx","kg","kw")
        assert isinstance(row.get("sourceID"),str) and row["sourceID"]
        if operation=="playlists":
            assert isinstance(row.get("name"),str)
            assert row.get("trackCount") is None or type(row["trackCount"]) is int
            continue
        assert all(isinstance(row.get(k),str) for k in ("title","artist"))
        for k in ("album","hash","albumID","pictureID","lyricID","copyrightID","strMediaMid","albumMid","artworkURL"):
            assert row.get(k) is None or isinstance(row[k],str),(operation,k)
        assert row.get("songId") is None or type(row["songId"]) is int,(operation,"songId")
        d=row.get("duration")
        assert d is None or (type(d) in (float,int) and math.isfinite(d)),(operation,"duration")
    print("IOS_WIRE_OK",operation,platform,extra.get("keyword",extra.get("identity","")),len(rows),round((time.monotonic()-start)*1000),"ms",flush=True)
    return rows
# Exact client request sizes and screenshot editorial labels.
for keyword in ("热歌榜","新歌榜","飙升榜"):get("chart",keyword=keyword)
for keyword in ("清晨醒脑","纯音乐 钢琴","华语经典金曲"):get("scene",keyword=keyword)
get("genre",keyword="欧美音乐")
rows=get("search","tx",keyword="hello")
assert any(type(x.get("songId")) is int for x in rows)
# Match the screenshot playlist title if returned by search. Never invent an ID.
def norm(x):return "".join(c for c in unicodedata.normalize("NFKC",x).casefold() if c.isalnum())
for title,keyword in (("90后回忆 | MP3时代的流行歌曲","90后回忆"),("效率加倍 | 学习工作专属轻音乐","效率加倍")):
    lists=get("playlists","tx",limit=30,keyword=keyword)
    match=next((x for x in lists if norm(x["name"])==norm(title)),None)
    if not match:
        print("SCREENSHOT_PLAYLIST_NOT_FOUND",title,"testing first matching search result",flush=True)
        match=lists[0]
    songs=get("playlist","tx",limit=100,identity=match["sourceID"])
    print("QQ_PLAYLIST_OK",match["name"],len(songs),flush=True)
PY
for s in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$s"; done
changed=0
echo CONTENT_FIX_PRODUCTION_OK
echo PLAYBACK_SERVICE_UNCHANGED
