#!/usr/bin/env bash
# monitor-throughput.sh
#
# Watches dispatch/history.log and alerts if any expected dispatch step has
# gone silent for longer than THRESHOLD seconds. Intended for use during
# Phase 3 cbmf re-enable to catch tier stalls early.
#
# Alerts are written to ALERT_LOG and echoed to stdout.
#
# Usage (on UPF):
#   bash monitor-throughput.sh [HISTORY_LOG [ALERT_LOG]]
#
# Defaults:
#   HISTORY_LOG  ~/hecke/dispatch/history.log
#   ALERT_LOG    /tmp/dispatch-throughput-alerts.log
#   THRESHOLD    600  (seconds; alert if tier silent > 10 min)
#   POLL         60   (seconds between checks)
#   STEPS        space-separated list of steps to monitor (see below)
#
# Override via env:
#   THRESHOLD=300 STEPS="cbmf-gamma0 ranks-gamma0" bash monitor-throughput.sh

HISTORY_LOG="${1:-$HOME/hecke/dispatch/history.log}"
ALERT_LOG="${2:-/tmp/dispatch-throughput-alerts.log}"
THRESHOLD="${THRESHOLD:-600}"
POLL="${POLL:-60}"

# Steps to watch — adjust for the current dispatch config.
# During Phase 3 cbmf re-enable: all tiers that should be active.
STEPS="${STEPS:-cbmf-gamma0 cbmf-sub ranks-gamma0 ranks-subs}"

if [[ ! -f "$HISTORY_LOG" ]]; then
    echo "ERROR: history log not found: $HISTORY_LOG" >&2
    exit 1
fi

echo "==> monitor-throughput.sh started at $(date)"
echo "    log:       $HISTORY_LOG"
echo "    alert log: $ALERT_LOG"
echo "    threshold: ${THRESHOLD}s"
echo "    steps:     $STEPS"
echo "    poll:      ${POLL}s"
echo ""

emit_alert() {
    local msg="[ALERT $(date '+%Y-%m-%d %H:%M:%S')] $*"
    echo "$msg"
    echo "$msg" >> "$ALERT_LOG"
}

last_event_epoch() {
    local step="$1"
    # Find the most recent history.log line for this step and extract timestamp
    # Line format: 2026-06-10 08:30:22 [DONE ] step=cbmf-gamma0 ...
    grep "step=$step " "$HISTORY_LOG" 2>/dev/null \
        | tail -1 \
        | awk '{print $1, $2}' \
        | xargs -I{} date -d "{}" +%s 2>/dev/null \
        || echo "0"
}

# macOS date doesn't support -d; use python3 as fallback
last_event_epoch_portable() {
    local step="$1"
    local ts
    ts=$(grep "step=$step " "$HISTORY_LOG" 2>/dev/null \
        | tail -1 \
        | awk '{print $1 "T" $2}')
    if [[ -z "$ts" ]]; then
        echo "0"
        return
    fi
    # Try GNU date first, fall back to macOS date, then python3
    date -d "$ts" +%s 2>/dev/null \
        || date -j -f "%Y-%m-%dT%H:%M:%S" "$ts" +%s 2>/dev/null \
        || python3 -c "import datetime; print(int(datetime.datetime.fromisoformat('$ts').timestamp()))" 2>/dev/null \
        || echo "0"
}

while true; do
    now=$(date +%s)
    for step in $STEPS; do
        epoch=$(last_event_epoch_portable "$step")
        if [[ "$epoch" -eq 0 ]]; then
            # No event ever seen for this step — skip (may not have started yet)
            continue
        fi
        age=$(( now - epoch ))
        if [[ $age -gt $THRESHOLD ]]; then
            emit_alert "step=$step silent for ${age}s (threshold=${THRESHOLD}s); last event $(date -d "@$epoch" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date -r "$epoch" '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
        fi
    done
    sleep "$POLL"
done
