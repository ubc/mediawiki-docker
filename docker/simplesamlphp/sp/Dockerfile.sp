FROM php:8.3.38-apache
WORKDIR /var/www

# Install composer & php extension installer
COPY --from=composer/composer:2-bin /composer /usr/bin/composer
COPY --from=mlocati/php-extension-installer /usr/bin/install-php-extensions /usr/local/bin/

# timezonedb: config.php logs in America/Vancouver, and PHP's bundled timezone database
# (2026.1) still has BC falling back to UTC-8 on 2026-11-01; BC stays on UTC-7. The check
# fails the build if Vancouver is still UTC-8 in December 2026.
RUN apt-get update && \
    apt-get -y upgrade && \
    apt-get -y install git curl vim  && \
    install-php-extensions zip memcached timezonedb && \
    php -r 'exit((new DateTime("2026-12-01 12:00", new DateTimeZone("America/Vancouver")))->getOffset() === -7 * 3600 ? 0 : 1);'

# create dirs we need and make sure apache user can access them
RUN mkdir simplesamlphp-base/ /var/cache/simplesamlphp simplesamlphp/ && \
    chown www-data. simplesamlphp-base/ simplesamlphp/ /var/cache/simplesamlphp

# Apache comes preinstalled in php:*-apache and is not refreshed by the install above;
# upgrade it so Debian security fixes land without waiting for a new php base image
# (e.g. 2.4.72-1~deb13u1, Dec 2026 httpd CVEs).
RUN apt-get update && \
    apt-get install -y --no-install-recommends --only-upgrade \
        apache2 apache2-bin apache2-data apache2-utils
# Composer doesn't like to be root, so we'll run the rest as the apache user
USER www-data

# Install simplesamlphp, note we're using an older version for compatibility
# as the wiki simplesamlphp extension is in a php7 environment
ARG SIMPLESAMLPHP_TAG=v2.4.4
RUN git clone --branch $SIMPLESAMLPHP_TAG https://github.com/simplesamlphp/simplesamlphp.git simplesamlphp-base
WORKDIR /var/www/simplesamlphp-base

# delete the cert directory as it'll conflict with the one we'll mount into the
# container
RUN rm -r cert/

# Use composer to install dependencies
# twig, symfony/yaml and saml2-legacy are bumped past the versions locked by simplesamlphp
# for their security fixes; the constraints in simplesamlphp's composer.json still allow them.
RUN composer install && \
    composer update twig/twig symfony/yaml simplesamlphp/saml2-legacy --with-dependencies && \
    composer require simplesamlphp/simplesamlphp-module-metarefresh

# Copy config files
COPY config/ config/

COPY apache.conf /etc/apache2/sites-available/000-default.conf
COPY ports.conf /etc/apache2/ports.conf

# copy our custom entrypoint
COPY custom-entrypoint /usr/local/bin/

EXPOSE 8080

# The wiki extension expects the simplesamlphp SP to be installed on the same
# server and will import modules from the running SP. But we want the SP to run
# in its own container. The only way the wiki container will be able to access
# the SP code is if it's a shared volume. So we have to run the SP from a
# shared volume. This custom entrypoint copies the SP code with all the
# customizations and stuff into the shared volume presumably mounted at
# /var/www/simplesamlphp.
WORKDIR /var/www/simplesamlphp
ENTRYPOINT ["custom-entrypoint"]
CMD ["apache2-foreground"]
