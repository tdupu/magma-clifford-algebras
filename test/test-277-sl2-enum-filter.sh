#!/usr/bin/env bash
# test-277-sl2-enum-filter.sh
#
# Verifies `enum_pending_sl2` (magma/scripts/dispatch.sh) skips orders that
# the sl2 intrinsic cannot compute — i.e. orders that are NOT norm-Euclidean
# OR NOT *-invariant.
#
# Pre-#277: enum_pending_sl2 emitted ALL orders for the requested dim,
# regardless of math-eligibility. Reproducers `3.1_6.m144...` and
# `3.2_5.m400...` errored every 5-min dispatch cycle with
# "Not implemented for orders which are not norm-euclidean and invariant
# under the star involution".
#
# Post-#277: enum_pending_sl2 inspects cols 6 (is_norm_euclidean) and 7
# (is_star_invariant) of each order file and skips orders failing either.
#
# This test builds a fixture DATA/orders/ with three synthetic entries
# (Gaussian-like good, 3.1_6-like bad on is_star_invariant, hypothetical bad
# on is_norm_euclidean), runs enum_pending_sl2 against it, and asserts only
# the good order is emitted.
#
# Run from magma/test/:  bash test-277-sl2-enum-filter.sh

set -uo pipefail

WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$WORKTREE_ROOT/magma/scripts/dispatch.sh"
TMP=$(mktemp -d -t sl2-enum-filter-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

# Fixture DATA/ layout
mkdir -p "$TMP/DATA/orders"
mkdir -p "$TMP/DATA/sl2"

# Mock orders. Column layout (alphabetical attrs):
#   1 basis | 2 clifford_algebra | 3 dimension | 4 discriminant
#   5 is_maximal | 6 is_norm_euclidean | 7 is_star_invariant
#   8 label | 9 label_old | 10 timing
# Use minimal placeholders for the JSON-like cols; only cols 6+7 are inspected.

# Good: dim-3 (label prefix "3.0_x"; uses an algebra slot that has no sl2 file)
echo '[[]]|[[1]]|4|-9|t|t|t|3.0_test.m9.x.x.x.x.x.x.x.x|\N|0.01' \
  > "$TMP/DATA/orders/3.0_test.m9.x.x.x.x.x.x.x.x"

# Bad on is_star_invariant (3.1_6.m144-like reproducer)
echo '[[]]|[[1,0],[6]]|4|-144|t|t|f|3.1_test.m144.x.x.x.x.x.x.x.x|\N|0.01' \
  > "$TMP/DATA/orders/3.1_test.m144.x.x.x.x.x.x.x.x"

# Bad on is_norm_euclidean (hypothetical reproducer)
echo '[[]]|[[1]]|4|-100|t|f|t|3.2_test.m100.x.x.x.x.x.x.x.x|\N|0.01' \
  > "$TMP/DATA/orders/3.2_test.m100.x.x.x.x.x.x.x.x"

# Bad on BOTH
echo '[[]]|[[1]]|4|-200|t|f|f|3.3_test.m200.x.x.x.x.x.x.x.x|\N|0.01' \
  > "$TMP/DATA/orders/3.3_test.m200.x.x.x.x.x.x.x.x"

# Source dispatch.sh's enum_pending_sl2 in a subshell with our fixture DATA_DIR
output="$(
    DATA_DIR="$TMP/DATA"
    # Source just the function; dispatch.sh's other globals don't bind without
    # a proper config. We extract the function body via a fenced exec.
    awk '/^enum_pending_sl2\(\) \{$/,/^\}$/' "$DISPATCH_SH" > "$TMP/fn.sh"
    source "$TMP/fn.sh"
    enum_pending_sl2 3
)"

# Expected: only the good algebra (3.0_test.m9...) emitted; the three bad
# algebras filtered out.
pass=0
fail=0

if echo "$output" | grep -q "^3.0_test.m9"; then
    echo "Case 1 OK: good order (is_ne=t, is_si=t) emitted"
    (( pass++ ))
else
    echo "Case 1 FAIL: good order NOT emitted; output was:"
    echo "$output" | sed 's/^/    /'
    (( fail++ ))
fi

if ! echo "$output" | grep -q "3.1_test.m144"; then
    echo "Case 2 OK: bad order (is_si=f) filtered out"
    (( pass++ ))
else
    echo "Case 2 FAIL: bad order (is_si=f) was emitted but should have been filtered"
    (( fail++ ))
fi

if ! echo "$output" | grep -q "3.2_test.m100"; then
    echo "Case 3 OK: bad order (is_ne=f) filtered out"
    (( pass++ ))
else
    echo "Case 3 FAIL: bad order (is_ne=f) was emitted but should have been filtered"
    (( fail++ ))
fi

if ! echo "$output" | grep -q "3.3_test.m200"; then
    echo "Case 4 OK: bad order (is_ne=f, is_si=f) filtered out"
    (( pass++ ))
else
    echo "Case 4 FAIL: bad order (is_ne=f, is_si=f) was emitted but should have been filtered"
    (( fail++ ))
fi

# Case 5: pre-existing sl2 file for the algebra → skip even if order is good
touch "$TMP/DATA/sl2/3.0_test"
output2="$(
    DATA_DIR="$TMP/DATA"
    awk '/^enum_pending_sl2\(\) \{$/,/^\}$/' "$DISPATCH_SH" > "$TMP/fn.sh"
    source "$TMP/fn.sh"
    enum_pending_sl2 3
)"

if ! echo "$output2" | grep -q "^3.0_test.m9"; then
    echo "Case 5 OK: pre-existing sl2/3.0_test → good order also skipped"
    (( pass++ ))
else
    echo "Case 5 FAIL: pre-existing sl2/3.0_test should have caused skip but order was emitted"
    (( fail++ ))
fi

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
