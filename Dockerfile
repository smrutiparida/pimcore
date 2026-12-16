FROM pimcore/pimcore:php8.5-latest

WORKDIR /var/www/html

RUN apt-get update \
    && apt-get install -y --no-install-recommends nginx supervisor gettext-base \
    && rm -rf /var/lib/apt/lists/*

COPY . .
RUN composer install --no-dev --optimize-autoloader --no-scripts

COPY docker/render/nginx.conf /etc/nginx/sites-available/default
COPY docker/render/supervisord.conf /etc/supervisor/conf.d/pimcore.conf
COPY docker/render/entrypoint.sh /usr/local/bin/render-entrypoint.sh
RUN chmod +x /usr/local/bin/render-entrypoint.sh

EXPOSE 10000
CMD ["/usr/local/bin/render-entrypoint.sh"]
