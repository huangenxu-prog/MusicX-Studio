#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 && -f server/requirements.txt ]] || { echo 'Run as root from Studio repository'; exit 1; }
site=/etc/nginx/sites-available/qihui-ip
test -f "$site"
systemctl is-active --quiet nginx
python3 -m venv --help >/dev/null
id musicxstudio >/dev/null 2>&1 || useradd --system --home-dir /var/lib/musicxstudio --shell /usr/sbin/nologin musicxstudio
install -d -m 0750 -o musicxstudio -g musicxstudio /var/lib/musicxstudio
install -d -m 0755 /opt/musicxstudio /opt/musicxstudio/server
install -m 0644 server/*.py server/admin.* /opt/musicxstudio/server/
(umask 022; python3 -m venv /opt/musicxstudio/venv; /opt/musicxstudio/venv/bin/pip install -r server/requirements.txt)
# Repair permissions from earlier installs; code stays root-owned and non-writable by the service.
chmod 0755 /opt/musicxstudio /opt/musicxstudio/server
chmod -R a+rX /opt/musicxstudio/venv
runuser -u musicxstudio -- /opt/musicxstudio/venv/bin/python -c 'import fastapi, uvicorn, pydantic'
if [[ ! -s /etc/musicxstudio.env ]]; then
  /opt/musicxstudio/venv/bin/python -c 'import secrets,hashlib; from pathlib import Path; p=secrets.token_urlsafe(24); s=secrets.token_bytes(16); Path("/etc/musicxstudio.env").write_text("STUDIO_AUTH="+s.hex()+"."+hashlib.scrypt(p.encode(),salt=s,n=16384,r=8,p=1).hex()+"\n"); Path("/root/musicxstudio-initial-password").write_text(p+"\n")'
fi
chmod 0600 /etc/musicxstudio.env
cat >/etc/systemd/system/musicxstudio.service <<'UNIT'
[Unit]
Description=MusicX Studio content API
After=network.target
[Service]
User=musicxstudio
WorkingDirectory=/opt/musicxstudio
Environment=STUDIO_DB=/var/lib/musicxstudio/studio.db
EnvironmentFile=/etc/musicxstudio.env
ExecStartPre=/opt/musicxstudio/venv/bin/python -m server.worker init
ExecStart=/opt/musicxstudio/venv/bin/uvicorn server.app:app --host 127.0.0.1 --port 8734 --no-access-log
Restart=on-failure
NoNewPrivileges=yes
ProtectSystem=strict
ReadWritePaths=/var/lib/musicxstudio
PrivateTmp=yes
MemoryMax=384M
[Install]
WantedBy=multi-user.target
UNIT
cat >/etc/systemd/system/musicxstudio-update.service <<'UNIT'
[Unit]
Description=MusicX Studio catalogue refresh
After=network-online.target
[Service]
Type=oneshot
User=musicxstudio
WorkingDirectory=/opt/musicxstudio
Environment=STUDIO_DB=/var/lib/musicxstudio/studio.db
ExecStart=/opt/musicxstudio/venv/bin/python -m server.worker tick
ProtectSystem=strict
ReadWritePaths=/var/lib/musicxstudio
PrivateTmp=yes
NoNewPrivileges=yes
MemoryMax=384M
UNIT
cat >/etc/systemd/system/musicxstudio-update.timer <<'UNIT'
[Unit]
Description=Refresh MusicX Studio due feeds
[Timer]
OnBootSec=1min
OnCalendar=*:0/10
Persistent=true
[Install]
WantedBy=timers.target
UNIT

chmod 0644 /etc/systemd/system/musicxstudio{,-update}.service /etc/systemd/system/musicxstudio-update.timer
systemctl daemon-reload
systemctl enable --now musicxstudio.service
systemctl restart musicxstudio.service
systemctl is-active --quiet musicxstudio.service
# Only add exact Studio routes to the existing TLS block.
backup=$(mktemp /root/qihui-ip.before-studio.XXXXXX)
cp -p "$site" "$backup"
python3 - "$site" <<'PY'
import sys
from pathlib import Path
p=Path(sys.argv[1]); s=p.read_text()
marker="    # MusicX Studio managed routes"
if marker not in s:
    anchor="    location ^~ /v1/trade/ {"
    if s.count(anchor)!=1 or s.count("listen 443 ssl;")!=1 or "/api/v1/" in s or "location /admin" in s:
        raise SystemExit("Unexpected Nginx configuration; no changes made")
    routes="""    # MusicX Studio managed routes
    location ^~ /api/v1/ {
        limit_except GET { deny all; }
        limit_req zone=qihui_requests burst=24 nodelay;
        proxy_pass http://127.0.0.1:8734;
        gzip on;
        gzip_types application/json;
        proxy_read_timeout 30s;
    }
    location = /admin {
        client_max_body_size 256k;
        limit_req zone=qihui_requests burst=24 nodelay;
        proxy_pass http://127.0.0.1:8734;
    }
    location ^~ /admin/ {
        client_max_body_size 256k;
        limit_req zone=qihui_requests burst=24 nodelay;
        proxy_pass http://127.0.0.1:8734;
        gzip on;
        gzip_types application/json application/javascript;
    }

"""
    p.write_text(s.replace(anchor,routes+anchor,1))
PY
if ! nginx -t || ! systemctl reload nginx; then
    cp -p "$backup" "$site"
    nginx -t && systemctl reload nginx
    exit 1
fi
systemctl enable --now musicxstudio-update.timer
systemctl start --no-block musicxstudio-update.service
echo "Studio installed. Initial password (if generated): /root/musicxstudio-initial-password"
echo "Nginx backup: $backup"
