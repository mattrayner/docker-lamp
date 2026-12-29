# Required: an image built from php-builder/Dockerfile for this Ubuntu release.
ARG PHP_ARTIFACT_IMAGE
FROM ${PHP_ARTIFACT_IMAGE} AS php-artifact

# This stage is identical in every variant so BuildKit can reuse it. It drops
# MySQL's debug server, static libraries, headers and symbols, which more than
# halve the size of the MySQL files.
FROM ubuntu:24.04 AS mysql
ARG TARGETARCH
ARG MYSQL_VERSION=9.7.4
ARG MYSQL_SHA256_AMD64=4959b6f54258f26b51f8012e806cec11f4d68cf2984c978081609bd5ace56d72
ARG MYSQL_SHA256_ARM64=bd1035e35a1b2c39a9f5dd0447b2ad62a6acf809ac1a6fcaf854297b99b8ebfc
# Ubuntu's mirrors sometimes answer pipelined requests with HTTP 400, so every
# download below turns pipelining off.
RUN set -eux; \
    case "${TARGETARCH}" in \
        amd64) mysql_arch=x86_64; mysql_sha256="${MYSQL_SHA256_AMD64}" ;; \
        arm64) mysql_arch=aarch64; mysql_sha256="${MYSQL_SHA256_ARM64}" ;; \
        *) echo "Unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    apt-get update; \
    apt-get -o Acquire::http::Pipeline-Depth=0 install -y --no-install-recommends binutils ca-certificates curl xz-utils; \
    mysql_name="mysql-${MYSQL_VERSION}-linux-glibc2.28-${mysql_arch}"; \
    curl -fsSL --retry 8 --retry-all-errors --output /tmp/mysql.tar.xz \
        "https://cdn.mysql.com/Downloads/MySQL-${MYSQL_VERSION%.*}/${mysql_name}.tar.xz"; \
    echo "${mysql_sha256}  /tmp/mysql.tar.xz" | sha256sum -c -; \
    mkdir /opt/mysql; \
    tar -xJf /tmp/mysql.tar.xz -C /opt/mysql --strip-components=1 --no-same-owner \
        --exclude='*/bin/mysqld-debug' --exclude='*/lib/plugin/debug' --exclude='*/lib/*.a' \
        --exclude='*/include' --exclude='*/man'; \
    find /opt/mysql/bin /opt/mysql/lib -type f \( -perm /111 -o -name '*.so*' \) \
        -exec sh -c 'for f; do if head -c4 "$f" | grep -q ELF; then strip --strip-unneeded "$f"; fi; done' _ {} +; \
    rm /tmp/mysql.tar.xz

FROM ubuntu:24.04

# Must match the PHP version inside PHP_ARTIFACT_IMAGE.
ARG PHP_VERSION=8.5.14

LABEL org.opencontainers.image.title="docker-lamp" \
      org.opencontainers.image.description="Ubuntu 24.04 LTS LAMP image with PHP ${PHP_VERSION} and MySQL 9.7 LTS" \
      org.opencontainers.image.source="https://github.com/mattrayner/docker-lamp" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.base.name="ubuntu:24.04" \
      org.opencontainers.image.version="2404" \
      io.raynerdigital.php.version="${PHP_VERSION}" \
      io.raynerdigital.mysql.version="9.7 LTS"

ENV DEBIAN_FRONTEND=noninteractive \
    PHP_VERSION=${PHP_VERSION} \
    MYSQL_VERSION=9.7 \
    PHP_UPLOAD_MAX_FILESIZE=10M \
    PHP_POST_MAX_SIZE=10M \
    PHP_TIMEZONE=Europe/London \
    APACHE_ROOT=/app \
    PHP_INI_SCAN_DIR=/opt/php/etc/conf.d:/run/lamp/php/conf.d \
    PATH=/usr/local/bin:/opt/php/bin:${PATH}

# Upgrade first: security fixes reach the Ubuntu archive before the base image.
# Pebble is a service manager that newer base images carry outside any package,
# so it never gets those fixes. Nothing here uses it.
RUN apt-get update \
    && apt-get -o Acquire::http::Pipeline-Depth=0 upgrade -y \
    && apt-get -o Acquire::http::Pipeline-Depth=0 install -y --no-install-recommends \
        apache2 \
        ca-certificates \
        curl \
        libaio1t64 \
        libcurl4t64 \
        libfreetype6 \
        libgmp10 \
        libicu74 \
        libjpeg-turbo8 \
        libncurses6 \
        libnuma1 \
        libonig5 \
        libpng16-16t64 \
        libsodium23 \
        libsqlite3-0 \
        libssl3t64 \
        libtinfo6 \
        libwebp7 \
        libwebpdemux2 \
        libwebpmux3 \
        libxml2 \
        libzip4t64 \
        openssl \
        supervisor \
        zlib1g \
    && libaio_dir="$(dirname /usr/lib/*-linux-gnu/libaio.so.1t64)" \
    && ln -s libaio.so.1t64 "${libaio_dir}/libaio.so.1" \
    && (getent group 1000 >/dev/null || groupadd --gid 1000 lamp) \
    && useradd --non-unique --uid 1000 --gid 1000 --home-dir /nonexistent --shell /usr/sbin/nologin lamp \
    && curl -fsSL --retry 8 --retry-all-errors --output /tmp/composer.phar \
       https://getcomposer.org/download/2.11.4/composer.phar \
    && echo '564e8ef1c09f08d3e3244b652e61379ee5153a8ea014debce0490ac9f81ec8de  /tmp/composer.phar' \
       | sha256sum -c - \
    && install -m 0755 /tmp/composer.phar /usr/local/bin/composer \
    && rm /tmp/composer.phar \
    && rm -f /usr/bin/pebble \
    && find / -xdev -type f -perm /6000 -exec chmod a-s {} + \
    && rm -rf /var/lib/apt/lists/* /var/lib/mysql

COPY --from=mysql /opt/mysql /usr/local/mysql
RUN ln -s /usr/local/mysql/bin/mysqld /usr/local/mysql/bin/mysql \
        /usr/local/mysql/bin/mysqladmin /usr/local/mysql/bin/mysqldump /usr/local/bin/

COPY --from=php-artifact /opt/php /opt/php
COPY --from=php-artifact /usr/lib/apache2/modules/libphp.so /usr/lib/apache2/modules/libphp.so
COPY --from=php-artifact /usr/local/share/php-build-metadata /usr/local/share/php-build-metadata

RUN test "$(/opt/php/bin/php -r 'echo PHP_VERSION;')" = "${PHP_VERSION}"

COPY --chmod=0644 runtime/config/apache-site.conf /etc/apache2/sites-available/docker-lamp.conf
COPY --chmod=0644 runtime/config/adminer-index.php /usr/local/share/adminer/index.php
COPY --chmod=0644 runtime/config/supervisord.conf /etc/supervisor/supervisord.conf
COPY --chmod=755 runtime/entrypoint.sh /run.sh
COPY --chmod=755 runtime/healthcheck.sh /usr/local/bin/docker-lamp-healthcheck
COPY --chmod=755 runtime/run-services.sh /usr/local/lib/docker-lamp/run-services.sh
COPY --chmod=755 runtime/lib.sh /usr/local/lib/docker-lamp/runtime.sh
COPY --chmod=755 runtime/mysql-init.sh /usr/local/bin/mysql-init
COPY --chmod=755 runtime/start-apache2.sh /usr/local/bin/start-apache2
COPY --chmod=755 runtime/start-mysqld.sh /usr/local/bin/start-mysqld
COPY --chmod=755 runtime/supervisor-watchdog.sh /usr/local/bin/supervisor-watchdog
COPY --chmod=755 runtime/php /usr/local/bin/php
COPY --chmod=755 runtime/docker-lamp-backup /usr/local/bin/docker-lamp-backup
COPY --chmod=755 runtime/docker-lamp-restore /usr/local/bin/docker-lamp-restore

RUN printf '%s\n' 'LoadModule php_module /usr/lib/apache2/modules/libphp.so' > /etc/apache2/mods-available/php.load \
    && rm -f /opt/php/etc/conf.d/*xdebug*.ini \
    && printf '%s\n' 'expose_php = Off' > /opt/php/etc/conf.d/00-docker-lamp.ini \
    && printf '%s\n' \
        '<IfModule php_module>' \
        '    <FilesMatch "\\.php$">' \
        '        SetHandler application/x-httpd-php' \
        '    </FilesMatch>' \
        '    <FilesMatch "\\.phps$">' \
        '        Require all denied' \
        '    </FilesMatch>' \
        '    DirectoryIndex index.php index.html' \
        '</IfModule>' > /etc/apache2/mods-available/php.conf \
    && a2dismod mpm_event \
    && a2enmod expires headers mpm_prefork php rewrite ssl \
    && printf '%s\n' 'ServerName localhost' > /etc/apache2/conf-available/docker-lamp-servername.conf \
    && a2enconf docker-lamp-servername \
    && a2dissite 000-default \
    && a2ensite docker-lamp \
    && printf '%s\n' 'Listen 8080' > /etc/apache2/ports.conf \
    && install -d -o 1000 -g 1000 -m 0755 /run/lamp /run/mysql /var/lib/mysql /app /etc/docker-lamp/php/conf.d /etc/docker-lamp/php/xdebug-enabled \
    && if [ -f "$(/opt/php/bin/php-config --extension-dir)/xdebug.so" ]; then \
        printf '%s\n' 'zend_extension=xdebug.so' > /etc/docker-lamp/php/xdebug-enabled/20-xdebug.ini; \
    fi \
    && rm -rf /var/www/html \
    && ln -s /app /var/www/html

RUN install -d -m 0755 /usr/local/share/adminer /usr/local/share/docker-lamp \
    && printf 'ok\n' > /usr/local/share/docker-lamp/health.txt \
    && curl -fsSL --retry 8 --retry-all-errors --output /usr/local/share/adminer/adminer.php \
       https://github.com/vrana/adminer/releases/download/v6.3.4/adminer-6.3.4-mysql.php \
    && echo '381360f0f04268ef271cd8a1c4f8e709c689e875381e3b94512a1bdd6d44daa2  /usr/local/share/adminer/adminer.php' \
       | sha256sum -c - \
    && chmod 0644 /usr/local/share/adminer/adminer.php /usr/local/share/adminer/index.php

COPY --chown=0:0 app/ /app/
RUN chown -R 0:0 /app && chmod -R a-w /app

VOLUME ["/var/lib/mysql"]
EXPOSE 8080 8443 3306
# First-run initialization and imports can be slow; failures during the start
# period don't count, and the first success ends it early.
HEALTHCHECK --interval=30s --timeout=10s --start-period=300s --start-interval=2s --retries=3 \
    CMD ["docker-lamp-healthcheck"]
USER 1000:1000
CMD ["/run.sh"]
