#!/usr/bin/env bash
# Verify extra capabilities against the existing host via a separate candidate socket.
# Never replace the active bridge, production API, playback service or client.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
stage=/opt/musicxstudio/metadata-audit.YWKsui
unit=musicxstudio-metadata-extra-candidate.service
sock=/run/musicxstudio-metadata-extra/query.sock
node=$(command -v node)
for service in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$service"; done
test -S /run/musicxstudio-metadata/query.sock
test -S /run/musicxstudio-native-lx/resolve.sock
test ! -e "$sock"
python3 - "$stage" <<'PY'
import base64,hashlib,json,sys,urllib.request,pathlib
sha="c25aae9a8ca3b63f20b0ff9c631675d2e050d841"
with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
    blob=base64.b64decode(json.load(r)["content"])
assert hashlib.sha1(("blob "+str(len(blob))+"\0").encode()+blob).hexdigest()==sha
p=pathlib.Path(sys.argv[1])/"official_metadata_extra_candidate.mjs"
p.write_bytes(blob)
p.chmod(0o644)
print("CANDIDATE_VERIFIED",flush=True)
PY
"$node" --check "$stage/official_metadata_extra_candidate.mjs"
started=0
cleanup(){
  rc=$?
  if (( started )); then systemctl stop "$unit" || true; fi
  echo "EXTRA_AUDIT_EXIT=$rc"
}
trap cleanup EXIT
systemd-run --unit="$unit" --collect --uid=musicxmetadata --gid=musicxstudio --setenv=STUDIO_METADATA_DATA="$stage/data" --setenv=STUDIO_METADATA_PORT=9501 --setenv=STUDIO_METADATA_RPC_PACKAGE="$stage/rpc/package.json" --property=RuntimeDirectory=musicxstudio-metadata-extra --property=RuntimeDirectoryMode=0750 --property=UMask=0077 --property=NoNewPrivileges=yes --property=PrivateTmp=yes --property=MemoryMax=192M "$node" "$stage/official_metadata_extra_candidate.mjs" "$sock"
started=1
for i in $(seq 1 60); do
  if [[ -S "$sock" ]]; then break; fi
  systemctl is-active --quiet "$unit" || exit 1
  sleep .5
done
test -S "$sock"
runuser -u musicxstudio -- env PYTHONPATH="$stage" STUDIO_METADATA_SOCKET="$sock" python3 - <<'PY'
from official_metadata import request, list_rows
from concurrent.futures import ThreadPoolExecutor
import time
def probe(p):
    sample=list_rows(request("musicSearch",p,name="hello",page=1,limit=10))[:3]
    assert len(sample)==3
    for op in ("getMusicPic","getMusicLyric"):
        ok=0;start=time.monotonic()
        for row in sample:
            try:
                result=request(op,p,musicInfo=row)
                if op=="getMusicPic":
                    url=result if isinstance(result,str) else result.get("url")
                    valid=isinstance(url,str) and url.startswith(("http://","https://"))
                else:
                    info=result.get("info",result)
                    valid=isinstance(info.get("lyric"),str) and bool(info["lyric"].strip())
                ok+=int(valid)
            except (OSError,ValueError,KeyError,TypeError,AttributeError):
                pass
        print("EXTRA_SOCKET",p,op,ok,"/ 3",round((time.monotonic()-start)*1000),"ms",flush=True)
        assert ok==3,(p,op,ok)
with ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(probe,("wy","tx","kg","kw")))
for p,sort in (("wy","hot"),("tx","-1")):
    rows=list_rows(request("songlist",p,sort=sort,tag="",page=1))
    assert rows and rows[0].get("id")
    print("FEATURED_SOCKET_OK",p,len(rows),str(rows[0]["id"]),flush=True)
# Reject the playback operation on the candidate bridge.
try:
    request("getMusicUrl","wy")
except ValueError:
    print("PLAYBACK_ACTION_REJECTED",flush=True)
else:
    raise AssertionError("metadata bridge accepted playback action")
PY
for service in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$service"; done
echo EXTRA_SOCKET_AUDIT_OK
echo PRODUCTION_UNCHANGED
