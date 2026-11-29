#!/usr/bin/env bash
# Build a pinned upstream metadata-only album adapter and switch only album-search after live tests.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
api=/opt/musicxstudio/server
python=/opt/musicxstudio/venv/bin/python
target=/opt/musicxstudio/album-catalog
drop=/etc/systemd/system/musicxstudio.service.d/97-album-catalog.conf
upstream=7c384c2e7e2deafbb75d2e38711a931f50689903
test "$(git hash-object "$api/studio_content.py")" = 2b1665194a2a979248bc38aff1b8da21b4ff4a44 || { echo BASELINE_MISMATCH; exit 1; }
test ! -e "$api/album_catalog.py"
test ! -e "$drop"
test ! -e "$target"
for service in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$service"; done
test -S /run/musicxstudio-native-lx/resolve.sock
test -S /run/musicxstudio-metadata/query.sock
test "$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)" -ge 393216 || { echo INSUFFICIENT_AVAILABLE_MEMORY; exit 1; }
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
work=$(mktemp -d /opt/musicxstudio/album-build.XXXXXX)
chmod 755 "$work"
backup=$(mktemp -d /opt/musicxstudio/album-backup.XXXXXX)
cp -a "$api/studio_content.py" "$backup/"
changed=0
installed=0
finish(){
  rc=$?
  if (( rc && changed )); then
    set +e
    rm -f "$drop" "$api/album_catalog.py"
    cp -a "$backup/studio_content.py" "$api/"
    systemctl daemon-reload
    systemctl restart musicxstudio
    if systemctl is-active --quiet musicxstudio && systemctl is-active --quiet musicxstudio-native-lx; then echo ALBUM_ROLLBACK_OK; else echo ALBUM_ROLLBACK_CHECK_REQUIRED; fi
  fi
  if (( rc && installed )); then rm -rf "$target"; fi
  echo "BUILD_DIR=$work"
  echo "BACKUP=$backup"
  echo "ALBUM_EXIT=$rc"
}
trap finish EXIT
install -d -m 0755 -o musicxmetadata -g musicxmetadata "$work/build" "$work/cache" "$work/toolchain"
python3 - "$work" <<'PY'
import urllib.request,json,base64,hashlib,pathlib,sys
root=pathlib.Path(sys.argv[1])
for name,sha in {"build/main.go":"b76ea1855e309cae50bd9d0e7aedf5f480c1c118","LICENSE":"29ebfa545f5580919a4e884d7014d7a3eb2df762","album_catalog.py":"58a1d170e613ce898288386b43b843487213895d","studio_content.py":"d26654e5def2c64051174f1b4a959a6fc576f0af"}.items():
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=30) as r:
        b=base64.b64decode(json.load(r)["content"])
    assert hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()==sha
    path=root/name
    path.write_bytes(b)
    path.chmod(0o644)
    print("VERIFIED",name,flush=True)
PY
"$python" -m py_compile "$work/"*.py
go_bin=$(command -v go || true)
if [[ -z "$go_bin" ]] || ! "$go_bin" version | grep -Eq 'go1\.(2[6-9]|[3-9][0-9])\.'; then
  echo GO_TOOLCHAIN_DOWNLOAD
  python3 - "$work" <<'PY'
import json,urllib.request,hashlib,pathlib,platform,sys
root=pathlib.Path(sys.argv[1])
arch={"x86_64":"amd64","aarch64":"arm64"}[platform.machine()]
with urllib.request.urlopen("https://go.dev/dl/?mode=json&include=all",timeout=30) as r:
    releases=json.load(r)
release=next(x for x in releases if x.get("stable") and x["version"].startswith("go1.26."))
f=next(x for x in release["files"] if x["os"]=="linux" and x["arch"]==arch and x["kind"]=="archive")
p=root/"go.tar.gz"
h=hashlib.sha256()
with urllib.request.urlopen("https://go.dev/dl/"+f["filename"],timeout=90) as r,p.open("wb") as out:
    while True:
        b=r.read(1024*1024)
        if not b:break
        h.update(b);out.write(b)
assert h.hexdigest()==f["sha256"]
p.chmod(0o644)
print("GO_VERIFIED",f["filename"],flush=True)
PY
  runuser -u musicxmetadata -- tar -xzf "$work/go.tar.gz" -C "$work/toolchain"
  go_bin="$work/toolchain/go/bin/go"
fi
"$go_bin" version
(
  cd "$work/build"
  runuser -u musicxmetadata -- env HOME="$work/cache" GOPATH="$work/cache/gopath" GOCACHE="$work/cache/gocache" GOTOOLCHAIN=local GOMAXPROCS=2 "$go_bin" mod init musicxstudio-album-catalog
  runuser -u musicxmetadata -- env HOME="$work/cache" GOPATH="$work/cache/gopath" GOCACHE="$work/cache/gocache" GOTOOLCHAIN=local GOMAXPROCS=2 "$go_bin" get "github.com/guohuiyuan/music-lib@$upstream"
  runuser -u musicxmetadata -- env HOME="$work/cache" GOPATH="$work/cache/gopath" GOCACHE="$work/cache/gocache" GOTOOLCHAIN=local GOMAXPROCS=2 "$go_bin" mod tidy
  runuser -u musicxmetadata -- env HOME="$work/cache" GOPATH="$work/cache/gopath" GOCACHE="$work/cache/gocache" GOTOOLCHAIN=local GOMAXPROCS=2 "$go_bin" build -p 1 -trimpath -o album-catalog .
)
chmod 755 "$work/build/album-catalog"
echo ALBUM_BINARY_BUILT
# Real upstream album membership, not generic song search; retain production on any failure.
runuser -u musicxstudio -- env PYTHONPATH="$work" STUDIO_ALBUM_BINARY="$work/build/album-catalog" "$python" - <<'PY'
import album_catalog as m,time
from concurrent.futures import ThreadPoolExecutor
def probe(p):
    start=time.monotonic()
    rows=m.search(p,"1989",1,12)
    assert rows and any("1989" in x["album"] for x in rows),(p,"no matching album")
    assert all(x["source"]==p and x["albumID"] for x in rows)
    print("ALBUM_UPSTREAM_OK",p,len(rows),round((time.monotonic()-start)*1000),"ms",flush=True)
with ThreadPoolExecutor(max_workers=2) as pool:list(pool.map(probe,m.PLATFORMS))
PY
install -d -m 0755 "$target"
installed=1
install -m 0755 "$work/build/album-catalog" "$target/album-catalog"
install -m 0644 "$work/build/"{main.go,go.mod,go.sum} "$work/LICENSE" "$target/"
changed=1
install -m 0644 "$work/album_catalog.py" "$api/"
install -m 0644 "$work/studio_content.py" "$api/"
(cd /opt/musicxstudio && runuser -u musicxstudio -- "$python" -c 'import server.studio_content; import server.album_catalog; import server.app')
install -d -m 0755 "$(dirname "$drop")"
cat >"$drop" <<'EOF'
[Service]
Environment=STUDIO_ALBUM_CATALOG=1
Environment=STUDIO_ALBUM_BINARY=/opt/musicxstudio/album-catalog/album-catalog
EOF
systemctl daemon-reload
systemctl restart musicxstudio
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8734/api/v1/home -o /dev/null 2>/dev/null; then break; fi
  sleep .5
done
curl -fsS --max-time 10 http://127.0.0.1:8734/api/v1/home -o /dev/null
"$python" - <<'PY'
import json,urllib.request,urllib.parse,time
from concurrent.futures import ThreadPoolExecutor
def get(**params):
    start=time.monotonic()
    url="http://127.0.0.1:8734/api/v1/content?"+urllib.parse.urlencode(dict(refresh="true",limit=12,**params))
    with urllib.request.urlopen(url,timeout=65) as r:rows=json.load(r)
    return rows,round((time.monotonic()-start)*1000)
def probe(p):
    rows,ms=get(operation="album-search",platform=p,keyword="1989")
    assert rows and all(x["source"]==p and x.get("sourceID") and x.get("albumID") for x in rows)
    assert any("1989" in x["album"] for x in rows)
    print("ALBUM_API_OK",p,len(rows),ms,"ms",flush=True)
with ThreadPoolExecutor(max_workers=2) as pool:list(pool.map(probe,("wy","tx","kg","kw")))
rows,ms=get(operation="search",platform="wy",keyword="hello")
assert rows
print("EXISTING_SEARCH_OK",len(rows),ms,"ms",flush=True)
PY
for service in musicxstudio musicxstudio-native-lx musicxstudio-metadata-host musicxstudio-metadata-bridge; do systemctl is-active --quiet "$service"; done
changed=0
installed=0
echo ALBUM_PRODUCTION_OK
echo PLAYBACK_SERVICE_UNCHANGED
