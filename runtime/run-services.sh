#!/usr/bin/env bash
# Runs as PID 1 after entrypoint.sh has validated settings and prepared MySQL.
set -euo pipefail

# Remember a signal that arrives before cleanup is ready to handle it.
stop_requested=0
trap 'stop_requested=1' TERM INT

/usr/bin/supervisord -c /etc/supervisor/supervisord.conf &
supervisord_pid=$!
/usr/local/bin/supervisor-watchdog &
watchdog_pid=$!
printf '%s\n' "${watchdog_pid}" > /run/lamp/runtime-watchdog.pid

cleanup_in_progress=0

cleanup() {
    local requested_status=$1
    local reason=$2
    local deadline timed_out=0 final_status=${requested_status}

    (( cleanup_in_progress == 0 )) || exit 1
    cleanup_in_progress=1
    trap - TERM INT
    printf 'docker-lamp runtime cleanup: %s\n' "${reason}" >&2
    kill -TERM "${watchdog_pid}" 2>/dev/null || true
    kill -TERM "${supervisord_pid}" 2>/dev/null || true
    # Supervisor stops apache2 (15 seconds) then mysqld (30 seconds). Keep a
    # margin above that ordered 45-second budget while retaining a hard bound.
    deadline=$((SECONDS + 60))
    while { kill -0 "${supervisord_pid}" 2>/dev/null || kill -0 "${watchdog_pid}" 2>/dev/null; } \
        && (( SECONDS < deadline )); do
        sleep 1
    done
    if kill -0 "${supervisord_pid}" 2>/dev/null || kill -0 "${watchdog_pid}" 2>/dev/null; then
        timed_out=1
        printf 'docker-lamp runtime cleanup timed out; forcing process termination.\n' >&2
        kill -KILL "${watchdog_pid}" 2>/dev/null || true
        kill -KILL "${supervisord_pid}" 2>/dev/null || true
    fi
    wait "${watchdog_pid}" 2>/dev/null || true
    wait "${supervisord_pid}" 2>/dev/null || true
    (( timed_out == 0 )) || exit 1
    [[ ! -e /run/lamp/mysql-stop-failed ]] || final_status=1
    exit "${final_status}"
}

trap 'cleanup 0 "received termination signal"' TERM INT
(( stop_requested == 0 )) || cleanup 0 "received termination signal"
set +e
wait -n "${supervisord_pid}" "${watchdog_pid}"
status=$?
set -e
cleanup 1 "critical runtime process exited with status ${status}"
