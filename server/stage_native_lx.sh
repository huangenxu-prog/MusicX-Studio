#!/bin/bash
# Stage four already enabled sources on the independent official reference host.
# Production files, services, inventory and Nginx are not modified.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
cd "$(dirname "$0")/.."
root="$PWD"
data=/var/lib/musicxstudio-reference-anylisten
account=musicxref
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-lx
systemctl is-active --quiet musicxstudio-reference-anylisten
[[ -f "$data/config.cjs" ]]
curl -fsS --max-time 5 http://127.0.0.1:9500/ -o /dev/null
fps="$(systemctl show -p ExecStart --value musicxstudio-lx | python3 -c 'import re,sys; matches=re.findall(r"(?<![0-9a-f])[0-9a-f]{64}(?![0-9a-f])",sys.stdin.read()); assert len(matches)==4 and len(set(matches))==4,"expected current four sources"; print(",".join(matches))')"
exec 9>"$data/.native-stage.lock"
flock -n 9
build="$(mktemp -d "$data/temp/native-build.XXXXXX")"
trap 'rm -rf "$build"' EXIT
chown "$account:$account" "$build"
install -m 0644 -o "$account" -g "$account" "$root/lx-engine/prepare_native_extension.py" "$build/"
install -m 0755 -o "$account" -g "$account" "$root/lx-engine/build_native_extension.sh" "$build/"
# Use the existing unprivileged reference account to build the upstream code.
# Keep a private local signing identity for reproducible future updates.
keys="$data/native-signing"
install -d -m 0700 -o "$account" -g "$account" "$keys"
runuser -u "$account" -- bash -c '
  set -Eeuo pipefail
  umask 077
  keys="$1"; build="$2"
  if [[ ! -s "$keys/private.pem" ]]; then
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$keys/private.pem" 2>/dev/null
  fi
  openssl pkey -in "$keys/private.pem" -pubout -out "$keys/public.pem"
  export PRI_KEY="$(cat "$keys/private.pem")"
  export PUB_KEY="$(sed "/^-----/d" "$keys/public.pem" | tr -d "\n")"
  bash "$build/build_native_extension.sh" "$build/output"
' bash "$keys" "$build"
node "$root/server/stage_native_lx.mjs" "$build/output/musicxstudio-lx-direct_v0.1.7.alix" "$fps"
systemctl is-active musicxstudio musicxstudio-lx musicxstudio-reference-anylisten
