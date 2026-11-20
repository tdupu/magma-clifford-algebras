#!/usr/bin/env bash
# test-309-cbmf-sub-hecke-noncommutative.sh
#
# Regression suite for #309: make_cbmf_sub_eigenforms_single no longer
# silently returns 0 when hecke_commutative is false; instead it falls through
# to create_lmfdb_cbmf_sub_eigenform which emits a DISPATCH: ERROR
# reason=hecke_noncommutative sentinel before erroring.
#
# Why this matters: the silent return 0 caused dispatch.sh to emit
# DISPATCH: SKIP reason=no_eigenforms, leave no eigenform file on disk, and
# re-queue the same item on the next poll → infinite loop with no progress.
# With the sentinel, the #285 retry-guard counts the named failure and shelves
# the item after MAX_RETRIES.
#
# Structural tests only — does not invoke Magma.
# Run from magma/test/:  bash test-309-cbmf-sub-hecke-noncommutative.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_MAKE="$SCRIPT_DIR/../package-make.mag"
PACKAGE_LMFDB="$SCRIPT_DIR/../package-LMFDB.mag"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# ── T1: make_cbmf_sub_eigenforms_single body does not call hecke_commutative ──
# The silent return 0 guard was removed from the wrapper; other intrinsics in
# package-make.mag may still use hecke_commutative legitimately.
wrapper_body=$(awk '/^intrinsic make_cbmf_sub_eigenforms_single\(/,/^end intrinsic;/' "$PACKAGE_MAKE")
if ! echo "$wrapper_body" | grep -q "hecke_commutative"; then
    check_pass "T1: make_cbmf_sub_eigenforms_single body does not call hecke_commutative"
else
    check_fail "T1: make_cbmf_sub_eigenforms_single body does not call hecke_commutative" \
        "hecke_commutative still present in wrapper body"
fi

# ── T2: create_lmfdb_cbmf_sub_eigenform has the sentinel printf ───────────────
if grep -q 'DISPATCH: ERROR reason=hecke_noncommutative' "$PACKAGE_LMFDB"; then
    check_pass "T2: create_lmfdb_cbmf_sub_eigenform has DISPATCH: ERROR reason=hecke_noncommutative sentinel"
else
    check_fail "T2: create_lmfdb_cbmf_sub_eigenform has DISPATCH: ERROR reason=hecke_noncommutative sentinel" \
        "string not found in package-LMFDB.mag"
fi

# ── T3: sentinel appears exactly once (sub-only; gamma0 parallel in #308) ─────
count=$(grep -c 'DISPATCH: ERROR reason=hecke_noncommutative' "$PACKAGE_LMFDB" || true)
if [[ "$count" -eq 1 ]]; then
    check_pass "T3: hecke_noncommutative sentinel appears exactly once (sub only, not gamma0)"
else
    check_fail "T3: hecke_noncommutative sentinel appears exactly once" "found $count occurrences"
fi

# ── T4: sentinel appears BEFORE the error line in the sub intrinsic body ──────
# Extract the create_lmfdb_cbmf_sub_eigenform body and confirm printf precedes error.
sub_body=$(awk '/^intrinsic create_lmfdb_cbmf_sub_eigenform\(/,/^end intrinsic;/' "$PACKAGE_LMFDB")
printf_line=$(echo "$sub_body" | grep -n 'DISPATCH: ERROR reason=hecke_noncommutative' | head -1 | cut -d: -f1)
error_line=$(echo "$sub_body" | grep -n 'non-commutative Hecke algebra' | head -1 | cut -d: -f1)
if [[ -n "$printf_line" && -n "$error_line" && "$printf_line" -lt "$error_line" ]]; then
    check_pass "T4: sentinel printf appears before the Magma error in sub intrinsic"
else
    check_fail "T4: sentinel printf appears before the Magma error in sub intrinsic" \
        "printf at line $printf_line, error at line $error_line in body"
fi

# ── T5: require was replaced with if/then (require doesn't allow printf first) ─
# The old `require hecke_commutative(...)` cannot have a printf before it;
# it was replaced with an explicit if/then/error block.
if echo "$sub_body" | grep -q 'require hecke_commutative'; then
    check_fail "T5: require hecke_commutative removed from sub intrinsic (replaced with if/error)" \
        "require still present"
else
    check_pass "T5: require hecke_commutative replaced with if/then/error block in sub intrinsic"
fi

# ── Summary ───────────────────────────────────────────────────────────────────
echo ""
echo "test-309-cbmf-sub-hecke-noncommutative.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
