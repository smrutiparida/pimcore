#!/usr/bin/env bash
# docker/render/entrypoint.sh
set -e

cd /var/www/html

PORT="${PORT:-10000}"

rm -f /etc/nginx/sites-enabled/* /etc/nginx/conf.d/*
sed "s/__PORT__/${PORT}/g" /etc/nginx/pimcore-template.conf > /etc/nginx/conf.d/default.conf

php bin/console cache:clear

mkdir -p /var/www/html/var /var/www/html/public/var /var/www/html/config/packages /run/php
# chown -R www-data:www-data /var/www/html/var /var/www/html/public/var
chown -R www-data:www-data /var/www/html /run/php
chmod -R u+rwX /var/www/html/config /var/www/html/var /var/www/html/public/var

# Ensure DATABASE_URL and Redis/Valkey URLs point to Render services
if [ -z "$DATABASE_URL" ] && [ -n "$MARIADB_PASSWORD" ]; then
    export DATABASE_URL="mysql://pimcore:${MARIADB_PASSWORD}@pimcore-mariadb:3306/pimcore?serverVersion=11.0.0-MariaDB&charset=utf8mb4"
fi
export REDIS_URL="${REDIS_URL:-redis://pimcore-cache:6379}"
export VALKEY_URL="${VALKEY_URL:-redis://pimcore-cache:6379}"
export MESSENGER_TRANSPORT_DSN="${MESSENGER_TRANSPORT_DSN:-doctrine://default}"
export OPENSEARCH_URL="${OPENSEARCH_URL:-http://pimcore-opensearch:9200}"
export PIMCORE_OPENSEARCH_DSN="${PIMCORE_OPENSEARCH_DSN:-http://pimcore-opensearch:9200}"

# Run Pimcore installer once if not already installed on the persistent disk
(
    if [ ! -f /var/www/html/var/.pimcore-installed ] && [ -n "$MARIADB_PASSWORD" ]; then
        echo "Waiting for MariaDB to be ready..."
        for i in {1..30}; do
            if php -r "new PDO('mysql:host=pimcore-mariadb;port=3306;dbname=pimcore', 'pimcore', getenv('MARIADB_PASSWORD'));" 2>/dev/null; then
                echo "MariaDB is ready. Running pimcore-install..."
                su -s /bin/bash www-data -c "cd /var/www/html && php /var/www/html/bin/pimcore-install --no-interaction \
                    --install-profile='App\Installer\SkeletonProfile' \
                    --skip-validation \
                    --admin-username=\"\${PIMCORE_ADMIN_USERNAME:-admin}\" \
                    --admin-password=\"\$PIMCORE_ADMIN_PASSWORD\""
    
                # Route Symfony Messenger queues to MariaDB instead of missing RabbitMQ
                if [ -f /var/www/html/.env ]; then
                    sed -i 's|^MESSENGER_TRANSPORT_DSN=amqp.*|MESSENGER_TRANSPORT_DSN=doctrine://default|g' /var/www/html/.env
                    sed -i 's|valkey|pimcore-cache|g' /var/www/html/.env
                fi
                
                touch /var/www/html/var/.pimcore-installed
                chown www-data:www-data /var/www/html/var/.pimcore-installed
                echo "Pimcore installation completed."
                break
            fi
            sleep 2
        done
    fi
) &

if [ -z "${PIMCORE_ENCRYPTION_SECRET:-}" ]; then

    if [ -f .env.local ]; then
        EXISTING_SECRET=$(
            sed -n 's/^PIMCORE_ENCRYPTION_SECRET=//p' .env.local |
            tail -n 1 | tr -d '"'
        )
    fi

    if [ -n "${EXISTING_SECRET:-}" ]; then
        export PIMCORE_ENCRYPTION_SECRET="$EXISTING_SECRET"
        echo "Using existing Pimcore encryption secret"
    else
        echo "Generating Pimcore encryption secret..."

        export PIMCORE_ENCRYPTION_SECRET="$(php vendor/bin/generate-defuse-key)"

        if [ -z "$PIMCORE_ENCRYPTION_SECRET" ]; then
            echo "Failed to generate encryption secret"
            exit 1
        fi

        echo "Pimcore encryption secret generated"
    fi
fi

exec /usr/bin/supervisord -c /etc/supervisor/conf.d/pimcore.conf
