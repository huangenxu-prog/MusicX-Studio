#!/usr/bin/env bash
# Promote the audited metadata bridge and add cover/lyric API; rollback on any failure.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
stage=/opt/musicxstudio/metadata-audit.YWKsui
api=/opt/musicxstudio/server
bridge=musicxstudio-metadata-bridge
worker="$stage/official_metadata_worker.mjs"
python=/opt/musicxstudio/venv/bin/python
sock=/run/musicxstudio-metadata/query.sock
for service in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host "$bridge"; do systemctl is-active --quiet "$service"; done
test "$(git hash-object "$worker")" = e9f3bd31c7ab9c8b4089b24d30defa3428d6dbbb
test "$(git hash-object "$api/app.py")" = 8f11fce33d6e9e25e7129f4cb95aeb64edceec9d || { echo APP_BASELINE_MISMATCH; exit 1; }
test ! -e "$api/official_media.py"
test -S /run/musicxstudio-native-lx/resolve.sock
test -S "$sock"
work=$(mktemp -d /opt/musicxstudio/official-media-stage.XXXXXX)
backup=$(mktemp -d /opt/musicxstudio/official-media-backup.XXXXXX)
cp -a "$worker" "$api/app.py" "$backup/"
changed=0
finish(){
  rc=$?
  if (( rc && changed )); then
    set +e
    cp -a "$backup/official_metadata_worker.mjs" "$worker"
    cp -a "$backup/app.py" "$api/app.py"
    rm -f "$api/official_media.py"
    systemctl restart "$bridge"
    systemctl restart musicxstudio
    if systemctl is-active --quiet "$bridge" && systemctl is-active --quiet musicxstudio && systemctl is-active --quiet musicxstudio-native-lx; then echo MEDIA_ROLLBACK_OK; else echo MEDIA_ROLLBACK_CHECK_REQUIRED; fi
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "MEDIA_EXIT=$rc"
}
trap finish EXIT
python3 - "$work" <<'PY'
import base64,hashlib,json,sys,urllib.request,pathlib
root=pathlib.Path(sys.argv[1])
for name,sha in {"official_metadata_worker.mjs":"c25aae9a8ca3b63f20b0ff9c631675d2e050d841","official_media.py":"ec184983dce8a93fc54b6201ba121908b539c74f","app.py":"18ca96824c571971777bea66ac5cc045102c9b49"}.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
        blob=base64.b64decode(json.load(r)["content"])
    assert hashlib.sha1(("blob "+str(len(blob))+"\0").encode()+blob).hexdigest()==sha
    (root/name).write_bytes(blob)
    print("VERIFIED",name,flush=True)
PY
node --check "$work/official_metadata_worker.mjs"
"$python" -m py_compile "$work/"*.py
changed=1
install -m 0644 "$work/official_metadata_worker.mjs" "$worker"
systemctl restart "$bridge"
for i in $(seq 1 60); do
  if [[ -S "$sock" ]] && runuser -u musicxstudio -- env PYTHONPATH="$stage" python3 -c 'from official_metadata import request; assert request("musicSearch","wy",name="hello",page=1,limit=1)["list"]' >/dev/null 2>&1; then break; fi
  sleep .5
done
runuser -u musicxstudio -- env PYTHONPATH="$stage" python3 -c 'from official_metadata import request; assert request("musicSearch","wy",name="hello",page=1,limit=1)["list"]'
install -m 0644 "$work/official_media.py" "$api/official_media.py"
install -m 0644 "$work/app.py" "$api/app.py"
(cd /opt/musicxstudio && runuser -u musicxstudio -- "$python" -c 'import server.app')
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 3 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
"$python" - <<'PY'
import json, urllib.parse, urllib.request, time
from concurrent.futures import ThreadPoolExecutor
base="http://127.0.0.1:8734"
def get(path, params):
    start=time.monotonic()
    with urllib.request.urlopen(base+path+"?"+urllib.parse.urlencode(params),timeout=50) as r:
        return json.load(r),round((time.monotonic()-start)*1000)
def probe(p):
    tracks,_=get("/api/v1/content",dict(operation="search",platform=p,keyword="hello",limit=10,refresh="true"))
    assert tracks
    for operation in ("artwork","lyrics"):
        success=0
        for row in tracks[:3]:
            fields={"title":"title","artist":"artist","album":"album","album_id":"albumID","album_mid":"albumMid","song_id":"songId","media_mid":"strMediaMid","track_hash":"hash","duration":"duration"}
            params={k:row[v] for k,v in fields.items() if row.get(v) is not None}
            try:
                result,ms=get("/api/v1/metadata/"+operation+"/"+p+"/"+urllib.parse.quote(row["sourceID"],safe=""),params)
                valid=result.get("url","").startswith(("https://","http://")) if operation=="artwork" else bool(result.get("lyric","").strip())
                if valid:success+=1
            except (OSError,ValueError,TypeError,KeyError):pass
        print("MEDIA_API",p,operation,success,"/ 3",flush=True)
        assert success==3,(p,operation,success)
# Three-request admission limit. Run sequential platform checks, no false busy errors.
for p in ("wy","tx","kg","kw"):probe(p)
rows,ms=get("/api/v1/content",dict(operation="chart",keyword="热歌榜",limit=12,refresh="true"))
assert {x["source"] for x in rows}=={"wy","tx"}
print("EXISTING_CHART_API_OK",len(rows),ms,"ms",flush=True)
PY
for service in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host "$bridge"; do systemctl is-active --quiet "$service"; done
changed=0
echo OFFICIAL_MEDIA_PRODUCTION_OK
echo PLAYBACK_SERVICE_UNCHANGED
