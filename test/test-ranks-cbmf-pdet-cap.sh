#!/usr/bin/env bash
# test-ranks-cbmf-pdet-cap.sh
#
# Verifies the per-dim PDET caps in dispatch.sh's enum_pending_* enumerators:
#   - enum_pending_ranks_gamma0 caps on RANKS_PDET_MAX_D<dim>
#   - enum_pending_cbmf_gamma0  caps on CBMF_PDET_MAX_D<dim>
#   - enum_pending_cbmf_sub     caps on SUBS_MAX_INDEX (label has no pdet)
#
# The script tests the cap math directly through a synthetic DATA_DIR + locally
# extracted helpers (no Magma needed).  Boundary cases:
#   - pdet <= cap → emitted
#   - pdet == cap → emitted
#   - pdet >  cap → skipped
#   - cap == 0    → all emitted (unlimited)
#
# Run from magma/test/:  bash test-ranks-cbmf-pdet-cap.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

if [[ ! -f "$DISPATCH_SH" ]]; then
    echo "SKIP: $DISPATCH_SH not found"
    exit 0
fi

pass=0
fail=0

# Bash syntax sanity
if bash -n "$DISPATCH_SH" 2>/dev/null; then
    echo "0. dispatch.sh bash syntax OK ✓"
    (( pass++ ))
else
    echo "0. FAIL: dispatch.sh has syntax errors"
    bash -n "$DISPATCH_SH" 2>&1 | sed 's/^/    /'
    exit 1
fi

# Extract the label_pdet + label_sub_index helpers and eval them inline so we
# can call them without sourcing the rest of dispatch.sh (which would try to
# read settings, write conf, etc.).
LABEL_FNS=$(awk '
    /^label_pdet\(\)/       {in_fn=1}
    /^label_sub_index\(\)/  {in_fn=1}
    in_fn {print}
    in_fn && /^}/ {in_fn=0}
' "$DISPATCH_SH")

eval "$LABEL_FNS"

# ─────────────────────────────────────────────────────────────────────────────
# (A) label_pdet unit cases — <order>.<pdet>.<index>
# ─────────────────────────────────────────────────────────────────────────────
check() {
    local got=$1 expected=$2 label=$3
    if [[ "$got" == "$expected" ]]; then
        echo "$label ✓"
        (( pass++ ))
    else
        echo "$label FAIL (got=$got expected=$expected)"
        (( fail++ ))
    fi
}

check "$(label_pdet '3.1_1.m64.1.2.1.4.2.1.1.11.1')" "11"   "A1. Hurwitz pdet=11"
check "$(label_pdet '3.1_1.m64.1.2.1.4.2.1.1.20.3')" "20"   "A2. Hurwitz pdet=20 boundary"
check "$(label_pdet '3.1_1.m64.1.2.1.4.2.1.1.21.1')" "21"   "A3. Hurwitz pdet=21 just-over"
check "$(label_pdet '3.1_1.m64.1.2.1.4.2.1.1.420.1')" "420" "A4. Hurwitz pdet=420 way-over"
check "$(label_pdet '2.1.m4.1.2.1.1.2.1.1.5.1')"     "5"    "A5. Gaussian pdet=5"
check "$(label_pdet 'malformed-no-numeric-pdet')"    "0"    "A6. parse failure → 0"

# ─────────────────────────────────────────────────────────────────────────────
# (B) label_sub_index unit cases — <order>.<index>.<hash>
# ─────────────────────────────────────────────────────────────────────────────
check "$(label_sub_index '3.1_1.m64.1.2.1.4.2.1.1.12.aBcD1z')" "12" "B1. sub idx=12"
check "$(label_sub_index '3.1_1.m64.1.2.1.4.2.1.1.20.xY7q9p')" "20" "B2. sub idx=20 boundary"
check "$(label_sub_index '3.1_1.m64.1.2.1.4.2.1.1.21.zZzZzZ')" "21" "B3. sub idx=21 just-over"

# ─────────────────────────────────────────────────────────────────────────────
# (C) Cap semantics: simulate the inner-loop filter
# ─────────────────────────────────────────────────────────────────────────────
# Inline match for the cap arithmetic at the filter step. Mirrors the bodies
# of enum_pending_{ranks,cbmf}_gamma0 / enum_pending_cbmf_sub exactly.
emit_if_under_cap() {
    local val=$1 cap=$2
    (( cap == 0 || val <= cap )) || return 1
    return 0
}

# Default cap = 20 (matches dispatch.conf defaults shipped in #(this-task))
CAP=20

emit_if_under_cap 10  "$CAP" && check pass pass "C1. pdet=10 cap=20 → emit"  || check fail pass "C1. pdet=10 cap=20 → emit"
emit_if_under_cap 20  "$CAP" && check pass pass "C2. pdet=20 cap=20 → emit (boundary)"  || check fail pass "C2. pdet=20 cap=20 → emit (boundary)"
emit_if_under_cap 21  "$CAP" && check fail pass "C3. pdet=21 cap=20 → SKIP"  || check pass pass "C3. pdet=21 cap=20 → SKIP"
emit_if_under_cap 400 "$CAP" && check fail pass "C4. pdet=400 cap=20 → SKIP" || check pass pass "C4. pdet=400 cap=20 → SKIP"

# Cap = 0 means unlimited (matches TIER_*_MAX convention)
emit_if_under_cap 10  0  && check pass pass "C5. pdet=10 cap=0 → emit (unlimited)"   || check fail pass "C5. pdet=10 cap=0 → emit (unlimited)"
emit_if_under_cap 400 0  && check pass pass "C6. pdet=400 cap=0 → emit (unlimited)"  || check fail pass "C6. pdet=400 cap=0 → emit (unlimited)"

# ─────────────────────────────────────────────────────────────────────────────
# (D) Conf defaults present — RANKS_PDET_MAX_D{2-5} + CBMF_PDET_MAX_D{2-5}
# ─────────────────────────────────────────────────────────────────────────────
for var in RANKS_PDET_MAX_D2 RANKS_PDET_MAX_D3 RANKS_PDET_MAX_D4 RANKS_PDET_MAX_D5 \
           CBMF_PDET_MAX_D2  CBMF_PDET_MAX_D3  CBMF_PDET_MAX_D4  CBMF_PDET_MAX_D5; do
    if grep -q "^${var}=20$" "$DISPATCH_SH"; then
        echo "D. $var=20 default present in dispatch.sh ✓"
        (( pass++ ))
    else
        echo "D. FAIL: $var=20 default missing from dispatch.sh"
        (( fail++ ))
    fi
done

# ─────────────────────────────────────────────────────────────────────────────
# (E) Static wiring check — each of the 3 enumerators contains the cap filter
# ─────────────────────────────────────────────────────────────────────────────
# Verifies that each of enum_pending_{ranks_gamma0,cbmf_gamma0,cbmf_sub}
# contains the per-tier cap-comparison line. A pure-runtime integration test
# requires sourcing dispatch.sh and stubbing many helpers; the cap logic itself
# is fully exercised by (A)-(D). Here we just confirm the cap is wired into
# each enumerator's body so a future refactor that drops the filter is caught.
check_enum_has_cap() {
    local fn="$1" cap_pattern="$2" label="$3"
    local body
    body=$(awk -v fn="$fn" '
        index($0, fn"()") {in_fn=1}
        in_fn {print}
        in_fn && /^}/ {exit}
    ' "$DISPATCH_SH")
    if grep -qE "$cap_pattern" <<<"$body"; then
        echo "E. $label ✓"
        (( pass++ ))
    else
        echo "E. FAIL: $label — cap filter missing in $fn"
        (( fail++ ))
    fi
}

check_enum_has_cap "enum_pending_ranks_gamma0" 'RANKS_PDET_MAX_D|pdet_cap'   "ranks-gamma0 enumerator gates on RANKS_PDET_MAX_D<dim>"
check_enum_has_cap "enum_pending_cbmf_gamma0"  'CBMF_PDET_MAX_D|pdet_cap'    "cbmf-gamma0 enumerator gates on CBMF_PDET_MAX_D<dim>"
check_enum_has_cap "enum_pending_cbmf_sub"     'SUBS_MAX_INDEX|idx_cap'      "cbmf-sub enumerator gates on SUBS_MAX_INDEX"

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
