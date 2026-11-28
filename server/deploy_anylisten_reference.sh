#!/bin/bash
# Install unmodified official Any Listen release as an independent reference instance.
# No changes to MusicX Studio, its database, or existing reverse proxy virtual hosts.
set -euo pipefail
umask 077
BASE=/opt/musicxstudio-reference/anylisten
DATA=/var/lib/musicxstudio-reference-anylisten
SERVICE=musicxstudio-reference-anylisten
ACCOUNT=musicxref
PORT=9500
VERSION=0.12.1
ZIP="any-listen-web-server_v$VERSION.zip"
NODE="$(command -v node)"
test "$( "$NODE" -p 'Number(process.versions.node.split(".")[0])' )" -ge 20
if ! id "$ACCOUNT" >/dev/null 2>&1; then
    useradd --system --home-dir "$DATA" --shell /usr/sbin/nologin "$ACCOUNT"
fi
install -d -m 0755 "$BASE"
install -d -m 0700 -o "$ACCOUNT" -g "$ACCOUNT" "$DATA"
TARGET="$BASE/v$VERSION"
exec 9>"$BASE/.install.lock"
flock -n 9 || { echo "Another reference installation is running"; exit 1; }
CACHE="$BASE/downloads"
install -d -m 0700 "$CACHE"
if [ ! -f "$TARGET/.verified-release" ]; then
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    ARCHIVE="$CACHE/$ZIP"
    HASH=d96a16a52b091aad192c57071a047863557f7030f5cebc76a8a6ad01a24e6557
    if ! echo "$HASH  $ARCHIVE" | sha256sum -c - >/dev/null 2>&1; then
        if [ -f "$ARCHIVE" ] && [ "$(stat -c %s "$ARCHIVE")" -ge 11847607 ]; then rm -f "$ARCHIVE"; fi
        curl -fL -C - --retry 3 --retry-delay 3 --connect-timeout 20 --max-time 1800 -o "$ARCHIVE" "https://github.com/any-listen/any-listen-web-server/releases/download/v$VERSION/$ZIP"
    fi
    echo "$HASH  $ARCHIVE" | sha256sum -c -
    mkdir "$WORK/unpacked"
    python3 -m zipfile -e "$ARCHIVE" "$WORK/unpacked"
    ENTRY="$(find "$WORK/unpacked" -maxdepth 3 -type f -name index.cjs -print -quit)"
    test -n "$ENTRY"
    test ! -e "$TARGET"
    mv "$(dirname "$ENTRY")" "$TARGET"
    touch "$TARGET/.verified-release"
    chown -R "$ACCOUNT:$ACCOUNT" "$TARGET"
fi
if [ ! -f "$DATA/config.cjs" ]; then
    python3 - "$DATA/config.cjs" <<'PY'
import json,secrets,sys
from pathlib import Path
p=Path(sys.argv[1])
p.write_text("module.exports = "+json.dumps({"port":"9500","bindIp":"127.0.0.1","httpLog":False,"allowPublicDir":[],"password":secrets.token_urlsafe(18)})+";\n")
PY
    chown "$ACCOUNT:$ACCOUNT" "$DATA/config.cjs"
fi
cat >"/etc/systemd/system/$SERVICE.service" <<EOF
[Unit]
Description=Official Any Listen reference instance (MusicX Studio comparison)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
User=$ACCOUNT
Group=$ACCOUNT
WorkingDirectory=$TARGET
Environment=NODE_ENV=production
Environment=DATA_PATH=$DATA
Environment=BIND_IP=127.0.0.1
Environment=PORT=$PORT
ExecStart=$NODE $TARGET/index.cjs
Restart=no
PrivateTmp=yes
NoNewPrivileges=yes
UMask=0077
MemoryMax=768M
TasksMax=160
StandardOutput=append:$DATA/startup.log
StandardError=inherit
[Install]
WantedBy=multi-user.target
EOF
install -m 0600 -o "$ACCOUNT" -g "$ACCOUNT" /dev/null "$DATA/startup.log"
systemctl daemon-reload
systemctl restart "$SERVICE"
for i in $(seq 1 90); do
    systemctl is-active --quiet "$SERVICE" || { echo "Reference startup failed; inspect private log $DATA/startup.log"; exit 1; }
    if grep -q 'App initialized successfully' "$DATA/startup.log" 2>/dev/null && curl --max-time 2 -fsS -o /dev/null "http://127.0.0.1:$PORT/"; then
        echo "Official Any Listen v$VERSION: initialized, HTTP available at 127.0.0.1:$PORT"
        break
    fi
    sleep 2
done
grep -q 'App initialized successfully' "$DATA/startup.log" || { echo "Reference initialization not confirmed; inspect private log $DATA/startup.log"; exit 1; }
curl --max-time 3 -fsS -o /dev/null "http://127.0.0.1:$PORT/"
echo "Production service status:"
systemctl is-active musicxstudio musicxstudio-lx
echo "Reference configuration: $DATA/config.cjs (private)"
EXT="$BASE/lx-api-source-loader_v0.1.7.alix"
if [ ! -f "$EXT" ]; then
    curl -fL --retry 2 --connect-timeout 15 --max-time 600 -o "$EXT.tmp" "https://github.com/any-listen/any-listen-extension-lx-api-source-loader/releases/download/v0.1.7/lx-api-source-loader_v0.1.7.alix"
    echo "c4bd2f58a63e8774ed329e1bec75cae45bbc3ac37dede40d73cece66dd862377  $EXT.tmp" | sha256sum -c -
    mv "$EXT.tmp" "$EXT"
fi
echo "c4bd2f58a63e8774ed329e1bec75cae45bbc3ac37dede40d73cece66dd862377  $EXT" | sha256sum -c -
echo "Official LX extension downloaded and verified: $EXT (not yet installed)"
echo "Reference instance does not expose a public listener; no production deployment or music transfer performed."
