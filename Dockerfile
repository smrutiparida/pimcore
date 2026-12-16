FROM pimcore/pimcore:php8.5-latest

WORKDIR /var/www/html

RUN apt-get update \
    && apt-get install -y --no-install-recommends nginx supervisor gettext-base \
    && rm -rf /var/lib/apt/lists/*

COPY . .
# RUN composer install --no-dev --optimize-autoloader --no-scripts

# Create clean pimcore/skeleton project inside the image
RUN composer create-project pimcore/skeleton /tmp/skeleton --no-interaction --no-scripts \
    && cp -r /tmp/skeleton/. /var/www/html/ \
    && rm -rf /tmp/skeleton \
    && composer install --no-dev --optimize-autoloader --no-scripts

COPY docker/render/nginx.conf /etc/nginx/pimcore-template.conf
COPY docker/render/supervisord.conf /etc/supervisor/conf.d/pimcore.conf
COPY docker/render/entrypoint.sh /usr/local/bin/render-entrypoint.sh
RUN chmod +x /usr/local/bin/render-entrypoint.sh

EXPOSE 10000
CMD ["/usr/local/bin/render-entrypoint.sh"]
