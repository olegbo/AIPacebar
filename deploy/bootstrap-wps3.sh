#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
base=/var/www/aipacebar
if ! id aipacebar >/dev/null 2>&1; then
    useradd --system --user-group --home-dir "$base" --shell /usr/sbin/nologin aipacebar
fi
install -d -o aipacebar -g aipacebar -m 0755 "$base" "$base/releases"
install -d -o aipacebar -g aipacebar -m 0700 "$base/shared"
install -d -m 0755 /var/log/aipacebar /var/www/aipacebar-acme
install -d -m 0755 /usr/local/libexec
install -m 0755 aipacebar-release /usr/local/libexec/aipacebar-release
visudo -cf jenkins-aipacebar.sudoers
install -m 0440 jenkins-aipacebar.sudoers /etc/sudoers.d/jenkins-aipacebar
if [[ ! -s /etc/letsencrypt/live/aipacebar.olegb.dev/fullchain.pem ]]; then
    sed '/^server {/,$!d; /^    listen 443/,$d' aipacebar.olegb.dev.conf |
        sed '$d' > /etc/nginx/sites-available/aipacebar.olegb.dev
    ln -sfn ../sites-available/aipacebar.olegb.dev /etc/nginx/sites-enabled/aipacebar.olegb.dev
    nginx -t
    systemctl reload nginx
    certbot certonly --non-interactive --webroot -w /var/www/aipacebar-acme -d aipacebar.olegb.dev
fi
install -m 0644 aipacebar.olegb.dev.conf /etc/nginx/sites-available/aipacebar.olegb.dev
ln -sfn ../sites-available/aipacebar.olegb.dev /etc/nginx/sites-enabled/aipacebar.olegb.dev
nginx -t
systemctl reload nginx
install -m 0644 supervisor/aipacebar.conf /etc/supervisor/conf.d/aipacebar.conf
supervisorctl reread
supervisorctl update aipacebar
