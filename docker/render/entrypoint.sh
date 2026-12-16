#!/usr/bin/env bash
# docker/render/entrypoint.sh
set -e

cd /var/www/html

PORT="${PORT:-10000}"

rm -f /etc/nginx/sites-enabled/* /etc/nginx/conf.d/*
sed "s/__PORT__/${PORT}/g" /etc/nginx/pimcore-template.conf > /etc/nginx/conf.d/default.conf

mkdir -p /var/www/html/var /var/www/html/public/var /run/php
chown -R www-data:www-data /var/www/html/var /var/www/html/public/var

# Run Pimcore installer once if not already installed on the persistent disk
if [ ! -f /var/www/html/var/.pimcore-installed ] && [ -n "$MARIADB_PASSWORD" ]; then
    echo "Waiting for MariaDB to be ready..."
    for i in {1..30}; do
        if php -r "new PDO('mysql:host=pimcore-mariadb;port=3306;dbname=pimcore', 'pimcore', getenv('MARIADB_PASSWORD'));" 2>/dev/null; then
            echo "MariaDB is ready. Running pimcore-install..."
            su -s /bin/bash www-data -c "cd /var/www/html && php /var/www/html/bin/pimcore-install --no-interaction \
                --admin-username=\"\${PIMCORE_ADMIN_USERNAME:-admin}\" \
                --admin-password=\"\$PIMCORE_ADMIN_PASSWORD\" \
                --mysql-host-socket=pimcore-mariadb \
                --mysql-username=pimcore \
                --mysql-password=\"\$MARIADB_PASSWORD\" \
                --mysql-database=pimcore"
            touch /var/www/html/var/.pimcore-installed
            chown www-data:www-data /var/www/html/var/.pimcore-installed
            echo "Pimcore installation completed."
            break
        fi
        sleep 2
    done
fi

exec /usr/bin/supervisord -c /etc/supervisor/conf.d/pimcore.conf




