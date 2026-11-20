#!/usr/bin/env bash
# test-321-mre-dispatch-exclude-orders.sh
#
# TIMING:     <5s (pure bash; no Magma invocation)
# AUTHOR:     4a4bebcd (trans)
# LAST RUN:   2026-06-15 on local (macOS, Apple M-series)
# STATUS:     REGRESSION TEST — must remain PASS
#
# AFFECTED ITEMS (all 18 orders currently excluded via DISPATCH_EXCLUDE_ORDERS):
#
#   Dim-2 imaginary quadratic — paused this week:
#   - 2.1.m4.1.2.1.1.2.1.1          [Gaussian, m4]
#   - 2.2.m8.2.4.1.2.4.1.1          [Q(√-2), m8]
#   - 2.3.m3.12.6.1.3.3.1.1         [Q(√-3), m3]
#   - 2.7.m7.28.14.1.7.7.1.1        [Q(√-7), m7]
#   - 2.b.m11.44.22.1.11.11.1.1     [Q(√-11), m11]
#
#   Dim-3 .2-ordinal — isomorphic copies of .1 maximal orders:
#   - 3.1_3.m144.48.24.1.9.3.1.2
#   - 3.1_6.m144.96.48.1.9.3.1.2
#   - 3.1_7.m784.112.56.1.49.7.1.2
#   - 3.1_a.m64.160.80.1.4.2.1.2
#   - 3.2_3.m64.96.48.1.4.2.1.2
#   - 3.2_5.m400.160.80.1.25.5.1.2
#   - 3.2_6.m64.192.24.1.4.2.1.2
#   - 3.2_a.m400.5120.160.1.25.5.1.2
#   - 3.2_e.m784.7168.224.1.49.7.1.2
#   - 3.2_q.m2704.13312.416.1.169.13.1.2
#
#   Non-maximal sub-orders:
#   - 3.1_a.m1600.160.80.1.100.10.1.1  [index-5 sub-order, lower priority]
#   - 3.2_3.m576.96.48.1.36.6.1.1
#   - 3.2_6.m576.192.24.1.36.6.1.1
#
# The bug this prevents: enum_orders_for_dim emits excluded orders into
# every tier's pending queue, causing spurious cbmf/ranks/subs spawns
# that either WAIT-loop (#320) or burn compute on deprioritized orders.
#
# Run from magma/test/:  bash test-321-mre-dispatch-exclude-orders.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

pass=0
fail=0
check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# T1: syntax check
if bash -n "$DISPATCH_SH" 2>/dev/null; then
    check_pass "T1: dispatch.sh parses cleanly"
else
    echo "FAIL: dispatch.sh syntax error"; exit 1
fi

# T2: enum_orders_for_dim has the exclusion check
body=$(awk '/^enum_orders_for_dim\(\)/,/^}/' "$DISPATCH_SH")
if echo "$body" | grep -q 'DISPATCH_EXCLUDE_ORDERS'; then
    check_pass "T2: enum_orders_for_dim references DISPATCH_EXCLUDE_ORDERS"
else
    check_fail "T2: enum_orders_for_dim references DISPATCH_EXCLUDE_ORDERS" \
               "DISPATCH_EXCLUDE_ORDERS not found in function body"
fi

# T3: exclusion check uses exact-match (not glob expansion)
if echo "$body" | grep -q '"$label" == "$_excl"'; then
    check_pass "T3: exclusion uses exact string match (\$label == \$_excl)"
else
    check_fail "T3: exclusion uses exact string match" \
               "expected: [[ \"\$label\" == \"\$_excl\" ]]"
fi

# T4: write_default_conf includes DISPATCH_EXCLUDE_ORDERS (any value)
conf_body=$(awk '/^write_default_conf\(\)/,/^}/' "$DISPATCH_SH")
if echo "$conf_body" | grep -q 'DISPATCH_EXCLUDE_ORDERS='; then
    check_pass "T4: write_default_conf includes DISPATCH_EXCLUDE_ORDERS"
else
    check_fail "T4: write_default_conf includes DISPATCH_EXCLUDE_ORDERS" \
               "DISPATCH_EXCLUDE_ORDERS= not found in write_default_conf"
fi

# T5: behavioral — excluded order does NOT appear in enum_orders_for_dim output
ROOT="$(mktemp -d)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

mkdir -p "$ROOT/DATA/sl2"

# Synthetic sl2 file: two orders, dim 2, pipe-delimited.
# Format: read -r _ _ _ _ _ _ label _ → label is the 7th field (6 pipes before it).
SL2_FILE="$ROOT/DATA/sl2/2.1"
printf '||||||2.1.m4.1.2.1.1.2.1.1|extra\n' >> "$SL2_FILE"  # excluded
printf '||||||2.1.m9.3.2.1.1.2.1.1|extra\n' >> "$SL2_FILE"  # NOT excluded

# Source dispatch.sh function defs
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

DATA_DIR="$ROOT/DATA"
DISPATCH_EXCLUDE_ORDERS="2.1.m4.1.2.1.1.2.1.1"

output="$(enum_orders_for_dim 2)"

if echo "$output" | grep -q "2.1.m4.1.2.1.1.2.1.1"; then
    check_fail "T5: excluded order (m4) does NOT appear in enum_orders_for_dim output" \
               "m4 was emitted despite being in DISPATCH_EXCLUDE_ORDERS"
else
    check_pass "T5: excluded order (m4) correctly suppressed by DISPATCH_EXCLUDE_ORDERS"
fi

if echo "$output" | grep -q "2.1.m9.3.2.1.1.2.1.1"; then
    check_pass "T6: non-excluded order (m9) still emitted by enum_orders_for_dim"
else
    check_fail "T6: non-excluded order (m9) still emitted" \
               "m9 was incorrectly suppressed"
fi

# T7: empty DISPATCH_EXCLUDE_ORDERS lets all orders through
DISPATCH_EXCLUDE_ORDERS=""
output2="$(enum_orders_for_dim 2)"
if echo "$output2" | grep -q "2.1.m4.1.2.1.1.2.1.1"; then
    check_pass "T7: empty DISPATCH_EXCLUDE_ORDERS lets excluded order through"
else
    check_fail "T7: empty DISPATCH_EXCLUDE_ORDERS lets excluded order through" \
               "m4 was suppressed despite empty exclusion list"
fi

# T8: multiple excluded orders — confirm both suppressed
DISPATCH_EXCLUDE_ORDERS="2.1.m4.1.2.1.1.2.1.1 2.1.m9.3.2.1.1.2.1.1"
output3="$(enum_orders_for_dim 2)"
if [[ -z "$output3" ]]; then
    check_pass "T8: both orders excluded → empty output from enum_orders_for_dim"
else
    check_fail "T8: both orders excluded → empty output" \
               "got: $output3"
fi

echo ""
echo "test-321-mre-dispatch-exclude-orders.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
