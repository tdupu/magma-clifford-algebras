#!/usr/bin/env bash
# test-317-ranks-retry-guard.sh
#
# Regression suite for #317 Part 1: ranks-gamma0 and ranks-subs no-DISPATCH
# exits now go through record_error_and_check_max, giving them the same retry
# guard as cbmf-gamma0 and cbmf-sub.
#
# Prior to this change, ranks-gamma0 workers that OOM-crashed (empty .out +
# .err) accumulated 0 error-count entries and looped indefinitely. After this
# change, after MAX_ITEM_ERRORS (default 3) no-dispatch exits, the item gets a
# .skip sentinel and is shelved.
#
# Structural tests only — no Magma invocation.
# Run from magma/test/:  bash test-317-ranks-retry-guard.sh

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

# T2: record_error_and_check_max is called on the no-DISPATCH path
# (unconditionally — covers ALL steps including ranks-gamma0 and ranks-subs)
reap_body=$(awk '/^reap_workers\(\)/,/^}/' "$DISPATCH_SH")
if echo "$reap_body" | grep -q 'record_error_and_check_max "\$step" "\$order" "\$item" "\$fp_class"'; then
    check_pass "T2: no-DISPATCH path calls record_error_and_check_max unconditionally"
else
    check_fail "T2: no-DISPATCH path calls record_error_and_check_max unconditionally" \
               "expected record_error_and_check_max call in no-dispatch branch"
fi

# T3: record_error_and_check_max creates the error-count dir via mkdir -p
erac_body=$(awk '/^record_error_and_check_max\(\)/,/^}/' "$DISPATCH_SH")
if echo "$erac_body" | grep -q 'mkdir -p'; then
    check_pass "T3: record_error_and_check_max creates dir with mkdir -p"
else
    check_fail "T3: record_error_and_check_max creates dir with mkdir -p"
fi

# T4 + T5: Behavioral — reap_workers writes error-count file for ranks-gamma0
# and ranks-subs on no-dispatch exit

ROOT="$(mktemp -d)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

mkdir -p "$ROOT/DATA" "$ROOT/dispatch/locks" "$ROOT/dispatch/logs"
INFLIGHT_FILE="$ROOT/dispatch/inflight.txt"
HISTORY="$ROOT/dispatch/history.log"
: > "$INFLIGHT_FILE"

# Source dispatch.sh
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

DATA_DIR="$ROOT/DATA"
DISPATCH_DIR="$ROOT/dispatch"
INFLIGHT="$ROOT/dispatch/inflight.txt"
LOCKS_DIR="$ROOT/dispatch/locks"
# dispatch.sh derives these from the real DISPATCH_DIR when sourced.
HISTORY="$ROOT/dispatch/history.log"
FINGERPRINT_DIR_BASE="$ROOT/dispatch/fingerprints"
MAX_ITEM_ERRORS=3  # override conf-sourced value (conf sets it to 0 in test env)

log_error() { echo "[ERROR] $*" >> "$HISTORY"; }
log_done()  { echo "[DONE ] $*" >> "$HISTORY"; }
log_skip()  { echo "[SKIP ] $*" >> "$HISTORY"; }
log_warn()  { echo "[WARN ] $*" >> "$HISTORY"; }

# Synthetic dead PIDs: use numbers well above any real PID on macOS/Linux.
DEAD_PID=1000001
OUT_LOG="$DISPATCH_DIR/logs/worker-${DEAD_PID}.out"
: > "$OUT_LOG"   # empty → no DISPATCH: line

# Test T4: ranks-gamma0
EPOCH=$(( $(date +%s) - 10 ))
printf '%s|8|ranks-gamma0|2.2.m8.2.4.1.2.4.1.1|2.2.m8.2.4.1.2.4.1.1.11.1|%s\n' \
    "$DEAD_PID" "$EPOCH" > "$INFLIGHT_FILE"

reap_workers 2>/dev/null
EC_FILE="$(error_count_path "ranks-gamma0" "2.2.m8.2.4.1.2.4.1.1" "2.2.m8.2.4.1.2.4.1.1.11.1")"
if [[ -f "$EC_FILE" ]]; then
    count=$(cat "$EC_FILE")
    check_pass "T4: reap_workers wrote error-count file for ranks-gamma0 (count=$count)"
else
    check_fail "T4: reap_workers wrote error-count file for ranks-gamma0" \
               "expected $EC_FILE"
fi

# Test T5: ranks-subs
DEAD_PID2=1000002
OUT_LOG2="$DISPATCH_DIR/logs/worker-${DEAD_PID2}.out"
: > "$OUT_LOG2"
EPOCH2=$(( $(date +%s) - 10 ))
printf '%s|7|ranks-subs|2.2.m8.2.4.1.2.4.1.1|2.2.m8.2.4.1.2.4.1.1.10.abc.a|%s\n' \
    "$DEAD_PID2" "$EPOCH2" > "$INFLIGHT_FILE"

reap_workers 2>/dev/null
EC_FILE2="$(error_count_path "ranks-subs" "2.2.m8.2.4.1.2.4.1.1" "2.2.m8.2.4.1.2.4.1.1.10.abc.a")"
if [[ -f "$EC_FILE2" ]]; then
    count2=$(cat "$EC_FILE2")
    check_pass "T5: reap_workers wrote error-count file for ranks-subs (count=$count2)"
else
    check_fail "T5: reap_workers wrote error-count file for ranks-subs" \
               "expected $EC_FILE2"
fi

# T6: After MAX_ITEM_ERRORS=3 no-dispatch exits, .skip sentinel is written
DEAD_PID3=1000003
OUT_LOG3="$DISPATCH_DIR/logs/worker-${DEAD_PID3}.out"
: > "$OUT_LOG3"
EPOCH3=$(( $(date +%s) - 10 ))
ITEM3="2.2.m8.2.4.1.2.4.1.1.11.3"
ORDER3="2.2.m8.2.4.1.2.4.1.1"

# Pre-seed the count file at 2 (one away from MAX_ITEM_ERRORS=3)
EC3="$(error_count_path "ranks-gamma0" "$ORDER3" "$ITEM3")"
mkdir -p "$(dirname "$EC3")"
echo "2" > "$EC3"

printf '%s|8|ranks-gamma0|%s|%s|%s\n' "$DEAD_PID3" "$ORDER3" "$ITEM3" "$EPOCH3" \
    > "$INFLIGHT_FILE"

MAX_ITEM_ERRORS=3 reap_workers 2>/dev/null

if [[ -f "${EC3}.skip" ]]; then
    check_pass "T6: .skip sentinel written after MAX_ITEM_ERRORS=3 no-dispatch exits"
else
    check_fail "T6: .skip sentinel written after MAX_ITEM_ERRORS=3 no-dispatch exits" \
               "expected ${EC3}.skip"
fi

echo ""
echo "test-317-ranks-retry-guard.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
