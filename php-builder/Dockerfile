ARG UBUNTU_VERSION=24.04
FROM ubuntu:${UBUNTU_VERSION} AS build

ARG TARGETARCH

# Selects php-builder/versions/<branch>.env, which pins every version and
# checksum used below.
ARG PHP_BRANCH=8.5
COPY php-builder/versions/${PHP_BRANCH}.env /tmp/php-branch.env

ENV DEBIAN_FRONTEND=noninteractive \
    PHP_PREFIX=/opt/php

# Accept a tarball only when its checksum matches and one of this branch's
# release managers signed it. Keep the keyring isolated to those keys.
# Ubuntu's mirrors sometimes answer pipelined requests with HTTP 400, so every
# download below turns pipelining off.
RUN set -eux; \
    . /tmp/php-branch.env; \
    case "${TARGETARCH}" in \
        amd64) test "$(dpkg --print-architecture)" = amd64 ;; \
        arm64) test "$(dpkg --print-architecture)" = arm64 ;; \
        *) echo "Unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    apt-get update; \
    apt-get -o Acquire::http::Pipeline-Depth=0 install -y --no-install-recommends \
        apache2 apache2-dev bison build-essential ca-certificates curl gpg gpg-agent gpgv \
        libcurl4-openssl-dev libfreetype6-dev libgmp-dev libicu-dev libjpeg-dev libonig-dev \
        libpng-dev libsodium-dev libsqlite3-dev libssl-dev libwebp-dev libxml2-dev libzip-dev pkg-config re2c \
        xz-utils zlib1g-dev; \
    rm -rf /var/lib/apt/lists/*; \
    curl -fsSL --retry 8 --retry-all-errors --output /tmp/php.tar.xz "https://www.php.net/distributions/php-${PHP_VERSION}.tar.xz"; \
    curl -fsSL --retry 8 --retry-all-errors --output /tmp/php.tar.xz.asc "https://www.php.net/distributions/php-${PHP_VERSION}.tar.xz.asc"; \
    echo "${PHP_SHA256}  /tmp/php.tar.xz" | sha256sum -c -; \
    curl -fsSL --retry 8 --retry-all-errors --output /tmp/php-keyring.gpg https://www.php.net/distributions/php-keyring.gpg; \
    gpg --batch --import /tmp/php-keyring.gpg; \
    gpg --batch --export ${PHP_SIGNING_KEYS} > /tmp/php-release-keyring.gpg; \
    gpgv --status-fd=1 --keyring /tmp/php-release-keyring.gpg /tmp/php.tar.xz.asc /tmp/php.tar.xz > /tmp/php-signature.txt; \
    primary_key="$(awk '$2 == "VALIDSIG" { print $NF }' /tmp/php-signature.txt)"; \
    test -n "${primary_key}"; \
    case " ${PHP_SIGNING_KEYS} " in *" ${primary_key} "*) ;; *) echo "PHP signed by unexpected key ${primary_key}" >&2; exit 1 ;; esac; \
    tar -xJf /tmp/php.tar.xz -C /usr/src; \
    cd "/usr/src/php-${PHP_VERSION}"; \
    ./configure \
        --prefix="${PHP_PREFIX}" \
        --with-config-file-path="${PHP_PREFIX}/etc" \
        --with-config-file-scan-dir="${PHP_PREFIX}/etc/conf.d" \
        --with-apxs2=/usr/bin/apxs2 \
        --disable-cgi \
        --enable-cli \
        --enable-bcmath \
        --enable-calendar \
        --enable-exif \
        --enable-gd \
        --enable-intl \
        --enable-mbstring \
        --enable-pcntl \
        --enable-soap \
        --enable-sockets \
        --enable-xml \
        --with-curl \
        --with-freetype \
        --with-gettext \
        --with-gmp \
        --with-jpeg \
        --with-mysqli=mysqlnd \
        --with-pdo-mysql=mysqlnd \
        --with-openssl \
        --with-sodium \
        --with-sqlite3 \
        --with-webp \
        --with-zip \
        --with-zlib; \
    make -j"$(nproc)"; \
    make install; \
    install -d -m 0755 "${PHP_PREFIX}/etc/conf.d" /usr/local/share/php-build-metadata; \
    install -m 0644 php.ini-production "${PHP_PREFIX}/etc/php.ini"; \
    curl -fsSL --retry 8 --retry-all-errors --output /tmp/apcu.tgz "https://pecl.php.net/get/apcu-${APCU_VERSION}.tgz"; \
    echo "${APCU_SHA256}  /tmp/apcu.tgz" | sha256sum -c -; \
    tar -xzf /tmp/apcu.tgz -C /tmp; \
    cd /tmp/apcu-${APCU_VERSION}; \
    "${PHP_PREFIX}/bin/phpize"; \
    ./configure --with-php-config="${PHP_PREFIX}/bin/php-config"; \
    make -j"$(nproc)"; \
    make install; \
    if [ -n "${XDEBUG_VERSION}" ]; then \
        curl -fsSL --retry 8 --retry-all-errors --output /tmp/xdebug.tgz "https://pecl.php.net/get/xdebug-${XDEBUG_VERSION}.tgz"; \
        echo "${XDEBUG_SHA256}  /tmp/xdebug.tgz" | sha256sum -c -; \
        tar -xzf /tmp/xdebug.tgz -C /tmp; \
        cd "/tmp/xdebug-${XDEBUG_VERSION}"; \
        "${PHP_PREFIX}/bin/phpize"; \
        ./configure --with-php-config="${PHP_PREFIX}/bin/php-config"; \
        make -j"$(nproc)"; \
        make install; \
        "${PHP_PREFIX}/bin/php" -d zend_extension=xdebug.so -m | grep -x xdebug; \
    fi; \
    if [ -f "$("${PHP_PREFIX}/bin/php-config" --extension-dir)/opcache.so" ]; then \
        printf '%s\n' 'zend_extension=opcache.so' > "${PHP_PREFIX}/etc/conf.d/10-opcache.ini"; \
    fi; \
    printf '%s\n' 'extension=apcu.so' 'apc.enable_cli=1' > "${PHP_PREFIX}/etc/conf.d/20-apcu.ini"; \
    "${PHP_PREFIX}/bin/php" --version > /usr/local/share/php-build-metadata/php-version.txt; \
    "${PHP_PREFIX}/bin/php-config" --configure-options > /usr/local/share/php-build-metadata/configure-options.txt; \
    "${PHP_PREFIX}/bin/php" -m | sort > /usr/local/share/php-build-metadata/modules.txt; \
    find "${PHP_PREFIX}" /usr/lib/apache2/modules/libphp.so -type f \( -name '*.so' -o -path '*/bin/php' \) \
        -exec strip --strip-unneeded {} +; \
    test -f /usr/lib/apache2/modules/libphp.so; \
    "${PHP_PREFIX}/bin/php" -m | grep -x apcu; \
    "${PHP_PREFIX}/bin/php" -m | grep -x 'Zend OPcache'; \
    rm -rf /root/.gnupg /usr/src/php-* /tmp/*

FROM scratch AS artifact

COPY --from=build /opt/php /opt/php
COPY --from=build /usr/lib/apache2/modules/libphp.so /usr/lib/apache2/modules/libphp.so
COPY --from=build /usr/local/share/php-build-metadata /usr/local/share/php-build-metadata
