#!/usr/bin/env bash
# Exit 0 when Apache and MySQL both answer. Needs no credentials and does not
# run application code, so an app that returns an error page is still healthy.
set -euo pipefail

readonly HEALTH_URL=http://127.0.0.1:8080/docker-lamp-health

# --noproxy keeps an HTTP_PROXY setting from sending this loopback request away.
http_status=$(curl --silent --noproxy '*' --output /dev/null --max-time 4 --write-out '%{http_code}' "${HEALTH_URL}") \
    || { printf 'unhealthy: Apache did not answer on port 8080\n' >&2; exit 1; }
[[ "${http_status}" == 200 ]] \
    || { printf 'unhealthy: Apache returned HTTP %s for the health file\n' "${http_status}" >&2; exit 1; }

# mysqladmin ping exits 0 when the server answers, even if it denies the login.
mysqladmin --no-defaults --protocol=socket --socket=/run/mysql/mysqld.sock \
    --user=docker-lamp-health --connect-timeout=4 ping >/dev/null 2>&1 \
    || { printf 'unhealthy: MySQL did not answer on its socket\n' >&2; exit 1; }
printf 'healthy\n'
