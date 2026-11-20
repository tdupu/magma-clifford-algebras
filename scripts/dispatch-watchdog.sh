#!/bin/bash
# dispatch-watchdog.sh — cron-driven liveness monitor for dispatch.sh.
# If no dispatch.sh process is running, or its heartbeat is stale > STALE_SEC,
# start a fresh dispatch under nohup+setsid so it inherits neither cron's
# nor the invoking shell's cgroup lifetime.
#
# Recommended crontab:
#   @reboot         cd /home/tdupuy/hecke && bash magma/scripts/dispatch-watchdog.sh
#   */5 * * * *     cd /home/tdupuy/hecke && bash magma/scripts/dispatch-watchdog.sh

set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_DIR="$REPO_DIR/dispatch"
HEARTBEAT="$DISPATCH_DIR/heartbeat"
WATCHDOG_LOG="$DISPATCH_DIR/watchdog.log"
DISPATCH_SCRIPT="$REPO_DIR/magma/scripts/dispatch.sh"
STALE_SEC=300   # 5 minutes

now_epoch="$(date +%s)"
now_iso="$(date '+%Y-%m-%d %H:%M:%S %z')"

# Is dispatch.sh already running? Match either absolute or relative script path.
dispatch_pid="$(pgrep -f "bash [^ ]*magma/scripts/dispatch\.sh( |$)" | head -1 || true)"

# Heartbeat freshness.
heartbeat_age=999999
if [[ -f "$HEARTBEAT" ]]; then
    heartbeat_epoch="$(cat "$HEARTBEAT" 2>/dev/null || echo 0)"
    heartbeat_age=$(( now_epoch - heartbeat_epoch ))
fi

need_restart=0
reason=""
if [[ -z "$dispatch_pid" ]]; then
    need_restart=1
    reason="no dispatch.sh process running"
elif (( heartbeat_age > STALE_SEC )); then
    need_restart=1
    reason="heartbeat stale ${heartbeat_age}s (limit ${STALE_SEC}s); pid=$dispatch_pid appears wedged — killing before restart"
    kill -9 "$dispatch_pid" 2>/dev/null || true
    sleep 1
fi

if (( need_restart == 0 )); then
    exit 0
fi

# Restart. setsid gives dispatch its own session so cron's slice doesn't
# collect it on cron-job exit. nohup shields from SIGHUP.
mkdir -p "$DISPATCH_DIR"
setsid nohup bash "$DISPATCH_SCRIPT" \
    </dev/null \
    >>"$DISPATCH_DIR/dispatch-nohup.out" \
    2>>"$DISPATCH_DIR/dispatch-nohup.err" &

new_pid=$!
disown 2>/dev/null || true

echo "[$now_iso] restarted dispatch: $reason → new pid=$new_pid" >> "$WATCHDOG_LOG"
