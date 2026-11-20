#!/usr/bin/env bash
# test-336-cbmf-gamma0-fast-loader-static.sh
#
# Regression test: Gamma0 CBMF constructor must use stored Gamma0 data and
# stored transversals. It may compute Manin symbols, but it must not rebuild
# Gamma0 with the slow Gamma0_fp path.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PKG="$ROOT/magma/package-LMFDB.mag"

pass=0
fail=0
check_pass() { echo "  PASS: $1"; pass=$((pass + 1)); }
check_fail() { echo "  FAIL: $1${2:+ - $2}"; fail=$((fail + 1)); }

body="$(awk '
  /^intrinsic create_lmfdb_cbmf_gamma0_eigenform\(/ {in_body=1}
  in_body {print}
  in_body && /^end intrinsic;/ {exit}
' "$PKG")"

if printf '%s\n' "$body" | grep -q 'load_Gamma0_fp(SL2O, alpha_can)'; then
  check_pass "CBMF Gamma0 constructor loads stored Gamma0 by canonical alpha"
else
  check_fail "CBMF Gamma0 constructor loads stored Gamma0 by canonical alpha" \
             "expected load_Gamma0_fp(SL2O, alpha_can)"
fi

if printf '%s\n' "$body" | grep -q 'D ne alpha_can' \
   && printf '%s\n' "$body" | grep -q 'stored defining_element.*not canonical'; then
  check_pass "CBMF Gamma0 constructor asserts stored defining_element is canonical"
else
  check_fail "CBMF Gamma0 constructor asserts stored defining_element is canonical" \
             "expected D ne alpha_can guard"
fi

if printf '%s\n' "$body" | grep -q 'right_transversal := T_mat' \
   && printf '%s\n' "$body" | grep -q 'gamma0_defining_matrix := alpha_can' \
   && printf '%s\n' "$body" | grep -q 'homological_rank := hrank'; then
  check_pass "CBMF modular_symbols call receives fast-path rank arguments"
else
  check_fail "CBMF modular_symbols call receives fast-path rank arguments" \
             "missing gamma0_defining_matrix/right_transversal/homological_rank"
fi

if printf '%s\n' "$body" | grep -q 'Gamma0_fp(SL2O, D)'; then
  check_fail "CBMF Gamma0 constructor avoids slow Gamma0_fp(SL2O, D)"
else
  check_pass "CBMF Gamma0 constructor avoids slow Gamma0_fp(SL2O, D)"
fi

if printf '%s\n' "$body" | grep -q 'manin_rank_identity_violation' \
   && printf '%s\n' "$body" | grep -q 'expected_manin_rank := hrank + nc - 1'; then
  check_pass "CBMF constructor preserves inferred-vs-computed Manin-rank guard"
else
  check_fail "CBMF constructor preserves inferred-vs-computed Manin-rank guard" \
             "do not mask issue #334/#322 style rank-target failures"
fi

echo
echo "test-336-cbmf-gamma0-fast-loader-static.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
