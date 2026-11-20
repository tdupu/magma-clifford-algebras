#!/usr/bin/env bash
# test-260-reap-prunes-zombies.sh — regression for issue #260
#
# reap_workers() had a bug where live rows were written to stdout instead of
# the temp file, and the loop read from the temp copy instead of the original.
# This meant every reap cycle restored the unchanged original, leaving dead
# worker rows (zombie inflight entries) in inflight.txt forever.
#
# This test:
#   1. Seeds inflight.txt with one live PID ($$ = this script) and one dead PID
#      (99999, which is never a valid running process in this context).
#   2. Sources dispatch.sh (BASH_SOURCE guard prevents main() from running).
#   3. Calls reap_workers().
#   4. Asserts the live PID row is still in inflight.txt.
#   5. Asserts the dead PID row has been removed.
#
# Exit 0 on pass, 1 on any assertion failure.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$REPO_ROOT/magma/scripts/dispatch.sh"

[[ -f "$DISPATCH_SH" ]] || { echo "SKIP: dispatch.sh not found at $DISPATCH_SH" >&2; exit 0; }

# ── isolated sandbox ──────────────────────────────────────────────────────────

root="$(mktemp -d -t test-260-XXXXXX)"
cleanup() { rm -rf "$root"; }
trap cleanup EXIT

mkdir -p "$root/dispatch/logs" "$root/dispatch/locks"
touch "$root/dispatch/history.log"

# ── override dispatch.sh globals before sourcing ──────────────────────────────
# dispatch.sh reads these module-level vars; set them to sandbox paths so log()
# writes to our sandbox history and lock_release targets our sandbox locks dir.
export DISPATCH_DIR="$root/dispatch"
export INFLIGHT="$root/dispatch/inflight.txt"
export HISTORY="$root/dispatch/history.log"
export LOCKS_DIR="$root/dispatch/locks"
# #275 / he-h7q9: reap_workers now invokes fingerprint_silent_exit on dead
# workers, which writes JSON sidecars under FINGERPRINT_DIR_BASE. Sandbox it
# so the test doesn't leak files into the production dispatch/ directory.
export FINGERPRINT_DIR_BASE="$root/dispatch/fingerprints"

# Source dispatch.sh — BASH_SOURCE guard prevents main() from running.
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

# After sourcing, reassign so the sourced functions see our overrides.
DISPATCH_DIR="$root/dispatch"
INFLIGHT="$root/dispatch/inflight.txt"
HISTORY="$root/dispatch/history.log"
LOCKS_DIR="$root/dispatch/locks"
FINGERPRINT_DIR_BASE="$root/dispatch/fingerprints"

# ── seed inflight.txt ─────────────────────────────────────────────────────────

LIVE_PID=$$        # this script's PID — definitely alive
DEAD_PID=99999     # almost certainly not running; kill -0 will fail

EPOCH_NOW="$(date +%s)"

printf '%s|5|subs|2.1.m4.1|index=2|%s\n' "$LIVE_PID" "$EPOCH_NOW"  > "$INFLIGHT"
printf '%s|5|subs|2.1.m4.1|index=3|%s\n' "$DEAD_PID" "$EPOCH_NOW" >> "$INFLIGHT"

# Verify both rows seeded correctly
if [[ "$(wc -l < "$INFLIGHT" | tr -d ' ')" -ne 2 ]]; then
    echo "FAIL[setup]: expected 2 rows in inflight, seeding failed"
    exit 1
fi

# ── also seed a lock dir for the dead worker (to verify lock_release fires) ──

DEAD_LOCK_KEY="subs/2.1.m4.1/index=3"
mkdir -p "$LOCKS_DIR/$DEAD_LOCK_KEY"

# ── call reap_workers ─────────────────────────────────────────────────────────

reap_workers

# ── assertions ────────────────────────────────────────────────────────────────

pass=0
fail=0

# 1. Live PID row is still present
if grep -qF "${LIVE_PID}|" "$INFLIGHT"; then
    echo "PASS[live-row]: live PID $LIVE_PID row retained in inflight.txt"
    (( pass++ ))
else
    echo "FAIL[live-row]: live PID $LIVE_PID row missing from inflight.txt"
    (( fail++ ))
fi

# 2. Dead PID row has been removed
if grep -qF "${DEAD_PID}|" "$INFLIGHT"; then
    echo "FAIL[dead-row]: dead PID $DEAD_PID row still present in inflight.txt (zombie not pruned)"
    (( fail++ ))
else
    echo "PASS[dead-row]: dead PID $DEAD_PID row pruned from inflight.txt"
    (( pass++ ))
fi

# 3. Exactly one row remains
REMAINING="$(wc -l < "$INFLIGHT" | tr -d ' ')"
if [[ "$REMAINING" -eq 1 ]]; then
    echo "PASS[row-count]: exactly 1 row remains in inflight.txt"
    (( pass++ ))
else
    echo "FAIL[row-count]: expected 1 row, got $REMAINING"
    cat "$INFLIGHT" | sed 's/^/  /'
    (( fail++ ))
fi

# 4. Dead worker's lock was released
if [[ -d "$LOCKS_DIR/$DEAD_LOCK_KEY" ]]; then
    echo "FAIL[lock-release]: lock dir for dead worker still exists"
    (( fail++ ))
else
    echo "PASS[lock-release]: lock dir for dead worker removed"
    (( pass++ ))
fi

# ── summary ───────────────────────────────────────────────────────────────────

echo ""
echo "test-260-reap-prunes-zombies.sh: $pass passed, $fail failed"

[[ "$fail" -eq 0 ]]
