#!/usr/bin/env bash
# start-dispatch-systemd.sh — OOM-immune dispatch launcher via systemd --user
# (he-6g3f Component 1: spec .claude/plans/memory-governor-and-ranks-fastpath.md)
#
# Replaces the tmux-based launch. Runs dispatch.sh as a transient systemd user
# unit so that:
#   - OOMPolicy=continue: kernel OOM-kill of a worker does NOT tear down dispatch
#   - Restart=always:     dispatch auto-restarts on any crash (supersedes blocked
#                         cron-watchdog plan; heartbeat at dispatch/heartbeat kept)
#   - KillMode=process:   stopping/restarting the dispatcher only signals the
#                         dispatcher process, not live Magma workers in its cgroup
#   - No sudo required:   systemd-run --user works on aia-s27
#   - Survival horizon:   same as tmux (user-manager lifetime; no linger available)
#
# Startup wizard uses ~/.dispatch-settings for defaults when stdin=/dev/null.
# Run the wizard interactively at least once first:
#   bash magma/scripts/dispatch.sh   (answer prompts; saves ~/.dispatch-settings)
# After that, this script launches fully non-interactively.
#
# Usage:
#   bash magma/scripts/start-dispatch-systemd.sh [--dry-run]

set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HECKE_ROOT="$(cd "$SELF_DIR/../.." && pwd)"
DISPATCH_DIR="$HECKE_ROOT/dispatch"
SETTINGS="$HOME/.dispatch-settings"
UNIT="${UNIT:-hecke-dispatch}"
OUT_LOG="$DISPATCH_DIR/dispatch-service.out"
DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

step() { printf '\n[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
abort() { step "ABORT: $*"; exit 1; }

# ── preflight ──────────────────────────────────────────────────────────────────
if ! command -v systemd-run >/dev/null 2>&1; then
    abort "systemd-run not found — is systemd installed? (only runs on aia-s27/Linux)"
fi

if [[ ! -f "$SETTINGS" ]]; then
    cat >&2 <<'WARN'

WARNING: ~/.dispatch-settings not found. The startup wizard will use built-in
defaults (TARGET=cores-20, DIMS=2,3, etc.) since stdin is /dev/null.

To persist custom settings, run dispatch.sh interactively once first:
    bash magma/scripts/dispatch.sh
Then re-run this script.

WARN
fi

step "Starting dispatch via systemd-run --user"
echo "  HECKE_ROOT:  $HECKE_ROOT"
echo "  UNIT:        $UNIT"
echo "  OUT_LOG:     $OUT_LOG"
echo "  SETTINGS:    ${SETTINGS} (exists: $( [[ -f "$SETTINGS" ]] && echo yes || echo no))"

# ── stop stale unit ────────────────────────────────────────────────────────────
if systemctl --user is-active --quiet "$UNIT" 2>/dev/null; then
    step "Stopping existing $UNIT unit"
    kill_mode="$(systemctl --user show -p KillMode --value "$UNIT" 2>/dev/null || true)"
    if [[ "$kill_mode" != "process" ]]; then
        abort "refusing to stop $UNIT with KillMode=${kill_mode:-unknown}; live workers may share its cgroup"
    fi
    [[ $DRY_RUN -eq 1 ]] || systemctl --user stop "$UNIT" 2>/dev/null || true
    sleep 1
fi

# ── ensure dispatch dir + log file ────────────────────────────────────────────
[[ $DRY_RUN -eq 1 ]] || mkdir -p "$DISPATCH_DIR"
[[ $DRY_RUN -eq 1 ]] || touch "$OUT_LOG"

# ── launch ────────────────────────────────────────────────────────────────────
CMD=(
    systemd-run --user --unit="$UNIT"
    -p OOMPolicy=continue
    -p Restart=always
    -p KillMode=process
    -p "StandardOutput=append:${OUT_LOG}"
    -p StandardError=inherit
    -p StandardInput=null
    -p "WorkingDirectory=${HECKE_ROOT}"
    bash magma/scripts/dispatch.sh
)

step "Launch command:"
printf '  %s\n' "${CMD[@]}"

if [[ $DRY_RUN -eq 1 ]]; then
    step "DRY_RUN=1 — no action taken"
    exit 0
fi

"${CMD[@]}"

# ── verify ────────────────────────────────────────────────────────────────────
sleep 2
if systemctl --user is-active --quiet "$UNIT" 2>/dev/null; then
    step "Unit $UNIT is active ✓"
    echo "  OOMPolicy:  $(systemctl --user show -p OOMPolicy --value "$UNIT" 2>/dev/null || echo unknown)"
    echo "  Restart:    $(systemctl --user show -p Restart --value "$UNIT" 2>/dev/null || echo unknown)"
    echo "  KillMode:   $(systemctl --user show -p KillMode --value "$UNIT" 2>/dev/null || echo unknown)"
    echo "  Output log: $OUT_LOG"
    echo ""
    echo "Useful commands:"
    echo "  systemctl --user status $UNIT"
    echo "  systemctl --user stop $UNIT"
    echo "  tail -f $OUT_LOG"
    echo "  tail -f $HECKE_ROOT/dispatch/history.log"
else
    step "WARNING: unit $UNIT not active after launch — check journalctl --user -u $UNIT"
    systemctl --user status "$UNIT" 2>&1 | head -20 || true
    exit 1
fi
