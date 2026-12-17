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

# 1. Generate & persist a valid Defuse\Crypto key
if [ ! -f /var/www/html/var/.app_secret ] || ! php -r 'require "/var/www/html/vendor/autoload.php"; \Defuse\Crypto\Key::loadFromAsciiSafeString(trim(file_get_contents("/var/www/html/var/.app_secret")));' 2>/dev/null; then
    php -r 'require "/var/www/html/vendor/autoload.php"; echo \Defuse\Crypto\Key::createNewRandomKey()->saveToAsciiSafeString();' > /var/www/html/var/.app_secret
    chown www-data:www-data /var/www/html/var/.app_secret
fi

VALID_KEY="$(cat /var/www/html/var/.app_secret)"
export APP_SECRET="$VALID_KEY"
export PIMCORE_ENCRYPTION_SECRET="$VALID_KEY"

# 2. Write the key into .env for php-fpm
touch /var/www/html/.env
sed -i '/^APP_SECRET=/d' /var/www/html/.env
sed -i '/^PIMCORE_ENCRYPTION_SECRET=/d' /var/www/html/.env
echo "APP_SECRET=${VALID_KEY}" >> /var/www/html/.env
echo "PIMCORE_ENCRYPTION_SECRET=${VALID_KEY}" >> /var/www/html/.env
chown www-data:www-data /var/www/html/.env
# 3. Ensure config directories exist and set pimcore.encryption.secret in all loaded config paths
mkdir -p /var/www/html/config/packages /var/www/html/config/local

# Update config/config.yaml if it exists
if [ -f /var/www/html/config/config.yaml ]; then
    sed -i '/# RENDER_ENCRYPTION_START/,/# RENDER_ENCRYPTION_END/d' /var/www/html/config/config.yaml
    if grep -q 'pimcore\.encryption\.secret:' /var/www/html/config/config.yaml; then
        sed -i "s|pimcore\.encryption\.secret:.*|pimcore.encryption.secret: '${VALID_KEY}'|g" /var/www/html/config/config.yaml
    elif grep -q '^parameters:' /var/www/html/config/config.yaml; then
        sed -i "/^parameters:/a \    pimcore.encryption.secret: '${VALID_KEY}'" /var/www/html/config/config.yaml
    else
        printf "\nparameters:\n    pimcore.encryption.secret: '%s'\n" "${VALID_KEY}" >> /var/www/html/config/config.yaml
    fi
fi

# Update config/services.yaml (loaded last in Symfony/Pimcore 11+ & 2026.x)
if [ -f /var/www/html/config/services.yaml ]; then
    if grep -q 'pimcore\.encryption\.secret:' /var/www/html/config/services.yaml; then
        sed -i "s|pimcore\.encryption\.secret:.*|pimcore.encryption.secret: '${VALID_KEY}'|g" /var/www/html/config/services.yaml
    elif grep -q '^parameters:' /var/www/html/config/services.yaml; then
        sed -i "/^parameters:/a \    pimcore.encryption.secret: '${VALID_KEY}'" /var/www/html/config/services.yaml
    else
        sed -i "1i parameters:\n    pimcore.encryption.secret: '${VALID_KEY}'\n" /var/www/html/config/services.yaml
    fi
else
    printf "parameters:\n    pimcore.encryption.secret: '%s'\n" "${VALID_KEY}" > /var/www/html/config/services.yaml
fi

# Also write config/local/encryption.yaml (loaded last by Pimcore Kernel if config/local exists)
printf "parameters:\n    pimcore.encryption.secret: '%s'\n" "${VALID_KEY}" > /var/www/html/config/local/encryption.yaml

chown -R www-data:www-data /var/www/html/config

# Debug verification in Render logs
echo "[config-check] Files in /var/www/html/config:"
ls -la /var/www/html/config
grep -rn "pimcore.encryption.secret" /var/www/html/config || true

# 4. Hard-wipe var/cache so Symfony compiles the updated parameter
rm -rf /var/www/html/var/cache/*
su -m -s /bin/bash www-data -c "cd /var/www/html && php bin/console assets:install public --symlink --relative && php bin/console cache:warmup --env=prod"

exec /usr/bin/supervisord -c /etc/supervisor/conf.d/pimcore.conf
