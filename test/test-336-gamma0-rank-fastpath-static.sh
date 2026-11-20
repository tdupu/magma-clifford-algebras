#!/usr/bin/env bash
# test-336-gamma0-rank-fastpath-static.sh
#
# Regression test for the July 2026 Gamma0 rank-discovery campaign.
# The dispatch-facing single-item rank path must compute homological_rank
# directly on the stored-transversal fast path and must not build Manin
# symbols or run CBMF inline.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PKG="$ROOT/magma/package-make.mag"
RANKS="$ROOT/magma/make/dispatch/dispatch-ranks.mag"
DISPATCH="$ROOT/magma/scripts/dispatch.sh"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; pass=$((pass + 1)); }
check_fail() { echo "  FAIL: $1${2:+ - $2}"; fail=$((fail + 1)); }

body="$(awk '
  /^intrinsic make_gamma0_ranks_single\(/ {in_body=1}
  in_body {print}
  in_body && /^end intrinsic;/ {exit}
' "$PKG")"

if printf '%s\n' "$body" | grep -q 'load_Gamma0_fp(SL2O, alpha_can)'; then
  check_pass "make_gamma0_ranks_single loads Gamma0 by canonical alpha"
else
  check_fail "make_gamma0_ranks_single loads Gamma0 by canonical alpha" \
             "expected load_Gamma0_fp(SL2O, alpha_can)"
fi

if printf '%s\n' "$body" | grep -q 'D ne alpha_can' \
   && printf '%s\n' "$body" | grep -q 'stored_defining_element_not_canonical'; then
  check_pass "make_gamma0_ranks_single asserts stored defining_element is canonical"
else
  check_fail "make_gamma0_ranks_single asserts stored defining_element is canonical" \
             "expected D ne alpha_can guard with stored_defining_element_not_canonical"
fi

if printf '%s\n' "$body" | grep -q 'relative_h1(SL2O, PSigma'; then
  check_pass "make_gamma0_ranks_single computes relative_h1"
else
  check_fail "make_gamma0_ranks_single computes relative_h1" \
             "relative_h1 call missing"
fi

if printf '%s\n' "$body" | grep -q 'gamma0_defining_matrix := alpha_can' \
   && printf '%s\n' "$body" | grep -q 'right_transversal := T_mat'; then
  check_pass "rank path passes canonical matrix and stored transversal"
else
  check_fail "rank path passes canonical matrix and stored transversal" \
             "missing gamma0_defining_matrix/right_transversal arguments"
fi

if printf '%s\n' "$body" | grep -q 'X`manin_rank[[:space:]]*:= None()'; then
  check_pass "rank path clears stale manin_rank instead of storing inferred value"
else
  check_fail "rank path clears stale manin_rank instead of storing inferred value" \
             "expected X\`manin_rank := None()"
fi

for forbidden in 'modular_symbols(' 'manin_symbols_tf' 'create_lmfdb_cbmf_gamma0_eigenform' 'Gamma0_fp(SL2O, D)' 'X`manin_rank[[:space:]]*:= X`homological_rank' 'X`manin_rank[[:space:]]*:= X`num_cusps'; do
  if printf '%s\n' "$body" | grep -q "$forbidden"; then
    check_fail "rank path excludes $forbidden"
  else
    check_pass "rank path excludes $forbidden"
  fi
done

if grep -q 'g0`homological_rank cmpeq None()' "$RANKS"; then
  check_pass "dispatch-ranks skip check keys on homological_rank"
else
  check_fail "dispatch-ranks skip check keys on homological_rank" \
             "expected g0\`homological_rank cmpeq None()"
fi

if grep -q 'Check if a gamma0 label has homological_rank computed' "$DISPATCH"; then
  check_pass "dispatch gamma0_has_ranks comment matches homological_rank semantics"
else
  check_fail "dispatch gamma0_has_ranks comment matches homological_rank semantics" \
             "stale both-ranks comment remains"
fi

echo
echo "test-336-gamma0-rank-fastpath-static.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
