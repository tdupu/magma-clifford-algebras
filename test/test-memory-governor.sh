#!/usr/bin/env bash
# test-memory-governor.sh — bash test fixture for dispatch.sh memory governor
# (Component 2: he-6g3f.5, spec: .claude/plans/memory-governor-and-ranks-fastpath.md)
#
# Sources dispatch.sh (source-without-main guard at line 2025+) and asserts:
#   1. Spawn gate: fill_slots skips spawning below MEM_SPAWN_FLOOR_GIB
#   2. Reaper selection: mem_reap_newest picks the worker with max start_epoch
#   3. 3-reap parking: item reaped 3× gets .park sentinel; not re-queued
#   4. SPAWN>REAP sanity: reload_conf swaps inverted MEM_*_FLOOR_GIB values
#
# Exit 0 = all pass; exit 1 = any failure.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$REPO_ROOT/magma/scripts/dispatch.sh"

[[ -f "$DISPATCH_SH" ]] || { echo "SKIP: dispatch.sh not found at $DISPATCH_SH" >&2; exit 0; }

root="$(mktemp -d -t test-mem-gov-XXXXXX)"
cleanup() { rm -rf "$root"; }
trap cleanup EXIT

# ── test environment ──────────────────────────────────────────────────────────
export DISPATCH_DIR="$root/dispatch"
export INFLIGHT="$DISPATCH_DIR/inflight.txt"
export HISTORY="$DISPATCH_DIR/history.log"
export LOCKS_DIR="$DISPATCH_DIR/locks"
export DATA_DIR="$root/mock-data"
export PRIORITY="$DISPATCH_DIR/priority.conf"
export STUCK_TIERS_DIR="$DISPATCH_DIR/stuck-tiers"

mkdir -p "$DISPATCH_DIR" "$DISPATCH_DIR/logs" "$LOCKS_DIR" "$STUCK_TIERS_DIR"
touch "$INFLIGHT" "$HISTORY" "$PRIORITY"

# Source dispatch.sh without starting main().
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

# Re-assign module-level vars to test paths (some are initialised before
# DATA_DIR was exported and may have picked up the real repo's dispatch/).
DISPATCH_DIR="$root/dispatch"
INFLIGHT="$DISPATCH_DIR/inflight.txt"
HISTORY="$DISPATCH_DIR/history.log"
LOCKS_DIR="$DISPATCH_DIR/locks"
DATA_DIR="$root/mock-data"
PRIORITY="$DISPATCH_DIR/priority.conf"
STUCK_TIERS_DIR="$DISPATCH_DIR/stuck-tiers"
REAP_COUNTS_DIR="$DISPATCH_DIR/reap-counts"
MEMORY_LOG="$DISPATCH_DIR/memory.log"

# ── helpers ───────────────────────────────────────────────────────────────────
TEST_PASS=0
TEST_FAIL=0

_pass() { printf '  PASS: %s\n' "$1"; (( TEST_PASS++ )) || true; }
_fail() { printf '  FAIL: %s\n' "$1"; (( TEST_FAIL++ )) || true; }

assert_eq() {
    local desc="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then _pass "$desc"
    else _fail "$desc (expected $(printf '%q' "$expected"), got $(printf '%q' "$actual"))"; fi
}

assert_file_exists() {
    local desc="$1" path="$2"
    if [[ -f "$path" ]]; then _pass "$desc"
    else _fail "$desc (file absent: $path)"; fi
}

assert_file_absent() {
    local desc="$1" path="$2"
    if [[ ! -f "$path" ]]; then _pass "$desc"
    else _fail "$desc (file unexpectedly present: $path)"; fi
}

# ── test 1: spawn gate ───────────────────────────────────────────────────────
echo "Test 1: spawn gate (fill_slots blocks below MEM_SPAWN_FLOOR_GIB)"

# Stub spawn_worker to count calls without actually spawning.
SPAWN_CALL_COUNT=0
spawn_worker() { (( SPAWN_CALL_COUNT++ )) || true; return 0; }

# Stub all enumerators so fill_slots has at least one candidate to attempt.
enum_pending_cbmf_gamma0() { printf 'testorder\ttestlabel\n'; }
enum_pending_cbmf_sub()    { :; }
enum_pending_ranks_gamma0() { :; }
enum_pending_ranks_subs()  { :; }
enum_pending_gamma0_pp()   { :; }
enum_pending_gamma0_comp() { :; }
enum_pending_subs()        { :; }
enum_pending_sl2()         { :; }
enum_pending_orders()      { :; }
drain_priority_queue()     { echo "0"; }

MEM_SPAWN_FLOOR_GIB=100
MEM_REAP_FLOOR_GIB=25
TARGET=10
DIMS="2"
TIER_CBMF="true";         TIER_CBMF_MAX=0
TIER_RANKS_GAMMA0="true"; TIER_RANKS_GAMMA0_MAX=0
TIER_RANKS_SUBS="true";   TIER_RANKS_SUBS_MIN=0; TIER_RANKS_SUBS_MAX=0
TIER_SL2="true";          TIER_SL2_MIN=0
TIER_ORDERS="false";      TIER_ORDERS_MIN=0
TIER_GAMMA0_PP="false";   TIER_GAMMA0_PP_MIN=0; TIER_GAMMA0_PP_MAX=40
TIER_SUBS="false";        TIER_SUBS_MAX=20
TIER_GAMMA0_COMPOSITE="false"; TIER_GAMMA0_COMPOSITE_MAX="$TARGET"

# 50 GiB available, 100 GiB floor → gate must block.
SPAWN_CALL_COUNT=0
DISPATCH_MEM_AVAIL_KIB=$(( 50 * 1048576 ))
fill_slots 2>/dev/null
assert_eq "gate blocks spawn below floor" "0" "$SPAWN_CALL_COUNT"

# 150 GiB available, 100 GiB floor → spawning must proceed.
SPAWN_CALL_COUNT=0
DISPATCH_MEM_AVAIL_KIB=$(( 150 * 1048576 ))
fill_slots 2>/dev/null
if (( SPAWN_CALL_COUNT > 0 )); then _pass "gate allows spawn above floor"
else _fail "gate allows spawn above floor (spawn_worker never called)"; fi

unset DISPATCH_MEM_AVAIL_KIB

# ── test 2: reaper selects max start_epoch ───────────────────────────────────
echo
echo "Test 2: reaper selects max start_epoch"

sleep 600 & T2_PID_OLD=$!
sleep 600 & T2_PID_MED=$!
sleep 600 & T2_PID_NEW=$!

: > "$INFLIGHT"
printf '%s|8|ranks-gamma0|testorder|old-label|100\n'  "$T2_PID_OLD" >> "$INFLIGHT"
printf '%s|8|ranks-gamma0|testorder|med-label|500\n'  "$T2_PID_MED" >> "$INFLIGHT"
printf '%s|8|ranks-gamma0|testorder|new-label|1000\n' "$T2_PID_NEW" >> "$INFLIGHT"

mem_reap_newest 2>/dev/null

# new-label (epoch 1000) should be removed from inflight; others stay.
# Use || true (not || echo 0): grep -c exits 1 on no match but still prints "0".
T2_NEW_LINES="$(grep -c "^${T2_PID_NEW}|" "$INFLIGHT" 2>/dev/null || true)"
T2_OLD_LINES="$(grep -c "^${T2_PID_OLD}|" "$INFLIGHT" 2>/dev/null || true)"
T2_MED_LINES="$(grep -c "^${T2_PID_MED}|" "$INFLIGHT" 2>/dev/null || true)"
assert_eq "newest (epoch 1000) removed from inflight" "0" "$T2_NEW_LINES"
assert_eq "oldest (epoch 100) still in inflight"      "1" "$T2_OLD_LINES"
assert_eq "middle (epoch 500) still in inflight"      "1" "$T2_MED_LINES"

# Reap count for new-label should be 1.
T2_RPATH="$(reap_count_path "ranks-gamma0" "testorder" "new-label")"
assert_eq "new-label reap count=1 after first reap" "1" "$(cat "$T2_RPATH" 2>/dev/null || echo 0)"

kill "$T2_PID_OLD" "$T2_PID_MED" "$T2_PID_NEW" 2>/dev/null || true
: > "$INFLIGHT"

# ── test 3: 3-reap parking ───────────────────────────────────────────────────
echo
echo "Test 3: 3-reap parking (item parked after 3 reaps, not re-queued)"

T3_STEP="ranks-gamma0"
T3_ORDER="parkorder"
T3_ITEM="park-label"
T3_RPATH="$(reap_count_path "$T3_STEP" "$T3_ORDER" "$T3_ITEM")"
rm -f "$T3_RPATH" "${T3_RPATH}.park"
: > "$PRIORITY"

# Reap 1
sleep 600 & T3_PID=$!
: > "$INFLIGHT"
printf '%s|8|%s|%s|%s|1000\n' "$T3_PID" "$T3_STEP" "$T3_ORDER" "$T3_ITEM" >> "$INFLIGHT"
mem_reap_newest 2>/dev/null
assert_eq "reap 1: count=1"     "1" "$(cat "$T3_RPATH" 2>/dev/null || echo 0)"
assert_file_absent "reap 1: no .park yet" "${T3_RPATH}.park"

# Reap 2
sleep 600 & T3_PID=$!
: > "$INFLIGHT"
printf '%s|8|%s|%s|%s|1000\n' "$T3_PID" "$T3_STEP" "$T3_ORDER" "$T3_ITEM" >> "$INFLIGHT"
mem_reap_newest 2>/dev/null
assert_eq "reap 2: count=2"     "2" "$(cat "$T3_RPATH" 2>/dev/null || echo 0)"
assert_file_absent "reap 2: no .park yet" "${T3_RPATH}.park"

# Reap 3 → must park
sleep 600 & T3_PID=$!
: > "$INFLIGHT"
printf '%s|8|%s|%s|%s|1000\n' "$T3_PID" "$T3_STEP" "$T3_ORDER" "$T3_ITEM" >> "$INFLIGHT"
mem_reap_newest 2>/dev/null
assert_eq "reap 3: count=3"     "3" "$(cat "$T3_RPATH" 2>/dev/null || echo 0)"
assert_file_exists "reap 3: .park sentinel written" "${T3_RPATH}.park"

# After parking: item must NOT be re-queued into priority.conf.
T3_PQ_MATCH="$(grep "item=$T3_ITEM" "$PRIORITY" 2>/dev/null || true)"
assert_eq "reap 3: item not re-queued to priority.conf" "" "$T3_PQ_MATCH"

: > "$INFLIGHT"
rm -f "$T3_RPATH" "${T3_RPATH}.park"

# ── test 4: SPAWN>REAP sanity in reload_conf ─────────────────────────────────
echo
echo "Test 4: SPAWN>REAP sanity swap in reload_conf"

T4_CONF="$(mktemp -t test-dispatch-conf-XXXXXX)"
cat > "$T4_CONF" <<'CONF'
MEM_SPAWN_FLOOR_GIB=25
MEM_REAP_FLOOR_GIB=100
CONF

# Force reload by resetting mtime sentinel.
CONF="$T4_CONF"
LAST_CONF_MTIME=0
reload_conf 2>/dev/null

assert_eq "sanity swap: SPAWN becomes larger value (100)" "100" "$MEM_SPAWN_FLOOR_GIB"
assert_eq "sanity swap: REAP becomes smaller value (25)"  "25"  "$MEM_REAP_FLOOR_GIB"

rm -f "$T4_CONF"

# ── summary ───────────────────────────────────────────────────────────────────
echo
printf 'test-memory-governor: %d passed, %d failed\n' "$TEST_PASS" "$TEST_FAIL"
[[ $TEST_FAIL -eq 0 ]] || exit 1
exit 0
