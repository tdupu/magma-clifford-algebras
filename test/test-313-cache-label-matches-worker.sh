#!/usr/bin/env bash
# test-313-cache-label-matches-worker.sh
#
# Regression suite for #313: dispatch-enum.mag's emit_from_snfs_by_det now
# re-canonicalizes each D via smith_normal_form_canonical before computing
# the expected_label column. This matches what dispatch-gamma0.mag does to
# its input matrix at line 49 (`alpha, _, _ := smith_normal_form_canonical(alpha, O);`)
# before line 53's `g0_label := get_gamma0_label(SL2O, alpha);`.
#
# Without the matching re-canonicalization, the cache's expected_label can
# disagree with the worker's actual label when the cached snfs_by_det has
# stale (pre-#191) canonical representatives. The gamma0_comp_done check
# then misses already-done items, producing a 270 s SKIP=exists respawn loop
# (one per item per poll cycle).
#
# Structural tests only — does not invoke Magma.
# Run from magma/test/:  bash test-313-cache-label-matches-worker.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_ENUM="$SCRIPT_DIR/../make/dispatch/dispatch-enum.mag"
DISPATCH_GAMMA0="$SCRIPT_DIR/../make/dispatch/dispatch-gamma0.mag"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# ── T1: dispatch-enum.mag has the re-canonicalization line for D ──
if grep -q 'D_can, _, _ := smith_normal_form_canonical(D, O);' "$DISPATCH_ENUM"; then
    check_pass "T1: dispatch-enum.mag re-canonicalizes D before labeling"
else
    check_fail "T1: dispatch-enum.mag re-canonicalizes D before labeling" \
               "smith_normal_form_canonical(D, O) line not found"
fi

# ── T2: PP factor matrices in collision tuples are also re-canonicalized ──
if grep -q 'D_a_can, _, _ := smith_normal_form_canonical(tup\[1\], O);' "$DISPATCH_ENUM" \
   && grep -q 'D_b_can, _, _ := smith_normal_form_canonical(tup\[3\], O);' "$DISPATCH_ENUM"; then
    check_pass "T2: PP factor matrices (tup[1], tup[3]) re-canonicalized before labeling"
else
    check_fail "T2: PP factor matrices (tup[1], tup[3]) re-canonicalized before labeling" \
               "expected D_a_can / D_b_can re-canonicalization in collision branch"
fi

# ── T3: emit_from_snfs_by_det uses D_can (canonical) for item + label ──
emit_body=$(awk '/^procedure emit_from_snfs_by_det/,/^end procedure;/' "$DISPATCH_ENUM")
if echo "$emit_body" | grep -q 'mat_to_dispatch_item(D_can)' \
   && echo "$emit_body" | grep -q 'get_gamma0_label(SL2O, D_can)'; then
    check_pass "T3: emit body uses D_can (post-SMC) for item-string AND expected_label"
else
    check_fail "T3: emit body uses D_can (post-SMC) for item-string AND expected_label" \
               "expected mat_to_dispatch_item(D_can) and get_gamma0_label(SL2O, D_can)"
fi

# ── T4: collision lookup keeps the ORIGINAL D as cache key ──
# The collisions assoc-array is keyed by whatever D shape was stored; looking
# it up with D_can would miss the entry. The fix uses D (pre-SMC) for the
# lookup and only canonicalizes the resulting tuple matrices.
if echo "$emit_body" | grep -q 'IsDefined(O`snf_collisions, D)' \
   && echo "$emit_body" | grep -q 'O`snf_collisions\[D\]'; then
    check_pass "T4: collisions lookup uses ORIGINAL D as cache key (not D_can)"
else
    check_fail "T4: collisions lookup uses ORIGINAL D as cache key (not D_can)" \
               "expected IsDefined(O\`snf_collisions, D) and O\`snf_collisions[D]"
fi

# ── T5: de-dup against seen_canonical to handle stale-cache collapses ──
if echo "$emit_body" | grep -q 'seen_canonical' \
   && echo "$emit_body" | grep -q 'D_can in seen_canonical'; then
    check_pass "T5: de-duplicates D_can to handle stale cache collapses"
else
    check_fail "T5: de-duplicates D_can to handle stale cache collapses" \
               "expected seen_canonical set + membership check"
fi

# ── T6: dispatch-gamma0.mag still has the worker-side smith_normal_form_canonical ──
# (Sanity check that the worker behavior we're matching is still in place.)
if grep -q 'alpha, _, _ := smith_normal_form_canonical(alpha, O);' "$DISPATCH_GAMMA0"; then
    check_pass "T6: dispatch-gamma0.mag worker still re-canonicalizes input (mirrors enumerator)"
else
    check_fail "T6: dispatch-gamma0.mag worker still re-canonicalizes input (mirrors enumerator)" \
               "smith_normal_form_canonical(alpha, O) line not found in worker"
fi

echo ""
echo "test-313-cache-label-matches-worker.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
