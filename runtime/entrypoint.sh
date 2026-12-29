#!/usr/bin/env bash
set -euo pipefail

# PID 1 ignores signals it has no handler for, so an early `docker stop` would
# otherwise be lost and MySQL killed when the stop timeout runs out.
trap 'exit 143' TERM INT

# shellcheck source=lib.sh
source /usr/local/lib/docker-lamp/runtime.sh

# First-run setup tightens the umask for its credential files. Services must get
# the original back, or files PHP creates differ between first boot and restart.
service_umask=$(umask)

validate_rootless_runtime
validate_apache_root
mysql_validate_bind_address
MYSQL_USE_NATIVE_AIO=$(validate_boolean MYSQL_USE_NATIVE_AIO 1)
export MYSQL_USE_NATIVE_AIO
validate_php_configuration
validate_php_ini_values
validate_apache_tls

ensure_runtime_directory /run/lamp
ensure_runtime_directory /run/lamp/apache2
ensure_runtime_directory /run/lamp/php/conf.d
ensure_runtime_directory /run/lamp/supervisor
ensure_runtime_directory /run/mysql
ensure_runtime_directory /tmp

# After a crash or SIGKILL these survive in the container's filesystem. Nothing
# is running yet, so they can only name processes from the previous run.
rm -f /run/lamp/apache2/apache2.pid /run/lamp/supervisor/supervisord.pid \
    /run/lamp/supervisor/supervisor.sock /run/lamp/runtime-watchdog.pid \
    /run/mysql/mysqld.pid /run/mysql/mysqld-init.pid /run/mysql/mysqld.sock /run/mysql/mysqld.sock.lock

cat > /run/lamp/php/conf.d/99-docker-lamp.ini <<EOF
; Generated at container start in a declared writable runtime directory.
upload_max_filesize = ${PHP_UPLOAD_MAX_FILESIZE}
post_max_size = ${PHP_POST_MAX_SIZE}
date.timezone = ${PHP_TIMEZONE}
mysqli.default_socket = /run/mysql/mysqld.sock
pdo_mysql.default_socket = /run/mysql/mysqld.sock
${PHP_MEMORY_LIMIT:+memory_limit = ${PHP_MEMORY_LIMIT}}
EOF

rm -f /run/lamp/apache2/tls.conf /run/lamp/apache2/http-redirect.conf
if [[ "${APACHE_TLS_ENABLED}" == 1 ]]; then
    cat > /run/lamp/apache2/http-redirect.conf <<'EOF'
RewriteEngine On
# The loopback-only health file must answer over plain HTTP.
RewriteRule ^/docker-lamp-health$ - [L]
# Native TLS is documented as a public 443 -> container 8443 mapping. Strip
# any HTTP authority port so requests received on 80 or 8080 never redirect
# clients back to an HTTP port. This does not trust forwarded headers.
# Copy the path from the request line: REQUEST_URI is already decoded, which
# would change addresses containing %20, %23 or %25. Apache adds the query.
RewriteCond "%{HTTP_HOST} %{THE_REQUEST}" "^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.-]+)(?::[0-9]+)? [^ ]+ (?:https?://[^/ ]+)?(/[^ ?]*)"
RewriteRule ^ https://%1%2 [R=302,L,NE]
RewriteRule ^ https://localhost%{REQUEST_URI} [R=302,L]
EOF
    cat > /run/lamp/apache2/tls.conf <<EOF
Listen 8443
<VirtualHost *:8443>
    ServerAdmin webmaster@localhost
    DocumentRoot "${APACHE_ROOT}"
    SSLEngine on
    SSLCertificateFile "${APACHE_TLS_CERT_FILE}"
    SSLCertificateKeyFile "${APACHE_TLS_KEY_FILE}"
    RedirectMatch 302 ^/adminer$ /adminer/
    Alias /adminer/ /usr/local/share/adminer/
    <Directory /usr/local/share/adminer>
        Options -Indexes +FollowSymLinks
        AllowOverride None
        DirectoryIndex index.php
        Require all granted
    </Directory>
    <Directory "${APACHE_ROOT}">
        Options FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>
    ErrorLog /dev/stderr
    CustomLog /dev/stdout combined
</VirtualHost>
EOF
fi

# Test the generated Apache configuration before Supervisor can make the HTTP
# endpoint healthy. start-apache2 exports the PHP scan configuration.
APACHE_RUN_USER=lamp APACHE_RUN_GROUP="$(id -gn lamp)" APACHE_RUN_DIR=/run/lamp/apache2 \
APACHE_PID_FILE=/run/lamp/apache2/apache2.pid APACHE_LOCK_DIR=/run/lamp/apache2 \
APACHE_LOG_DIR=/run/lamp/apache2 \
    apache2 -t >/dev/null || runtime_error "generated Apache configuration is invalid"

cat > /run/mysql/docker-lamp.cnf <<EOF
[mysqld]
bind-address = __MYSQL_BIND_ADDRESS__
port = 3306
mysqlx = 0
datadir = /var/lib/mysql
socket = /run/mysql/mysqld.sock
pid-file = /run/mysql/mysqld.pid
character-set-server = utf8mb4
collation-server = utf8mb4_0900_ai_ci
innodb-use-native-aio = ${MYSQL_USE_NATIVE_AIO}
# MySQL keeps a second copy of every change for 30 days by default, which can
# fill the volume. Three days still allows point-in-time recovery.
binlog-expire-logs-seconds = 259200
EOF

sed -i "s/__MYSQL_BIND_ADDRESS__/${MYSQL_BIND_ADDRESS}/" /run/mysql/docker-lamp.cnf

stop_initialization() {
    trap '' TERM INT
    printf '%s\n' 'docker-lamp received a termination signal during MySQL initialization' >&2
    if [[ -n "${init_pid}" ]]; then
        kill -TERM "${init_pid}" 2>/dev/null || true
        wait "${init_pid}" 2>/dev/null || true
    fi
    exit 143
}

mysql_state=$(mysql_data_state)
case "${mysql_state}" in
    fresh)
        # Validate and materialize credentials before the first datadir write.
        mysql_preflight_first_run
        mysql_write_state initializing
        # PID 1 ignores signals it has no handler for, and bash defers traps
        # while a foreground child runs. Run initialization in the background
        # so `docker stop` interrupts it instead of waiting for SIGKILL.
        init_pid=''
        trap 'stop_initialization' TERM INT
        /usr/local/bin/mysql-init &
        init_pid=$!
        init_status=0
        wait "${init_pid}" || init_status=$?
        trap 'exit 143' TERM INT
        if (( init_status != 0 )); then
            runtime_error 'MySQL initialization did not complete; preserving initializing lifecycle state'
        fi
        [[ "$(mysql_data_state)" == ready ]] \
            || runtime_error 'MySQL initialization did not produce ready lifecycle state'
        ;;
    ready)
        printf '%s\n' 'MySQL lifecycle state is ready; skipping account setup and initialization imports.'
        ;;
    legacy)
        printf '%s\n' 'WARNING: legacy MySQL volume has no lifecycle state; starting without account mutation or initialization imports. Back up before migration.' >&2
        ;;
    initializing|inconsistent)
        runtime_error "MySQL data directory is ${mysql_state}; refusing to start an interrupted or inconsistent volume"
        ;;
esac

# Services never need the bootstrap credentials. `unset` would hide them from
# getenv() but leave them in /proc/1/environ, which PHP can read because it runs
# as the same user. Replacing this process gives PID 1 a clean environment.
umask "${service_umask}"
exec env -u MYSQL_ADMIN_PASS -u MYSQL_ADMIN_PASS_FILE -u MYSQL_USER_PASS -u MYSQL_USER_PASS_FILE \
    /usr/local/lib/docker-lamp/run-services.sh
