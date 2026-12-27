#!/usr/bin/env bash
set -euo pipefail

readonly STARTUP_GRACE_SECONDS=45
readonly RESTART_GRACE_SECONDS=15
started_at=${SECONDS}
declare -A service_seen=([apache2]=0 [mysqld]=0)
declare -A pid_missing_since=([apache2]=0 [mysqld]=0)

service_restarting() {
    local service=$1 status

    status=$(supervisorctl status "${service}" 2>/dev/null) || return 1
    [[ "${status}" == "${service}"* ]] || return 1
    [[ "${status}" == *" STARTING "* || "${status}" == *" STOPPING "* ]]
}

within_restart_grace() {
    local service=$1

    service_restarting "${service}" || return 1
    if (( pid_missing_since[${service}] == 0 )); then
        pid_missing_since[${service}]=${SECONDS}
    fi
    (( SECONDS - pid_missing_since[${service}] < RESTART_GRACE_SECONDS ))
}

service_alive() {
    local service=$1 pidfile=$2 pid

    if [[ ! -s "${pidfile}" ]]; then
        [[ "${service_seen[${service}]}" == 0 && $(( SECONDS - started_at )) -lt ${STARTUP_GRACE_SECONDS} ]] && return 0
        within_restart_grace "${service}" && return 0
        printf 'Critical service %s did not create %s.\n' "${service}" "${pidfile}" >&2
        return 1
    fi
    read -r pid < "${pidfile}"
    if [[ "${pid}" =~ ^[0-9]+$ ]] && kill -0 "${pid}" 2>/dev/null; then
        service_seen[${service}]=1
        pid_missing_since[${service}]=0
        return 0
    fi
    # A supervised restart can briefly leave the old process's PID file behind.
    within_restart_grace "${service}" && return 0
    printf 'Critical service %s is not running.\n' "${service}" >&2
    return 1
}

while :; do
    service_alive apache2 /run/lamp/apache2/apache2.pid || exit 1
    service_alive mysqld /run/mysql/mysqld.pid || exit 1
    sleep 1
done
