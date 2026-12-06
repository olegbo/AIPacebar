#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
base=/var/www/aipacebar
pg_bin=/usr/lib/postgresql/14/bin
if ! id aipacebar >/dev/null 2>&1; then
    useradd --system --user-group --home-dir "$base" --shell /usr/sbin/nologin aipacebar
fi
install -d -o aipacebar -g aipacebar -m 0755 "$base" "$base/releases"
install -d -o aipacebar -g aipacebar -m 0700 "$base/shared" "$base/run" "$base/pgdata"
install -d -m 0755 /var/log/aipacebar /var/www/aipacebar-acme
as_app() { (cd "$base" && runuser -u aipacebar -- "$@"); }
if [[ ! -e "$base/pgdata/PG_VERSION" ]]; then
    as_app "$pg_bin/initdb" -A peer --no-locale -E UTF8 -D "$base/pgdata"
    cat >> "$base/pgdata/postgresql.conf" <<'CONF'
listen_addresses = ''
unix_socket_directories = '/var/www/aipacebar/run'
unix_socket_permissions = 0700
max_connections = 25
shared_buffers = '32MB'
CONF
    as_app "$pg_bin/pg_ctl" -D "$base/pgdata" -l "$base/pgdata/bootstrap.log" -w start
    trap 'as_app "$pg_bin/pg_ctl" -D "$base/pgdata" -m fast -w stop >/dev/null' EXIT
    as_app "$pg_bin/createdb" -h "$base/run" aipacebar
    as_app "$pg_bin/pg_ctl" -D "$base/pgdata" -m fast -w stop
    trap - EXIT
fi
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
