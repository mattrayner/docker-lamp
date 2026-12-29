#!/usr/bin/env bash
# Exits when Apache or MySQL is no longer running, which stops the container.
set -euo pipefail

readonly STARTUP_GRACE_SECONDS=45
readonly RESTART_GRACE_SECONDS=15
started_at=${SECONDS}
declare -A service_seen=([apache2]=0 [mysqld]=0)
declare -A pid_missing_since=([apache2]=0 [mysqld]=0)

# Prints Supervisor's state, such as RUNNING, or nothing when it cannot answer.
service_state() {
    local service=$1 name state

    # supervisorctl exits non-zero for a service that is not running.
    read -r name state _ < <(supervisorctl status "${service}" 2>/dev/null || true) || true
    [[ "${name:-}" != "${service}" ]] || printf '%s' "${state:-}"
}

within_restart_grace() {
    local service=$1 state=$2

    [[ "${state}" == STARTING || "${state}" == STOPPING ]] || return 1
    if (( pid_missing_since[${service}] == 0 )); then
        pid_missing_since[${service}]=${SECONDS}
    fi
    (( SECONDS - pid_missing_since[${service}] < RESTART_GRACE_SECONDS ))
}

service_alive() {
    local service=$1 pidfile=$2 pid='' state command=''

    if [[ -s "${pidfile}" ]] && read -r pid < "${pidfile}"; then
        # Compare the name too: a dead service's PID can be reused.
        if [[ "${pid}" =~ ^[0-9]+$ ]] && read -r command 2>/dev/null < "/proc/${pid}/comm" \
            && [[ "${command}" == "${service}" ]]; then
            service_seen[${service}]=1
            pid_missing_since[${service}]=0
            return 0
        fi
        # A supervised restart can briefly leave the old process's PID file behind.
        state=$(service_state "${service}")
        within_restart_grace "${service}" "${state}" && return 0
        printf 'Critical service %s is not running.\n' "${service}" >&2
        return 1
    fi

    state=$(service_state "${service}")
    # MySQL writes its PID file only after crash recovery or an upgrade, which
    # can take minutes. Killing it then would only start the recovery again.
    [[ "${service}" == mysqld && "${state}" == RUNNING ]] && return 0
    if [[ "${service_seen[${service}]}" == 0 && "${state}" != FATAL && "${state}" != EXITED ]] \
        && (( SECONDS - started_at < STARTUP_GRACE_SECONDS )); then
        return 0
    fi
    within_restart_grace "${service}" "${state}" && return 0
    printf 'Critical service %s did not create %s.\n' "${service}" "${pidfile}" >&2
    return 1
}

while :; do
    service_alive apache2 /run/lamp/apache2/apache2.pid || exit 1
    service_alive mysqld /run/mysql/mysqld.pid || exit 1
    sleep 1
done
