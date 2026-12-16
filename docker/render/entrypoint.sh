#!/usr/bin/env bash
# docker/render/entrypoint.sh
set -e

export PORT="${PORT:-10000}"
envsubst '${PORT}' < /etc/nginx/sites-available/default > /etc/nginx/sites-enabled/default

mkdir -p /var/www/html/var /var/www/html/public/var
chown -R www-data:www-data /var/www/html/var /var/www/html/public/var

exec /usr/bin/supervisord -c /etc/supervisor/conf.d/pimcore.conf
