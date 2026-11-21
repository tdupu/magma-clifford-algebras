#!/usr/bin/env bash
# test-313-cache-label-matches-worker.sh
#
# Regression suite for #313 and its successor contract (hecke 2cbcfd1d,
# "Require cached SNF labels for Gamma0 dispatch").
#
# #313 originally made dispatch-enum.mag re-canonicalize every cached D before
# labeling, so that the enumerator's expected_label matched the worker's label.
# 2cbcfd1d replaced that: DATA/order_snfs is now the authoritative SNF label
# universe. The enumerator emits the cached representatives as stored, and
# stale rows are found by the cache checker/repair workflow instead of being
# silently moved to sibling labels during enumeration. Duplicate cached rows
# are a loud error. The worker (dispatch-gamma0.mag) still canonicalizes its
# input and then requires the order_snfs cache to cover it.
#
# Structural tests only — does not invoke Magma.
# Run from test/:  bash test-313-cache-label-matches-worker.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_ENUM="$SCRIPT_DIR/../make/dispatch/dispatch-enum.mag"
DISPATCH_GAMMA0="$SCRIPT_DIR/../make/dispatch/dispatch-gamma0.mag"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

emit_body=$(awk '/^procedure emit_from_snfs_by_det/,/^end procedure;/' "$DISPATCH_ENUM")

# ── T0: the emit procedure exists ──
if [[ -n "$emit_body" ]]; then
    check_pass "T0: emit_from_snfs_by_det located in dispatch-enum.mag"
else
    check_fail "T0: emit_from_snfs_by_det located in dispatch-enum.mag" \
               "awk extraction returned nothing"
fi

# ── T1: the enumerator does NOT re-canonicalize cached rows ──
if [[ -n "$emit_body" ]] && ! echo "$emit_body" | grep -q 'SmithNormalFormCanonical('; then
    check_pass "T1: emit body emits cached SNF rows without re-canonicalizing"
else
    check_fail "T1: emit body emits cached SNF rows without re-canonicalizing" \
               "SmithNormalFormCanonical call found (cache is authoritative since 2cbcfd1d)"
fi

# ── T2: PP factor labels come from the cached collision tuple ──
if echo "$emit_body" | grep -q 'pp_a := GetGamma0Label(SL2O, tup\[1\]);' \
   && echo "$emit_body" | grep -q 'pp_b := GetGamma0Label(SL2O, tup\[3\]);'; then
    check_pass "T2: PP factor labels use the cached tup[1], tup[3]"
else
    check_fail "T2: PP factor labels use the cached tup[1], tup[3]" \
               "expected GetGamma0Label(SL2O, tup[1]) and GetGamma0Label(SL2O, tup[3])"
fi

# ── T3: item string and expected_label both come from the cached D ──
if echo "$emit_body" | grep -q 'mat_to_dispatch_item(D)' \
   && echo "$emit_body" | grep -q 'GetGamma0Label(SL2O, D)'; then
    check_pass "T3: emit body uses the cached D for item-string AND expected_label"
else
    check_fail "T3: emit body uses the cached D for item-string AND expected_label" \
               "expected mat_to_dispatch_item(D) and GetGamma0Label(SL2O, D)"
fi

# ── T4: collisions lookup uses the cached D as key ──
if echo "$emit_body" | grep -q 'IsDefined(O`snf_collisions, D)' \
   && echo "$emit_body" | grep -q 'O`snf_collisions\[D\]'; then
    check_pass "T4: collisions lookup uses ORIGINAL D as cache key (not D_can)"
else
    check_fail "T4: collisions lookup uses ORIGINAL D as cache key (not D_can)" \
               "expected IsDefined(O\`snf_collisions, D) and O\`snf_collisions[D]"
fi

# ── T5: duplicate cached rows are a loud error, not silently skipped ──
if echo "$emit_body" | grep -q 'error if D in seen_cached' \
   && echo "$emit_body" | grep -q 'Include(~seen_cached, D);'; then
    check_pass "T5: duplicate cached SNF representatives raise an error"
else
    check_fail "T5: duplicate cached SNF representatives raise an error" \
               "expected 'error if D in seen_cached' + Include(~seen_cached, D)"
fi

# ── T6: the worker still canonicalizes its input ──
if grep -q 'alpha, _, _ := SmithNormalFormCanonical(alpha, O);' "$DISPATCH_GAMMA0"; then
    check_pass "T6: dispatch-gamma0.mag worker still re-canonicalizes input (mirrors enumerator)"
else
    check_fail "T6: dispatch-gamma0.mag worker still re-canonicalizes input (mirrors enumerator)" \
               "SmithNormalFormCanonical(alpha, O) line not found in worker"
fi

echo ""
echo "test-313-cache-label-matches-worker.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
