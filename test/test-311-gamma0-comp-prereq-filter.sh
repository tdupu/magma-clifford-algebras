#!/usr/bin/env bash
# test-311-gamma0-comp-prereq-filter.sh
#
# Regression suite for #311: enum_pending_gamma0_comp pre-filters composite
# items on PP prereq existence (gamma0_pp_done) using two new tab-separated
# columns added to the candidate cache rows.
#
# Why this matters: pre-#311, composite items were emitted regardless of PP
# prereq state. The worker would spin up Magma (~270 s), discover the prereq
# was missing, emit `DISPATCH: WAIT reason=prime_power_not_found`, and die.
# Next poll cycle the same item was re-enumerated and respawned — burning a
# tier-6 slot per poll per item with no forward progress. With pre-filter
# the daemon never spawns the doomed worker.
#
# Test structure (does not invoke Magma):
#   T1: composite with NO prereq columns (legacy 2-col row) → EMITTED (fallthrough)
#   T2: composite with both prereqs on disk → EMITTED
#   T3: composite with prereq_a missing → SKIPPED
#   T4: composite with prereq_b missing → SKIPPED
#   T5: composite with both prereqs missing → SKIPPED
#   T6: composite already inflight → SKIPPED (regardless of prereq state)
#   T7: composite already done → SKIPPED (regardless of prereq state)
#   T8: cache-row schema check — refresh_gamma0_comp_candidates target is a
#       4-column tab-separated row when emitted by dispatch-enum.mag (structural)
#
# Run from magma/test/:  bash test-311-gamma0-comp-prereq-filter.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"
DISPATCH_ENUM="$SCRIPT_DIR/../make/dispatch/dispatch-enum.mag"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# Bash syntax sanity
if ! bash -n "$DISPATCH_SH" 2>/dev/null; then
    echo "FAIL: dispatch.sh syntax error"
    bash -n "$DISPATCH_SH" 2>&1 | sed 's/^/  /'
    exit 1
fi

# ── Setup ────────────────────────────────────────────────────────────────────
ROOT="$(mktemp -d)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

mkdir -p "$ROOT/DATA/sl2" "$ROOT/DATA/gamma0" "$ROOT/dispatch/enum-cache/gamma0-comp"
touch "$ROOT/dispatch/inflight.txt"

ORDER="2.1.testord.1.2.1.1.2.1.1"
ORD_PP_A="${ORDER}.2.1"        # prereq label for one PP factor
ORD_PP_B="${ORDER}.3.1"        # prereq label for the other PP factor
ORD_COMP="${ORDER}.6.1"        # composite label (pdet=6 = 2·3)

# SL2 synthetic entry so enum_orders_for_dim sees this order
printf '0|0|0|0|0|t|%s|0\n' "$ORDER" > "$ROOT/DATA/sl2/synthetic.txt"

# Seed the gamma0 dir for the order
mkdir -p "$ROOT/DATA/gamma0/$ORDER"

# Source dispatch.sh function definitions (BASH_SOURCE guard prevents main loop)
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

# Override env to point at the synthetic root
DATA_DIR="$ROOT/DATA"
DISPATCH_DIR="$ROOT/dispatch"
INFLIGHT="$ROOT/dispatch/inflight.txt"
HISTORY="$ROOT/dispatch/history.log"
COMP_PDET_MAX_D2=20

# Bypass refresh_gamma0_comp_candidates (it would invoke Magma); seed directly.
refresh_gamma0_comp_candidates() { :; }

CACHE="$ROOT/dispatch/enum-cache/gamma0-comp/$ORDER.candidates"
mkdir -p "$(dirname "$CACHE")"

reseed_cache() {
    {
        # 1: legacy 2-col row (T1)
        printf 'matrix=[[6,0],[0,1]]\t%s\n' "${ORDER}.6.legacy"
        # 2: both prereqs present on disk (T2)
        printf 'matrix=[[6,0],[0,1]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.both" "$ORD_PP_A" "$ORD_PP_B"
        # 3: prereq_a missing (T3)
        printf 'matrix=[[6,0],[0,1]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.aMissing" "${ORDER}.2.NOSUCH" "$ORD_PP_B"
        # 4: prereq_b missing (T4)
        printf 'matrix=[[6,0],[0,1]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.bMissing" "$ORD_PP_A" "${ORDER}.3.NOSUCH"
        # 5: both prereqs missing (T5)
        printf 'matrix=[[6,0],[0,1]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.allMissing" "${ORDER}.2.NO" "${ORDER}.3.NO"
        # 6: composite inflight (T6) — prereqs both present, but item is inflight
        printf 'matrix=[[6,0],[0,1]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.inflightTest" "$ORD_PP_A" "$ORD_PP_B"
        # 7: composite done (T7) — prereqs both present, but the composite
        # file already exists
        printf 'matrix=[[6,0],[0,1]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.doneTest" "$ORD_PP_A" "$ORD_PP_B"
        # PROGRESS noise line (should be skipped per #291)
        printf '# PROGRESS done: emitted 7 items\n'
    } > "$CACHE"
}

# Seed prereq files on disk
touch "$ROOT/DATA/gamma0/$ORDER/$ORD_PP_A"
touch "$ROOT/DATA/gamma0/$ORDER/$ORD_PP_B"

# Seed composite-done file for T7
touch "$ROOT/DATA/gamma0/$ORDER/${ORDER}.6.doneTest"

# Seed inflight for T6
inflight_add "99999" "6" "gamma0-comp" "$ORDER" "matrix=[[6,0],[0,1]]"
# NOTE: item_inflight in dispatch.sh matches on (step, order, item) so multiple
# different expected_labels with the same item-string all collapse. To keep T2,
# T3, T4, T5, T7 distinct from T6 we need different item-strings — so vary the
# item column per row in the cache. Re-seed with unique item strings:

reseed_cache_unique() {
    {
        printf 'matrix=[[6,0],[0,1]]\t%s\n' "${ORDER}.6.legacy"
        printf 'matrix=[[6,0],[0,2]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.both"       "$ORD_PP_A" "$ORD_PP_B"
        printf 'matrix=[[6,0],[0,3]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.aMissing"   "${ORDER}.2.NOSUCH" "$ORD_PP_B"
        printf 'matrix=[[6,0],[0,4]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.bMissing"   "$ORD_PP_A" "${ORDER}.3.NOSUCH"
        printf 'matrix=[[6,0],[0,5]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.allMissing" "${ORDER}.2.NO" "${ORDER}.3.NO"
        printf 'matrix=[[6,0],[0,6]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.inflightTest" "$ORD_PP_A" "$ORD_PP_B"
        printf 'matrix=[[6,0],[0,7]]\t%s\t%s\t%s\n' \
               "${ORDER}.6.doneTest" "$ORD_PP_A" "$ORD_PP_B"
        printf '# PROGRESS done: emitted 7 items\n'
    } > "$CACHE"
}

reseed_cache_unique

# Re-seed inflight to match the T6-specific item-string
: > "$INFLIGHT"
inflight_add "99999" "6" "gamma0-comp" "$ORDER" "matrix=[[6,0],[0,6]]"

# Re-seed done file to match T7's expected_label
rm -f "$ROOT/DATA/gamma0/$ORDER/${ORDER}.6.doneTest"
touch "$ROOT/DATA/gamma0/$ORDER/${ORDER}.6.doneTest"

# ── Run the enumerator ───────────────────────────────────────────────────────
output=$(enum_pending_gamma0_comp 2)

# Map each test expectation to its item-string
T1_ITEM='matrix=[[6,0],[0,1]]'
T2_ITEM='matrix=[[6,0],[0,2]]'
T3_ITEM='matrix=[[6,0],[0,3]]'
T4_ITEM='matrix=[[6,0],[0,4]]'
T5_ITEM='matrix=[[6,0],[0,5]]'
T6_ITEM='matrix=[[6,0],[0,6]]'
T7_ITEM='matrix=[[6,0],[0,7]]'

emitted() { grep -qF "$1" <<<"$output"; }

# ── T1: legacy 2-col row → EMITTED
if emitted "$T1_ITEM"; then check_pass "T1: legacy 2-col row emitted (fallthrough)"
else check_fail "T1: legacy 2-col row emitted (fallthrough)"; fi

# ── T2: both prereqs on disk → EMITTED
if emitted "$T2_ITEM"; then check_pass "T2: both PP prereqs on disk → emitted"
else check_fail "T2: both PP prereqs on disk → emitted"; fi

# ── T3: prereq_a missing → SKIPPED
if ! emitted "$T3_ITEM"; then check_pass "T3: prereq_a missing → skipped"
else check_fail "T3: prereq_a missing → skipped"; fi

# ── T4: prereq_b missing → SKIPPED
if ! emitted "$T4_ITEM"; then check_pass "T4: prereq_b missing → skipped"
else check_fail "T4: prereq_b missing → skipped"; fi

# ── T5: both missing → SKIPPED
if ! emitted "$T5_ITEM"; then check_pass "T5: both prereqs missing → skipped"
else check_fail "T5: both prereqs missing → skipped"; fi

# ── T6: inflight composite → SKIPPED
if ! emitted "$T6_ITEM"; then check_pass "T6: composite already inflight → skipped"
else check_fail "T6: composite already inflight → skipped"; fi

# ── T7: composite done → SKIPPED
if ! emitted "$T7_ITEM"; then check_pass "T7: composite file on disk → skipped"
else check_fail "T7: composite file on disk → skipped"; fi

# ── T8: dispatch-enum.mag emits 4-column composite rows
if grep -qE 'printf "%o\\t%o\\t%o\\t%o\\n", item_s, lbl, pp_a, pp_b' "$DISPATCH_ENUM"; then
    check_pass "T8: dispatch-enum.mag emits 4-column composite rows (item, label, pp_a, pp_b)"
else
    check_fail "T8: dispatch-enum.mag emits 4-column composite rows (item, label, pp_a, pp_b)" \
        "printf statement not found"
fi

echo ""
echo "test-311-gamma0-comp-prereq-filter.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
