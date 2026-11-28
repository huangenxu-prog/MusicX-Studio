#!/usr/bin/env bash
set -euo pipefail
# Run as root from the checked-out Studio repository.
[[ $(id -u) == 0 && -d server/deploy ]] || { echo '请在项目根目录使用 sudo bash server/deploy/install.sh'; exit 1; }
read -rp '已解析到本机的域名: ' domain
[[ $domain =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && $domain == *.* ]] || exit 1
if command -v apt-get >/dev/null; then
  apt-get update
  apt-get install -y python3-venv nginx certbot
  interpreter=python3
  certbot_bin=$(command -v certbot)
elif command -v dnf >/dev/null || command -v yum >/dev/null; then
  manager=$(command -v dnf || command -v yum)
  "$manager" install -y nginx
  interpreter=
  for candidate in python3.12 python3.11 python3.10 python3.9 python3; do
    if "$candidate" -c 'import sys,venv;sys.exit(sys.version_info < (3,9))' 2>/dev/null; then
      interpreter=$candidate
      break
    fi
  done
  if [[ -z $interpreter ]]; then
    if "$manager" install -y python3.11; then interpreter=python3.11
    else "$manager" install -y python39; interpreter=python3.9; fi
  fi
  "$interpreter" -m venv /opt/musicxstudio-certbot
  /opt/musicxstudio-certbot/bin/pip install certbot
  certbot_bin=/opt/musicxstudio-certbot/bin/certbot
else
  echo '未找到 apt、dnf 或 yum。请先检查 /etc/os-release。'
  exit 1
fi
systemctl enable --now nginx
id musicxstudio >/dev/null 2>&1 || useradd --system --home-dir /var/lib/musicxstudio --shell /usr/sbin/nologin musicxstudio
install -d -m 0750 -o musicxstudio -g musicxstudio /var/lib/musicxstudio
install -d /opt/musicxstudio/server
install -m 0644 server/*.py server/admin.* /opt/musicxstudio/server/
"$interpreter" -m venv /opt/musicxstudio/venv
/opt/musicxstudio/venv/bin/pip install -r server/requirements.txt
if [[ ! -s /etc/musicxstudio.env ]]; then
  (umask 077; "$interpreter" -m server.worker auth > /etc/musicxstudio.env)
fi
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
webroot=/var/www/musicxstudio-acme
install -d -m 0755 "$webroot"
if [[ ! -f /etc/letsencrypt/live/$domain/fullchain.pem ]]; then
  cat >/etc/nginx/conf.d/musicxstudio.conf <<NGINX
server {
 listen 80;
 server_name $domain;
 location ^~ /.well-known/acme-challenge/ { root $webroot; }
 location / { return 404; }
}
NGINX
  nginx -t
  systemctl reload nginx
  "$certbot_bin" certonly --webroot -w "$webroot" --cert-name "$domain" -d "$domain"
fi
cat >/etc/nginx/conf.d/musicxstudio.conf <<NGINX
limit_req_zone \$binary_remote_addr zone=musicxadmin:1m rate=5r/s;
server {
 listen 80;
 server_name $domain;
 location ^~ /.well-known/acme-challenge/ { root $webroot; }
 location / { return 301 https://$domain\$request_uri; }
}
server {
 listen 443 ssl;
 server_name $domain;
 ssl_certificate /etc/letsencrypt/live/$domain/fullchain.pem;
 ssl_certificate_key /etc/letsencrypt/live/$domain/privkey.pem;
 ssl_protocols TLSv1.2 TLSv1.3;
 client_max_body_size 256k;
 gzip on;
 gzip_min_length 512;
 gzip_types application/json application/javascript;
 location /api/v1/ { proxy_pass http://127.0.0.1:8734; }
 location /admin { limit_req zone=musicxadmin burst=12 nodelay; proxy_pass http://127.0.0.1:8734; }
 location / { return 404; }
}
NGINX
nginx -t
systemctl reload nginx
install -d /etc/letsencrypt/renewal-hooks/deploy
printf '%s\n' '#!/bin/sh' 'systemctl reload nginx' >/etc/letsencrypt/renewal-hooks/deploy/musicxstudio-reload
chmod 0755 /etc/letsencrypt/renewal-hooks/deploy/musicxstudio-reload
if [[ $certbot_bin == /opt/musicxstudio-certbot/* ]]; then
  cat >/etc/systemd/system/musicxstudio-renew.service <<UNIT
[Unit]
Description=Renew MusicX Studio TLS certificate
[Service]
Type=oneshot
ExecStart=$certbot_bin renew --quiet --cert-name $domain
UNIT
  cat >/etc/systemd/system/musicxstudio-renew.timer <<'UNIT'
[Unit]
Description=Check MusicX Studio certificate renewal
[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true
[Install]
WantedBy=timers.target
UNIT
fi
systemctl daemon-reload
if [[ $certbot_bin == /opt/musicxstudio-certbot/* ]]; then systemctl enable --now musicxstudio-renew.timer; fi
systemctl enable --now musicxstudio.service musicxstudio-update.timer
systemctl restart musicxstudio.service
systemctl start musicxstudio-update.service
