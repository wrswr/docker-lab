FROM php:8.3.16-fpm-alpine
RUN apk add --no-cache mysql-client \
 && docker-php-ext-install pdo_mysql bcmath \
 && apk add --no-cache --virtual .build-deps $PHPIZE_DEPS \
 && pecl install redis && docker-php-ext-enable redis \
 && apk del .build-deps
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
WORKDIR /var/www/html
COPY . .
RUN composer install --no-dev --optimize-autoloader --no-interaction \
 && chown -R www-data:www-data storage bootstrap/cache
USER www-data
EXPOSE 9000
CMD ["php-fpm"]
