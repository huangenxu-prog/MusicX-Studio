#!/usr/bin/env bash
# Switch audited content requests only. No playback, client or upstream changes.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
api=/opt/musicxstudio/server
python=/opt/musicxstudio/venv/bin/python
drop=/etc/systemd/system/musicxstudio.service.d/98-official-metadata.conf
files=(studio_content.py official_metadata.py)
for unit in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do
  systemctl is-active --quiet "$unit"
done
test -S /run/musicxstudio-metadata/query.sock
test -S /run/musicxstudio-native-lx/resolve.sock
test ! -e "$drop"
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
work=$(mktemp -d /opt/musicxstudio/official-gateway-stage.XXXXXX)
chmod 755 "$work"
backup=$(mktemp -d /opt/musicxstudio/official-gateway-backup.XXXXXX)
for file in "${files[@]}"; do
  if [[ -f "$api/$file" ]]; then cp -a "$api/$file" "$backup/"; fi
done
changed=0
cleanup(){
  rc=$?
  if (( rc && changed )); then
    set +e
    rm -f "$drop"
    for file in "${files[@]}"; do
      if [[ -f "$backup/$file" ]]; then cp -a "$backup/$file" "$api/"; else rm -f "$api/$file"; fi
    done
    systemctl daemon-reload
    systemctl restart musicxstudio
    if systemctl is-active --quiet musicxstudio && systemctl is-active --quiet musicxstudio-native-lx; then
      echo OFFICIAL_GATEWAY_ROLLBACK_OK
    else
      echo OFFICIAL_GATEWAY_ROLLBACK_CHECK_REQUIRED
    fi
  fi
  rm -rf "$work"
  echo "BACKUP=$backup"
  echo "GATEWAY_EXIT=$rc"
}
trap cleanup EXIT
python3 - "$work" <<'PY'
import base64,hashlib,json,sys,urllib.request,pathlib
root=pathlib.Path(sys.argv[1])
for name,sha in {"official_metadata.py":"15ddaea2b9d4fbe088a017e45e07a07224a20051","studio_content.py":"2b1665194a2a979248bc38aff1b8da21b4ff4a44"}.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
        blob=base64.b64decode(json.load(r)["content"])
    assert hashlib.sha1(("blob "+str(len(blob))+"\0").encode()+blob).hexdigest()==sha
    p=root/name
    p.write_bytes(blob)
    p.chmod(0o644)
    print("VERIFIED",name,flush=True)
PY
"$python" -m py_compile "$work/"*.py
# Verify exact existing chart identities and details before any production modification.
runuser -u musicxstudio -- env PYTHONPATH="$work" "$python" - <<'PY'
import official_metadata as m
for source,ids in {"wy":("3778678","3779629","19723756"),"tx":("26","27","62")}.items():
    charts={str(x["id"]):x["name"] for x in m.chart_list(source)}
    for ident in ids:
        assert ident in charts, (source,ident,"chart not listed")
        assert m.chart_detail(source,ident,10), (source,ident,"empty chart")
        print("CHART_PREFLIGHT_OK",source,ident,charts[ident],flush=True)
PY
changed=1
for file in "${files[@]}"; do install -m 0644 "$work/$file" "$api/$file"; done
(cd /opt/musicxstudio && runuser -u musicxstudio -- "$python" -c 'import server.studio_content; import server.app')
install -d -m 0755 "$(dirname "$drop")"
cat >"$drop" <<'EOF'
[Unit]
Wants=musicxstudio-metadata-bridge.service
After=musicxstudio-metadata-bridge.service
[Service]
Environment=STUDIO_OFFICIAL_METADATA=1
Environment=STUDIO_METADATA_SOCKET=/run/musicxstudio-metadata/query.sock
EOF
systemctl daemon-reload
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
# Fresh requests, actual nonempty public API JSON, exact identities and source coverage.
"$python" - <<'PY'
import json, urllib.parse, urllib.request, time
from concurrent.futures import ThreadPoolExecutor
def get(operation,platform="all",**extra):
    params=dict(operation=operation,platform=platform,refresh="true",limit=12,**extra)
    url="http://127.0.0.1:8734/api/v1/content?"+urllib.parse.urlencode(params)
    start=time.monotonic()
    with urllib.request.urlopen(url,timeout=65) as resp: rows=json.load(resp)
    assert isinstance(rows,list) and rows,(operation,platform,"empty")
    assert all(x.get("sourceID") and x.get("source") for x in rows),(operation,platform,"missing identity")
    if platform!="all":assert all(x["source"]==platform for x in rows)
    print("PUBLIC_API_OK",operation,platform,len(rows),round((time.monotonic()-start)*1000),"ms",flush=True)
    return rows
def one(p):
    rows=get("search",p,keyword="hello")
    assert all(x.get("title") for x in rows)
    lists=get("playlists",p,keyword="流行")
    songs=get("playlist",p,identity=lists[0]["sourceID"])
    expected=lists[0].get("trackCount")
    if isinstance(expected,int) and expected>0:
        assert len(songs)==expected,(p,"playlist count differs",len(songs),expected)
with ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(one,("wy","tx","kg","kw")))
for keyword in ("热歌榜","新歌榜","飙升榜"):
    rows=get("chart",keyword=keyword)
    assert {x["source"] for x in rows}=={"wy","tx"},(keyword,"partial chart")
rows=get("genre",keyword="轻音乐")
assert {x["source"] for x in rows}=={"wy","tx","kg","kw"}, "partial genre"
PY
for unit in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do
  systemctl is-active --quiet "$unit"
done
changed=0
echo OFFICIAL_GATEWAY_PRODUCTION_OK
echo PLAYBACK_SERVICE_UNCHANGED
