FROM php:7.4.33-fpm-alpine
RUN apk add --no-cache mysql-client freetype libpng libjpeg-turbo libzip \
 && apk add --no-cache --virtual .build-deps $PHPIZE_DEPS freetype-dev libpng-dev libjpeg-turbo-dev libzip-dev curl-dev oniguruma-dev libxml2-dev \
 && docker-php-ext-configure gd --with-freetype --with-jpeg \
 && docker-php-ext-install pdo_mysql mysqli gd bcmath zip curl mbstring xml \
 && apk del .build-deps
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
WORKDIR /var/www/html
COPY . .
RUN composer install --no-dev --optimize-autoloader --no-interaction \
 && chown -R www-data:www-data runtime public/uploads 2>/dev/null || true
USER www-data
EXPOSE 9000
CMD ["php-fpm"]
