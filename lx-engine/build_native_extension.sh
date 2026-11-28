#!/usr/bin/env bash
# Build the original extension at the pinned commit using its own build tool.
# A locally managed signing key is required; never use the upstream identity.
set -Eeuo pipefail
umask 077
: "${PRI_KEY:?Set your own extension signing private key}"
: "${PUB_KEY:?Set your own extension signing public key}"
[[ $# == 1 ]] || { echo "Usage: $0 OUTPUT_DIRECTORY"; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
output="$(cd "$1" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git init -q "$work/upstream"
git -C "$work/upstream" remote add origin https://github.com/any-listen/any-listen-extension-lx-api-source-loader.git
git -C "$work/upstream" fetch --depth=1 origin 1d88ccad40e823e52e9255953a87939b9e0d4af3
git -C "$work/upstream" checkout -q --detach FETCH_HEAD
python3 "$here/prepare_native_extension.py" "$work/upstream"
cd "$work/upstream"
npm exec --yes --package=pnpm@10.32.1 -- pnpm install --frozen-lockfile
npm run build
test -s build/musicxstudio-lx-direct_v0.1.7.alix
install -m 0600 build/musicxstudio-lx-direct_v0.1.7.alix "$output/"
install -m 0644 LICENSE "$output/LICENSE"
git diff >"$output/upstream-url-only.patch"
sha256sum "$output/musicxstudio-lx-direct_v0.1.7.alix"
echo NATIVE_LX_BUILD_OK
