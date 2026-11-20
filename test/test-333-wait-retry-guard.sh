#!/usr/bin/env bash
# test-333-wait-retry-guard.sh
#
# Regression suite for #333 (he-rg5r): the case "$status" in WAIT) branch
# of reap_workers must call record_error_and_check_max so that
# MAX_ITEM_ERRORS counts WAIT exits too. Prior to this fix, a worker
# that emitted `DISPATCH: WAIT reason=<dep_missing>` on every invocation
# would loop indefinitely — MAX_ITEM_ERRORS only counted ERROR and the
# no-DISPATCH path (the latter wired in commit a0c5657 for #312).
#
# After the fix, the WAIT branch mirrors the ERROR branch: counter
# increments on every WAIT, and the .skip sentinel fires once the
# count reaches MAX_ITEM_ERRORS (default 3).
#
# Structural tests only — no Magma invocation.
# Run from magma/test/:  bash test-333-wait-retry-guard.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# T1: dispatch.sh syntax check
if bash -n "$DISPATCH_SH" 2>/dev/null; then
    check_pass "T1: dispatch.sh parses cleanly"
else
    echo "FAIL: dispatch.sh syntax error"; exit 1
fi

# T2: static — the WAIT) branch in reap_workers calls
# record_error_and_check_max (this is the #333 fix).
reap_body=$(awk '/^reap_workers\(\)/,/^}/' "$DISPATCH_SH")
# Extract just the WAIT) clause up to its terminating ;; — robust to
# whitespace and adjacent ERROR) sibling.
wait_clause=$(echo "$reap_body" | awk '
    /WAIT\)/        { capture=1 }
    capture          { print }
    capture && /;;/  { capture=0 }
')
if echo "$wait_clause" | grep -q 'record_error_and_check_max'; then
    check_pass "T2: WAIT) branch calls record_error_and_check_max"
else
    check_fail "T2: WAIT) branch calls record_error_and_check_max" \
               "expected record_error_and_check_max call in WAIT case clause"
fi

# T3 + T4 + T5: Behavioral — reap_workers writes error-count file +
# .skip sentinel for a worker that emits DISPATCH: WAIT.

ROOT="$(mktemp -d)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

mkdir -p "$ROOT/DATA" "$ROOT/dispatch/locks" "$ROOT/dispatch/logs"
INFLIGHT_FILE="$ROOT/dispatch/inflight.txt"
HISTORY="$ROOT/dispatch/history.log"
: > "$INFLIGHT_FILE"

# Source dispatch.sh (silences conf-file warnings on a fresh tmpdir).
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

DATA_DIR="$ROOT/DATA"
DISPATCH_DIR="$ROOT/dispatch"
INFLIGHT="$ROOT/dispatch/inflight.txt"
LOCKS_DIR="$ROOT/dispatch/locks"
MAX_ITEM_ERRORS=3   # override conf-sourced value (conf sets it to 0 in test env)

log_error() { echo "[ERROR] $*" >> "$HISTORY"; }
log_done()  { echo "[DONE ] $*" >> "$HISTORY"; }
log_skip()  { echo "[SKIP ] $*" >> "$HISTORY"; }
log_warn()  { echo "[WARN ] $*" >> "$HISTORY"; }

# Synthetic dead PIDs: numbers well above any real PID on macOS/Linux.
DEAD_PID=1100001
OUT_LOG="$DISPATCH_DIR/logs/worker-${DEAD_PID}.out"
# Emit a WAIT line so reap_workers takes the WAIT branch.
printf 'DISPATCH: WAIT reason=test_dependency_missing\n' > "$OUT_LOG"

EPOCH=$(( $(date +%s) - 10 ))
STEP="ranks-gamma0"
ORDER="2.2.m8.2.4.1.2.4.1.1"
ITEM="2.2.m8.2.4.1.2.4.1.1.11.1"
printf '%s|8|%s|%s|%s|%s\n' "$DEAD_PID" "$STEP" "$ORDER" "$ITEM" "$EPOCH" \
    > "$INFLIGHT_FILE"

# Pass 1: one WAIT exit → counter increments to 1, no sentinel yet.
reap_workers 2>/dev/null
EC_FILE="$(error_count_path "$STEP" "$ORDER" "$ITEM")"
if [[ -f "$EC_FILE" && "$(cat "$EC_FILE")" == "1" ]]; then
    check_pass "T3: reap_workers wrote error-count=1 after first WAIT exit"
else
    check_fail "T3: reap_workers wrote error-count file for WAIT exit" \
               "expected $EC_FILE with count=1, got $([[ -f $EC_FILE ]] && cat "$EC_FILE" || echo missing)"
fi

# Pass 2 + 3: two more WAIT exits → counter=3, .skip sentinel fires.
for i in 2 3; do
    printf '%s|8|%s|%s|%s|%s\n' "$DEAD_PID" "$STEP" "$ORDER" "$ITEM" "$EPOCH" \
        > "$INFLIGHT_FILE"
    reap_workers 2>/dev/null
done

if [[ -f "$EC_FILE" && "$(cat "$EC_FILE")" == "3" ]]; then
    check_pass "T4: error-count reached 3 after three WAIT exits"
else
    check_fail "T4: error-count reached 3 after three WAIT exits" \
               "got count=$([[ -f $EC_FILE ]] && cat "$EC_FILE" || echo missing)"
fi

if [[ -f "${EC_FILE}.skip" ]]; then
    check_pass "T5: .skip sentinel written after MAX_ITEM_ERRORS=3 WAIT exits"
else
    check_fail "T5: .skip sentinel written after MAX_ITEM_ERRORS=3 WAIT exits" \
               "expected ${EC_FILE}.skip"
fi

echo ""
echo "test-333-wait-retry-guard.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
