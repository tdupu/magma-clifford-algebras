#!/usr/bin/env bash
# test-319-cbmf-ranks-gate.sh — regression for he-pcz7.1 (#319 dispatcher-policy)
#
# TIMING:     <5s (pure bash; no Magma invocation)
# AUTHOR:     he-pcz7.1 (implementation-worker)
# LAST RUN:   2026-07-12 on local (macOS)
# STATUS:     REGRESSION TEST — must remain PASS
#
# Verifies the cbmf-sub and cbmf-gamma0 gating predicates in drain_priority_queue:
#
#   - cbmf-sub items WITHOUT ranks (sub_has_ranks=false) are DROPPED from the
#     priority queue (not spawned, not kept for retry). This closes the
#     infinite-WAIT loop: without this gate, a do_over=true cbmf-sub with no
#     ranks would emit DISPATCH:WAIT each cycle until MAX_ITEM_ERRORS shitlisted it.
#
#   - cbmf-sub items WITH ranks (sub_has_ranks=true) are passed to spawn_worker.
#
#   - cbmf-gamma0 items WITHOUT ranks (gamma0_has_ranks=false) are likewise DROPPED.
#
#   - cbmf-gamma0 items WITH ranks (gamma0_has_ranks=true) are passed to spawn_worker.
#
# Termination guarantee (he-pcz7.1 audit):
#   Tier-9 enumerators (enum_pending_cbmf_gamma0 / enum_pending_cbmf_sub) already
#   gate on *_has_ranks; drain_priority_queue (tier 0) now applies the same predicates.
#   Ranks transition from '\N' to a value exactly once and never regress, so the
#   gate is convergent: items re-injected after ranks land dispatch exactly once.
#
# Exit 0 on pass, 1 on any failure.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

[[ -f "$DISPATCH_SH" ]] || { echo "SKIP: dispatch.sh not found at $DISPATCH_SH" >&2; exit 0; }

root="$(mktemp -d -t test-319-cbmf-gate-XXXXXX)"
cleanup() { rm -rf "$root"; }
trap cleanup EXIT

mock_data="$root/mock-data"
order="2.1.m4.1.2.1.1.2.1.1"
mkdir -p "$mock_data/subgroups/$order" "$mock_data/gamma0/$order"
mkdir -p "$root/dispatch/logs" "$root/dispatch/locks" "$root/dispatch/error-counts"
touch "$root/dispatch/history.log" "$root/dispatch/inflight.txt"

SPAWN_LOG="$root/spawn.log"

# ── sub data: with and without ranks (24-field schema, hrank col 6, manin col 14) ──
# with_ranks: both hrank=2 and manin_rank=5
sub_with='2|[]|[]|[]|[]|2|12|[]|\N|\N|\N|sub-with|1|5|[]|0|'"$order"'|w|[a]|[]|[]|[]|0.0|[]'
# no_ranks: both hrank=\N and manin_rank=\N
sub_none='2|[]|[]|[]|[]|\N|12|[]|\N|\N|\N|sub-none|1|\N|[]|0|'"$order"'|n|[a]|[]|[]|[]|0.0|[]'

printf '%s\n' "$sub_with" > "$mock_data/subgroups/$order/sub-with"
printf '%s\n' "$sub_none" > "$mock_data/subgroups/$order/sub-none"

# ── gamma0 data: with and without ranks (17-field schema, hrank col 6, manin col 10) ──
# with_ranks: hrank=2 (gamma0_has_ranks only checks hrank per he-5v8b)
g0_with='[]|[]|g0w|[]|[]|2|12|g0-with|99|5|[]|[]|0|'"$order"'|0|[]|0.0'
# no_ranks: hrank=\N
g0_none='[]|[]|g0n|[]|[]|\N|12|g0-none|99|\N|[]|[]|0|'"$order"'|0|[]|0.0'

printf '%s\n' "$g0_with" > "$mock_data/gamma0/$order/g0-with"
printf '%s\n' "$g0_none" > "$mock_data/gamma0/$order/g0-none"

# ── source dispatch.sh ──────────────────────────────────────────────────────────
export DISPATCH_DIR="$root/dispatch"
export INFLIGHT="$root/dispatch/inflight.txt"
export HISTORY="$root/dispatch/history.log"
export LOCKS_DIR="$root/dispatch/locks"
export DATA_DIR="$mock_data"
export PRIORITY="$root/dispatch/priority.conf"

# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

DISPATCH_DIR="$root/dispatch"
INFLIGHT="$root/dispatch/inflight.txt"
HISTORY="$root/dispatch/history.log"
LOCKS_DIR="$root/dispatch/locks"
DATA_DIR="$mock_data"
PRIORITY="$root/dispatch/priority.conf"
MAX_ITEM_ERRORS=3
DISPATCH_EXCLUDE_ORDERS=""

# Override spawn_worker: record attempted spawns, return success.
spawn_worker() {
    local _tier="$1" _step="$2" _order="$3" _item="$4"
    printf '%s/%s/%s\n' "$_step" "$_order" "$_item" >> "$SPAWN_LOG"
    return 0
}

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# ── T1: cbmf-sub without ranks → DROPPED (not spawned) ────────────────────────
printf 'step=cbmf-sub order=%s item=sub-none\n' "$order" > "$PRIORITY"
: > "$SPAWN_LOG"

drain_priority_queue 10 >/dev/null 2>/dev/null

if grep -q "cbmf-sub/$order/sub-none" "$SPAWN_LOG" 2>/dev/null; then
    check_fail "T1: cbmf-sub without ranks NOT spawned" "sub-none was passed to spawn_worker"
else
    check_pass "T1: cbmf-sub without ranks correctly DROPPED (no spawn)"
fi

# ── T2: cbmf-sub without ranks → NOT kept in priority.conf ────────────────────
if [[ -s "$PRIORITY" ]] && grep -q "sub-none" "$PRIORITY" 2>/dev/null; then
    check_fail "T2: cbmf-sub without ranks not kept in priority.conf" \
               "sub-none still in priority.conf after drain"
else
    check_pass "T2: cbmf-sub without ranks removed from priority.conf"
fi

# ── T3: cbmf-sub WITH ranks → attempted spawn ─────────────────────────────────
printf 'step=cbmf-sub order=%s item=sub-with\n' "$order" > "$PRIORITY"
: > "$SPAWN_LOG"

drain_priority_queue 10 >/dev/null 2>/dev/null

if grep -q "cbmf-sub/$order/sub-with" "$SPAWN_LOG" 2>/dev/null; then
    check_pass "T3: cbmf-sub with ranks passed to spawn_worker"
else
    check_fail "T3: cbmf-sub with ranks passed to spawn_worker" \
               "sub-with not found in spawn log — gate incorrectly dropped it"
fi

# ── T4: cbmf-gamma0 without ranks → DROPPED ───────────────────────────────────
printf 'step=cbmf-gamma0 order=%s item=g0-none\n' "$order" > "$PRIORITY"
: > "$SPAWN_LOG"

drain_priority_queue 10 >/dev/null 2>/dev/null

if grep -q "cbmf-gamma0/$order/g0-none" "$SPAWN_LOG" 2>/dev/null; then
    check_fail "T4: cbmf-gamma0 without ranks NOT spawned" "g0-none was passed to spawn_worker"
else
    check_pass "T4: cbmf-gamma0 without ranks correctly DROPPED (no spawn)"
fi

# ── T5: cbmf-gamma0 WITH ranks → attempted spawn ──────────────────────────────
printf 'step=cbmf-gamma0 order=%s item=g0-with\n' "$order" > "$PRIORITY"
: > "$SPAWN_LOG"

drain_priority_queue 10 >/dev/null 2>/dev/null

if grep -q "cbmf-gamma0/$order/g0-with" "$SPAWN_LOG" 2>/dev/null; then
    check_pass "T5: cbmf-gamma0 with ranks passed to spawn_worker"
else
    check_fail "T5: cbmf-gamma0 with ranks passed to spawn_worker" \
               "g0-with not found in spawn log — gate incorrectly dropped it"
fi

# ── T6: do_over=true cbmf-sub without ranks → still DROPPED ──────────────────
# Confirms the gate fires even when the done-predicate skip is bypassed.
printf 'step=cbmf-sub order=%s item=sub-none do_over=true\n' "$order" > "$PRIORITY"
: > "$SPAWN_LOG"

drain_priority_queue 10 >/dev/null 2>/dev/null

if grep -q "cbmf-sub/$order/sub-none" "$SPAWN_LOG" 2>/dev/null; then
    check_fail "T6: do_over=true cbmf-sub without ranks DROPPED" \
               "sub-none with do_over=true bypassed the gate and reached spawn_worker"
else
    check_pass "T6: do_over=true cbmf-sub without ranks correctly DROPPED"
fi

# ── T7: structural check — dispatch.sh contains the gate for cbmf-sub ─────────
pq_body=$(awk '/^drain_priority_queue\(\)/,/^}/' "$DISPATCH_SH")
if echo "$pq_body" | grep -q 'sub_has_ranks'; then
    check_pass "T7: drain_priority_queue references sub_has_ranks"
else
    check_fail "T7: drain_priority_queue references sub_has_ranks" \
               "sub_has_ranks not found in drain_priority_queue body"
fi

# ── T8: structural check — dispatch.sh contains the gate for cbmf-gamma0 ──────
if echo "$pq_body" | grep -q 'gamma0_has_ranks'; then
    check_pass "T8: drain_priority_queue references gamma0_has_ranks"
else
    check_fail "T8: drain_priority_queue references gamma0_has_ranks" \
               "gamma0_has_ranks not found in drain_priority_queue body"
fi

echo ""
echo "test-319-cbmf-ranks-gate.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
