#!/usr/bin/env bash
# test-330-sl2-pre-check.sh
#
# Regression suite for hecke#330 sl2 pre-check half — the named follow-up to
# he-rg5r/he-3mc8 retry-guard (cluster-B verdict 2026-06-22).
#
# Prior to this change, ranks-gamma0 items injected into the priority queue
# would be dispatched even when their sl2 dependency ($DATA_DIR/sl2/$order)
# did not yet exist. The worker would then exit with no DISPATCH: line and
# the retry-guard (#317) would shitlist the item after MAX_ITEM_ERRORS=3.
# This wasted three full worker spawn cycles per item just to detect a
# missing precondition we could check up-front.
#
# After this change, drain_priority_queue checks the sl2 file before
# dispatching ranks-gamma0 and emits a SKIP log when it is missing, so the
# item is left in the queue for a future poll cycle (after sl2 lands).
#
# Structural + behavioral tests, no Magma invocation.
# Run from magma/test/:  bash test-330-sl2-pre-check.sh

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

# T2: sl2 pre-check guard exists in drain_priority_queue
drain_body=$(awk '/^drain_priority_queue\(\)/,/^}/' "$DISPATCH_SH")
if echo "$drain_body" | grep -q 'reason=sl2-missing'; then
    check_pass "T2: drain_priority_queue contains sl2-missing skip guard"
else
    check_fail "T2: drain_priority_queue contains sl2-missing skip guard" \
               "expected SKIP log with reason=sl2-missing"
fi

# T3: guard tests the sl2 file path keyed by algebra label
if echo "$drain_body" | grep -q '! -f "\$DATA_DIR/sl2/\$_sl2_alg"'; then
    check_pass "T3: sl2 pre-check tests \$DATA_DIR/sl2/\$_sl2_alg"
else
    check_fail "T3: sl2 pre-check tests \$DATA_DIR/sl2/\$_sl2_alg" \
               "expected -f test on sl2 path keyed by algebra label"
fi

# T4-T8: Behavioral — set up a sandbox and drive drain_priority_queue.

ROOT="$(mktemp -d)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

mkdir -p "$ROOT/DATA/sl2" "$ROOT/dispatch/locks" "$ROOT/dispatch/logs"
PRIORITY_FILE="$ROOT/dispatch/priority.conf"
INFLIGHT_FILE="$ROOT/dispatch/inflight.txt"
HISTORY_FILE="$ROOT/dispatch/history.log"
: > "$INFLIGHT_FILE"
: > "$HISTORY_FILE"

# Source dispatch.sh so we get the real drain_priority_queue.
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

# Override globals to point at the sandbox.
DATA_DIR="$ROOT/DATA"
DISPATCH_DIR="$ROOT/dispatch"
INFLIGHT="$INFLIGHT_FILE"
LOCKS_DIR="$ROOT/dispatch/locks"
HISTORY="$HISTORY_FILE"
PRIORITY="$PRIORITY_FILE"
DISPATCH_EXCLUDE_ORDERS=""

# Mock collaborators so the loop body executes deterministically without
# touching the real data layout or spawning real workers.
SPAWN_CALLS=()
spawn_worker() { SPAWN_CALLS+=("$*"); return 0; }
item_inflight() { return 1; }       # nothing currently in-flight
gamma0_has_ranks() { return 1; }    # not done — case-statement falls through
sub_has_ranks() { return 1; }
subs_index_done() { return 1; }
is_pending_orders_algebra() { return 0; }
cbmf_gamma0_done() { return 1; }
cbmf_sub_done() { return 1; }
log_skip()  { echo "[SKIP ] $*" >> "$HISTORY"; }
log_start() { echo "[START] $*" >> "$HISTORY"; }
log_warn()  { echo "[WARN ] $*" >> "$HISTORY"; }
log_error() { echo "[ERROR] $*" >> "$HISTORY"; }
log_done()  { echo "[DONE ] $*" >> "$HISTORY"; }
log_info()  { echo "[INFO ] $*" >> "$HISTORY"; }

ORDER="2.1.m4.1.2.1.1.2.1.1"
ALG="${ORDER%%.m*}"
ITEM="$ORDER-17.3"

# T4: sl2 missing → SKIP log emitted
SPAWN_CALLS=()
: > "$HISTORY"
echo "step=ranks-gamma0 order=$ORDER item=$ITEM" > "$PRIORITY"
drain_priority_queue 10 >/dev/null
if grep -q "step=ranks-gamma0.*order=$ORDER.*reason=sl2-missing" "$HISTORY"; then
    check_pass "T4: SKIP log emitted when sl2 file is missing"
else
    check_fail "T4: SKIP log emitted when sl2 file is missing" \
               "history: $(tr '\n' ';' < "$HISTORY")"
fi

# T5: sl2 missing → spawn_worker NOT called
if [[ ${#SPAWN_CALLS[@]} -eq 0 ]]; then
    check_pass "T5: spawn_worker not called when sl2 missing"
else
    check_fail "T5: spawn_worker not called when sl2 missing" \
               "got ${#SPAWN_CALLS[@]} call(s): ${SPAWN_CALLS[*]}"
fi

# T6: sl2 present → spawn_worker IS called (negative control)
SPAWN_CALLS=()
: > "$HISTORY"
touch "$DATA_DIR/sl2/$ALG"
echo "step=ranks-gamma0 order=$ORDER item=$ITEM" > "$PRIORITY"
drain_priority_queue 10 >/dev/null
if [[ ${#SPAWN_CALLS[@]} -eq 1 ]] && [[ "${SPAWN_CALLS[0]}" == *"ranks-gamma0 $ORDER $ITEM"* ]]; then
    check_pass "T6: spawn_worker called when sl2 exists"
else
    check_fail "T6: spawn_worker called when sl2 exists" \
               "calls=${#SPAWN_CALLS[@]} first='${SPAWN_CALLS[0]:-}'"
fi

# T7: wildcard order=* + step=ranks (post-remap) uses item label, not "*"
SPAWN_CALLS=()
: > "$HISTORY"
rm -f "$DATA_DIR/sl2/$ALG"
echo "step=ranks order=* item=label=$ORDER" > "$PRIORITY"
drain_priority_queue 10 >/dev/null
if grep -q "step=ranks-gamma0.*order=$ORDER.*reason=sl2-missing" "$HISTORY" \
   && [[ ${#SPAWN_CALLS[@]} -eq 0 ]]; then
    check_pass "T7: wildcard order=* — sl2 pre-check uses item label, not '*'"
else
    check_fail "T7: wildcard order=* — sl2 pre-check uses item label, not '*'" \
               "history: $(tr '\n' ';' < "$HISTORY") spawns=${#SPAWN_CALLS[@]}"
fi

# T8: do_over=true still triggers sl2 pre-check (dep can't be skipped)
SPAWN_CALLS=()
: > "$HISTORY"
echo "step=ranks-gamma0 order=$ORDER item=$ITEM do_over=true" > "$PRIORITY"
drain_priority_queue 10 >/dev/null
if grep -q "reason=sl2-missing" "$HISTORY" && [[ ${#SPAWN_CALLS[@]} -eq 0 ]]; then
    check_pass "T8: sl2 pre-check applies even when do_over=true"
else
    check_fail "T8: sl2 pre-check applies even when do_over=true" \
               "history: $(tr '\n' ';' < "$HISTORY") spawns=${#SPAWN_CALLS[@]}"
fi

# T9: non-ranks-gamma0 steps untouched (e.g. sl2 step itself bypasses the new guard)
SPAWN_CALLS=()
: > "$HISTORY"
rm -f "$DATA_DIR/sl2/$ALG"
# sl2 step has its own done-predicate (line 1361), and our pre-check is
# ranks-gamma0-only — so a missing sl2 file should dispatch the sl2 worker.
echo "step=sl2 order=$ORDER item=$ORDER" > "$PRIORITY"
drain_priority_queue 10 >/dev/null
if [[ ${#SPAWN_CALLS[@]} -eq 1 ]] && [[ "${SPAWN_CALLS[0]}" == *"sl2 $ORDER"* ]]; then
    check_pass "T9: sl2 step itself not blocked by the new pre-check"
else
    check_fail "T9: sl2 step itself not blocked by the new pre-check" \
               "calls=${#SPAWN_CALLS[@]} first='${SPAWN_CALLS[0]:-}'"
fi

echo ""
echo "test-330-sl2-pre-check.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
