#!/usr/bin/env bash
# docker/render/entrypoint.sh
set -e

PORT="${PORT:-10000}"

rm -f /etc/nginx/sites-enabled/* /etc/nginx/conf.d/*
sed "s/__PORT__/${PORT}/g" /etc/nginx/pimcore-template.conf > /etc/nginx/conf.d/default.conf

mkdir -p /var/www/html/var /var/www/html/public/var /run/php
chown -R www-data:www-data /var/www/html/var /var/www/html/public/var

exec /usr/bin/supervisord -c /etc/supervisor/conf.d/pimcore.conf





