#!/usr/bin/env bash
# test-307-subs-enum-max-only.sh
#
# Regression suite for #307: enum_pending_subs now emits exactly one item per
# order — "index=SUBS_MAX_INDEX" — instead of one per intermediate index.
#
# Why: LowIndexSubgroups(G, N) computes all indices 1..N in one pass.
# Dispatching index=2, index=3, ..., index=N separately repeated the full
# computation for each lower index. With this fix a single dispatch at the cap
# triggers the complete computation; do_over:=false in dispatch-subs.mag skips
# already-written subgroups so partially-done orders are handled correctly.
#
# Run from magma/test/:  bash test-307-subs-enum-max-only.sh
# Requirements:          bash 3.2+; does NOT invoke Magma.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

pass=0
fail=0

check_pass() {
    local label="$1"
    echo "  PASS: $label"
    (( pass++ )) || true
}

check_fail() {
    local label="$1" detail="${2:-}"
    echo "  FAIL: $label${detail:+ — $detail}"
    (( fail++ )) || true
}

# ── Setup ────────────────────────────────────────────────────────────────────

ROOT="$(mktemp -d)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

mkdir -p "$ROOT/DATA/subgroups" "$ROOT/DATA/sl2"
mkdir -p "$ROOT/dispatch"
touch "$ROOT/dispatch/inflight.txt"

MAX=4
DONE_ORD="2.1.test.done"
PENDING_ORD="2.1.test.pending"
PARTIAL_ORD="2.1.test.partial"

# SL2 synthetic file (field 7 = order label; enum_orders_for_dim uses this)
for o in "$DONE_ORD" "$PENDING_ORD" "$PARTIAL_ORD"; do
    printf '0|0|0|0|0|0|%s|0\n' "$o" >> "$ROOT/DATA/sl2/synthetic.txt"
done

# done_ord: has a file at max index — subs_index_done returns true
mkdir -p "$ROOT/DATA/subgroups/$DONE_ORD"
touch "$ROOT/DATA/subgroups/$DONE_ORD/${DONE_ORD}.${MAX}.json"

# partial_ord: has files at indices 2..MAX-1 but NOT at max
mkdir -p "$ROOT/DATA/subgroups/$PARTIAL_ORD"
for idx in $(seq 2 $(( MAX - 1 ))); do
    touch "$ROOT/DATA/subgroups/$PARTIAL_ORD/${PARTIAL_ORD}.${idx}.json"
done

# pending_ord: no subgroups dir at all

# ── Source dispatch.sh and override path variables ────────────────────────────
# BASH_SOURCE guard on dispatch.sh's last line prevents poll loop from running.
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

DATA_DIR="$ROOT/DATA"
DISPATCH_DIR="$ROOT/dispatch"
INFLIGHT="$ROOT/dispatch/inflight.txt"
HISTORY="$ROOT/dispatch/history.log"
SUBS_MAX_INDEX="$MAX"
> "$INFLIGHT"

# ── T1: at-cap order is skipped ──────────────────────────────────────────────
count_done=$(enum_pending_subs 2 | grep -cF "$DONE_ORD" || true)
if [[ "$count_done" -eq 0 ]]; then
    check_pass "T1: at-cap order (has max-index file) not emitted"
else
    check_fail "T1: at-cap order (has max-index file) not emitted" "got $count_done lines"
fi

# ── T2: pending order (no files) emits exactly index=MAX ─────────────────────
pending_line=$(enum_pending_subs 2 | grep -F "$PENDING_ORD" || true)
if [[ -n "$pending_line" ]] && echo "$pending_line" | grep -qF "index=$MAX"; then
    check_pass "T2: pending order emits index=$MAX"
else
    check_fail "T2: pending order emits index=$MAX" "got: '$pending_line'"
fi

# ── T3: partial order (missing only max) emits index=MAX ─────────────────────
partial_line=$(enum_pending_subs 2 | grep -F "$PARTIAL_ORD" || true)
if [[ -n "$partial_line" ]] && echo "$partial_line" | grep -qF "index=$MAX"; then
    check_pass "T3: partial order (lower-index files but no max) emits index=$MAX"
else
    check_fail "T3: partial order (lower-index files but no max) emits index=$MAX" "got: '$partial_line'"
fi

# ── T4: max-index inflight suppresses the order ──────────────────────────────
inflight_add "22222" "5" "subs" "$PENDING_ORD" "index=$MAX"
count_after_max=$(enum_pending_subs 2 | grep -cF "$PENDING_ORD" || true)
if [[ "$count_after_max" -eq 0 ]]; then
    check_pass "T4: max-index inflight suppresses order"
else
    check_fail "T4: max-index inflight suppresses order" "still saw $count_after_max lines"
fi
> "$INFLIGHT"

# ── T5: non-max inflight does NOT suppress the max-index emit ────────────────
# Old behavior: index=2 inflight suppressed the index=2 emit.
# New behavior: we only emit index=MAX, so index=2 inflight is irrelevant.
inflight_add "33333" "5" "subs" "$PENDING_ORD" "index=2"
count_after_lower=$(enum_pending_subs 2 | grep -cF "$PENDING_ORD" || true)
if [[ "$count_after_lower" -eq 1 ]]; then
    check_pass "T5: non-max inflight does not suppress max-index emit"
else
    check_fail "T5: non-max inflight does not suppress max-index emit" "got $count_after_lower lines"
fi
> "$INFLIGHT"

# ── T6: total output count ────────────────────────────────────────────────────
# 2 orders pending (pending_ord + partial_ord); done_ord skipped.
total=$(enum_pending_subs 2 | wc -l | tr -d ' ')
if [[ "$total" -eq 2 ]]; then
    check_pass "T6: total pending count is 2 (pending_ord + partial_ord)"
else
    check_fail "T6: total pending count is 2 (pending_ord + partial_ord)" "got $total"
fi

# ── T7: dispatch-add priority queue is orthogonal ────────────────────────────
# enum_pending_subs feeds tier-5 fill_slots only.
# drain_priority_queue (tier-0) reads priority.conf directly and never calls
# enum_pending_subs, so manual dispatch-add overrides at any index are unaffected.
# Structural check: drain_priority_queue body does not reference enum_pending_subs.
if ! awk '/^drain_priority_queue\(\)/,/^\}/' "$DISPATCH_SH" | grep -q "enum_pending_subs"; then
    check_pass "T7: drain_priority_queue does not call enum_pending_subs"
else
    check_fail "T7: drain_priority_queue does not call enum_pending_subs"
fi

# ── Summary ──────────────────────────────────────────────────────────────────
echo ""
echo "test-307-subs-enum-max-only.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
