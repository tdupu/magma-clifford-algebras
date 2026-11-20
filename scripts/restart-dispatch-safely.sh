#!/usr/bin/env bash
# restart-dispatch-safely.sh — #287 B (updated he-6g3f Component 1 for systemd-run)
#
# Safely restart the dispatch.sh daemon on aia-s27 without losing in-flight
# Magma workers. Used when a merged dispatch.sh code change needs to take
# effect (function definitions are loaded once at process startup; only
# dispatch.conf values are hot-reloaded).
#
# Sequence:
#   1. Touch PAUSE sentinel — dispatcher stops spawning new workers
#   2. Wait for cbmf-gamma0 + cbmf-sub workers to drain (or timeout)
#      — these are the workers most likely to deserve a clean shutdown;
#        long-running ranks-gamma0 workers survive the restart via setsid
#   3. Stop the hecke-dispatch systemd unit (he-6g3f Component 1)
#      only after verifying KillMode=process, so live worker cgroups survive.
#      Falls back to SIGTERM via tmux if the unit is not found.
#   4. Wait briefly for cleanup
#   5. Relaunch via start-dispatch-systemd.sh (or tmux as fallback)
#
# Configuration:
#   DRAIN_TIMEOUT_SEC=14400  (4 hr default; cbmf-gamma0 typical 30 min–6 hr)
#   DRY_RUN=0                (set 1 to print the plan without acting)
#   TMUX_SESSION=dispatch    (tmux fallback session name)
#
# Run on aia-s27:
#   bash magma/scripts/restart-dispatch-safely.sh
#
# Requires: systemd-run (preferred) or tmux (fallback), setsid (coreutils), bash 4+

set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_DIR="${DISPATCH_DIR:-$HOME/hecke/dispatch}"
HECKE_ROOT="${HECKE_ROOT:-$HOME/hecke}"
TMUX_SESSION="${TMUX_SESSION:-dispatch}"
DRAIN_TIMEOUT_SEC="${DRAIN_TIMEOUT_SEC:-14400}"
DRAIN_POLL_SEC="${DRAIN_POLL_SEC:-30}"
DRY_RUN="${DRY_RUN:-0}"
UNIT="${UNIT:-hecke-dispatch}"

PAUSE_SENTINEL="$DISPATCH_DIR/PAUSE"
INFLIGHT="$DISPATCH_DIR/inflight.txt"

step() { printf '\n[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

drain_count() {
    [[ -f "$INFLIGHT" ]] || { echo 0; return; }
    awk -F'|' '$3 ~ /^cbmf-/' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' '
}

live_inflight_count() {
    [[ -f "$INFLIGHT" ]] || { echo 0; return; }
    awk -F'|' '
      {
        cmd="kill -0 " $1 " 2>/dev/null"
        if (system(cmd)==0) live++
        close(cmd)
      }
      END { print live + 0 }
    ' "$INFLIGHT" 2>/dev/null
}

abort() {
    step "ABORT: $*"
    [[ "$DRY_RUN" == "1" ]] || rm -f "$PAUSE_SENTINEL"
    exit 1
}

ensure_systemd_killmode_process() {
    [[ $USE_SYSTEMD -eq 1 && $UNIT_RUNNING -eq 1 ]] || return 0

    local kill_mode
    kill_mode="$(systemctl --user show -p KillMode --value "$UNIT" 2>/dev/null || true)"
    [[ "$kill_mode" == "process" ]] || abort "refusing restart: $UNIT has KillMode=${kill_mode:-unknown}; live workers may share its cgroup"
}

# Detect launcher: prefer systemd-run --user (he-6g3f Component 1), fall back to tmux.
USE_SYSTEMD=0
if command -v systemd-run >/dev/null 2>&1 \
        && systemctl --user list-units --no-legend 2>/dev/null; then
    USE_SYSTEMD=1
fi

if [[ ! -d "$DISPATCH_DIR" ]]; then
    abort "DISPATCH_DIR does not exist: $DISPATCH_DIR"
fi

if [[ $USE_SYSTEMD -eq 0 ]] && ! command -v tmux >/dev/null 2>&1; then
    abort "neither systemd-run --user nor tmux found"
fi

# Detect current dispatch state.
UNIT_RUNNING=0
SESSION_RUNNING=0
if [[ $USE_SYSTEMD -eq 1 ]] \
        && systemctl --user is-active --quiet "$UNIT" 2>/dev/null; then
    UNIT_RUNNING=1
elif command -v tmux >/dev/null 2>&1 \
        && tmux has-session -t "$TMUX_SESSION" 2>/dev/null; then
    SESSION_RUNNING=1
fi

step "Plan summary"
echo "  HECKE_ROOT:            $HECKE_ROOT"
echo "  DISPATCH_DIR:          $DISPATCH_DIR"
echo "  Launcher:              $( [[ $USE_SYSTEMD -eq 1 ]] && echo "systemd-run --user (unit=$UNIT)" || echo "tmux (session=$TMUX_SESSION)" )"
echo "  Currently running:     unit=$UNIT_RUNNING  tmux=$SESSION_RUNNING"
echo "  Drain target:          cbmf-gamma0 + cbmf-sub workers → 0"
echo "  Drain timeout:         $DRAIN_TIMEOUT_SEC sec ($(( DRAIN_TIMEOUT_SEC / 60 )) min)"
echo "  Drain poll:            $DRAIN_POLL_SEC sec"
echo "  Current cbmf inflight: $(drain_count)"
echo "  Live inflight:         $(live_inflight_count)"
echo "  Total inflight:        $(wc -l < "$INFLIGHT" 2>/dev/null || echo 0)"
if [[ $USE_SYSTEMD -eq 1 && $UNIT_RUNNING -eq 1 ]]; then
    echo "  Current KillMode:      $(systemctl --user show -p KillMode --value "$UNIT" 2>/dev/null || echo unknown)"
fi
echo "  DRY_RUN:               $DRY_RUN"

if [[ "$DRY_RUN" == "1" ]]; then
    step "DRY_RUN=1, exiting before action"
    exit 0
fi

# 0. Systemd safety guard
ensure_systemd_killmode_process

# 1. PAUSE
step "Touching $PAUSE_SENTINEL — dispatcher stops spawning"
touch "$PAUSE_SENTINEL"

# 2. Drain cbmf
step "Waiting for cbmf-gamma0 + cbmf-sub to drain (max ${DRAIN_TIMEOUT_SEC}s)"
start_ts=$(date +%s)
while :; do
    now=$(date +%s)
    elapsed=$(( now - start_ts ))
    count=$(drain_count)
    if (( count == 0 )); then
        step "Cbmf drained after ${elapsed}s"
        break
    fi
    if (( elapsed >= DRAIN_TIMEOUT_SEC )); then
        step "Drain timeout reached with $count cbmf still inflight; proceeding anyway"
        break
    fi
    printf '  [%s] %ds: %d cbmf still inflight\n' "$(date '+%H:%M:%S')" "$elapsed" "$count"
    sleep "$DRAIN_POLL_SEC"
done

# 3. Stop existing dispatch
if [[ $USE_SYSTEMD -eq 1 ]] && (( UNIT_RUNNING )); then
    step "Stopping systemd unit $UNIT"
    systemctl --user stop "$UNIT" 2>/dev/null || step "(unit stop returned non-zero; continuing)"
    sleep 2
elif (( SESSION_RUNNING )); then
    step "Killing tmux session '$TMUX_SESSION' (systemd not available)"
    tmux kill-session -t "$TMUX_SESSION" 2>/dev/null || step "(session already gone)"
    sleep 2
fi

# 4. Verify long-running workers survived (setsid contract)
step "Sanity check: ranks-gamma0 + ranks-subs workers should still be running"
surviving_ranks=$(awk -F'|' '$3 ~ /^ranks-/' "$INFLIGHT" 2>/dev/null | \
    while IFS='|' read -r pid _ _ _ _ _; do
        kill -0 "$pid" 2>/dev/null && echo "$pid"
    done | wc -l | tr -d ' ')
echo "  $surviving_ranks ranks workers still alive (setsid contract verified)"

# 5. Relaunch
if [[ $USE_SYSTEMD -eq 1 ]]; then
    step "Relaunching dispatch.sh via systemd-run --user (OOM-immune)"
    bash "$SELF_DIR/start-dispatch-systemd.sh"
else
    step "Relaunching dispatch.sh in fresh tmux session (systemd fallback)"
    tmux new-session -d -s "$TMUX_SESSION" -c "$HECKE_ROOT" \
        "bash magma/scripts/dispatch.sh < /dev/null"
    sleep 1
fi

# 6. Remove PAUSE so the daemon can spawn again
step "Removing PAUSE sentinel"
rm -f "$PAUSE_SENTINEL"

# 7. Verify
step "Verifying new daemon is running"
if [[ $USE_SYSTEMD -eq 1 ]]; then
    if systemctl --user is-active --quiet "$UNIT" 2>/dev/null; then
        echo "  ✓ systemd unit '$UNIT' is active"
    else
        abort "systemd unit '$UNIT' did not become active"
    fi
else
    if tmux has-session -t "$TMUX_SESSION" 2>/dev/null; then
        new_pid=$(tmux list-panes -t "$TMUX_SESSION" -F "#{pane_pid}" | head -1)
        echo "  ✓ tmux session '$TMUX_SESSION' running (parent pane PID: $new_pid)"
    else
        abort "tmux session '$TMUX_SESSION' did not start"
    fi
fi

step "Done — daemon restarted; new function definitions are in effect"
