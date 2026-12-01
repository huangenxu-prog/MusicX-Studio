#!/bin/bash
# Stage an exact checked-out commit only; never start or enable a service.
set -euo pipefail
if [ "$#" -ne 1 ] || ! [[ "$1" =~ ^[0-9a-f]{40}$ ]]; then
  echo "usage: bash server/deploy/stage_coda.sh FULL_COMMIT_SHA" >&2; exit 2
fi
[ "$(id -u)" -eq 0 ] || { echo "root required for staging"; exit 2; }
root="$(git rev-parse --show-toplevel)"
sha="$1"
[ "$(git -C "$root" rev-parse HEAD)" = "$sha" ] || { echo "wrong checked-out revision"; exit 2; }
dest=/opt/musicxstudio-coda
unit=/etc/systemd/system/musicxstudio-coda.service
for p in "$dest" "$unit"; do
  [ ! -e "$p" ] && [ ! -L "$p" ] || { echo "pilot already staged: $p"; exit 2; }
done
if getent passwd musicxcoda >/dev/null || getent group musicxcoda >/dev/null; then
  echo "musicxcoda account/group already exists; review manually"; exit 2
fi
command -v git >/dev/null
command -v systemctl >/dev/null
test -x /usr/bin/python3
test -x /usr/bin/openssl
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
git -C "$root" archive "$sha" server | tar -xf - -C "$tmp"
(cd "$tmp"; /usr/bin/python3 -m unittest -v server.test_coda_engine server.test_coda_worker server.test_coda_wy server.test_coda_compare)
# All content comes from the reviewed commit, not mutable working-tree files.
useradd --system --user-group --home-dir /nonexistent --shell /usr/sbin/nologin musicxcoda
install -d -m 0755 "$dest/server"
for f in __init__.py engine_contract.py coda_engine.py coda_qq.py coda_wy.py coda_worker.py coda_compare.py CODA_PILOT.md; do
  install -m 0644 "$tmp/server/$f" "$dest/server/$f"
done
install -d -m 0755 "$dest/server/coda_licenses"
install -m 0644 "$tmp/server/coda_licenses/LICENSE" "$dest/server/coda_licenses/LICENSE"
printf '%s\n' "$sha" > "$dest/REVISION"
install -m 0644 "$tmp/server/deploy/musicxstudio-coda.service" "$unit"
systemctl daemon-reload
echo "CODA_STAGED_ONLY $sha"
echo "No service started or enabled; no production settings changed."
