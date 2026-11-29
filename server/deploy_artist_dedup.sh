#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
api=/opt/musicxstudio/server
py=/opt/musicxstudio/venv/bin/python
for u in musicxstudio-album-deploy musicxstudio-content-fix musicxstudio-official-media; do
  if systemctl is-active --quiet "$u.service"; then echo "OTHER_DEPLOY_ACTIVE=$u"; exit 75; fi
done
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-native-lx
old=$(git hash-object "$api/app.py")
if [[ "$old" == b3503091f9a7ea8c57582379d14a2c5c63a42f65 ]]; then echo ALREADY_PATCHED; exit 0; fi
[[ "$old" == 18ca96824c571971777bea66ac5cc045102c9b49 ]] || { echo "APP_BASELINE_MISMATCH=$old"; exit 1; }
[[ "$(git hash-object "$api/catalog.py")" == af332653f6f388370dced5e3369d9d6933310b62 ]] || { echo CATALOG_BASELINE_MISMATCH; exit 1; }
work=$(mktemp -d /opt/musicxstudio/artist-fix-stage.XXXXXX)
backup=$(mktemp -d /opt/musicxstudio/artist-fix-backup.XXXXXX)
cp -a "$api/app.py" "$api/catalog.py" "$backup/"
changed=0
finish(){
  rc=$?
  if (( rc && changed )); then
    cp -a "$backup/app.py" "$backup/catalog.py" "$api/"
    systemctl restart musicxstudio
    echo ARTIST_FIX_ROLLBACK
  fi
  rm -rf "$work"
  echo "ARTIST_FIX_EXIT=$rc"
}
trap finish EXIT
python3 - "$work" <<'PY'
import base64,hashlib,json,pathlib,urllib.request,sys
root=pathlib.Path(sys.argv[1])
for name,sha in {"app.py":"b3503091f9a7ea8c57582379d14a2c5c63a42f65","catalog.py":"a4214d5db7a2391fb6c6b9f47dad61b01aa5d18e"}.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
        b=base64.b64decode(json.load(r)["content"])
    assert hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()==sha
    (root/name).write_bytes(b)
    print("VERIFIED",name,flush=True)
PY
"$py" -m py_compile "$work/"*.py
changed=1
install -m 0644 "$work/app.py" "$work/catalog.py" "$api/"
(cd /opt/musicxstudio && runuser -u musicxstudio -- "$py" -c 'import json; from server.app import distinct_artist_sections; rows=[{"type":"artists","items":[{"title":"A","id":"1"},{"title":"Ａ","id":"2"},{"title":"B","id":"3"}]},{"type":"new","items":[{"title":"A"},{"title":"A"}]}]; out=json.loads(distinct_artist_sections(json.dumps(rows))); assert [x["id"] for x in out[0]["items"]]==["1","3"] and out[1]==rows[1]; print("ARTIST_FIXTURE_OK")')
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
"$py" - <<'PY'
import urllib.request,json,unicodedata
url="http://127.0.0.1:8734/api/v1/home"
with urllib.request.urlopen(url,timeout=15) as r: data=json.load(r)
sections=[s for s in data["sections"] if s["type"]=="artists"]
assert sections and any(s["items"] for s in sections)
for s in sections:
    names=[" ".join(unicodedata.normalize("NFKC",x["title"]).casefold().split()) for x in s["items"]]
    assert len(names)==len(set(names)),names
    print("ARTIST_HOME_UNIQUE",len(names),flush=True)
PY
systemctl is-active --quiet musicxstudio-native-lx
changed=0
echo ARTIST_FIX_PRODUCTION_OK
echo "BACKUP=$backup"
