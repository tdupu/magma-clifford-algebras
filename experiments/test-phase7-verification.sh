#!/usr/bin/env bash
# test-phase7-verification.sh
#
# Assert that the 4 target Q(√5) eigenform items have written eigenform files
# after the full cbmf pipeline has run (Phase 7 of the post-cbmf-cluster plan).
#
# Target items:
#   Γ₀(23).1, Γ₀(31).1, Γ₀(14).1 — gamma0 subgroups (cbmf_gamma0_eigenforms)
#   .12.2e6e4-1-2e6.h               — non-congruence sub (cbmf_sub_eigenforms)
#
# Usage (run from anywhere):
#   bash experiments/test-phase7-verification.sh
#   DATA_ROOT=/path/to/magma bash experiments/test-phase7-verification.sh
#
# Expected to FAIL until Phase 3 cbmf re-enable + Phase 7 verification runs.
# Expected to PASS once all 4 items have eigenforms.

DATA_ROOT="${DATA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
GAMMA0_DIR="$DATA_ROOT/DATA/cbmf_gamma0_eigenforms"
SUB_DIR="$DATA_ROOT/DATA/cbmf_sub_eigenforms"

PASS=0; FAIL=0

check_eigenforms() {
    local dir="$1"
    local item="$2"
    # Order label = first 10 dot-separated components
    local order
    order=$(echo "$item" | cut -d. -f1-10)
    local count
    count=$(ls "$dir/$order/${item}-"* 2>/dev/null | wc -l)
    count=$(( count + 0 ))
    if [[ $count -gt 0 ]]; then
        echo "PASS: $item ($count eigenform(s))"
        (( PASS++ ))
    else
        echo "FAIL: $item (no eigenforms in $dir/$order/)"
        (( FAIL++ ))
    fi
}

# Gamma0 targets — Q(√5) Hecke fields appear at levels 23 and 31
check_eigenforms "$GAMMA0_DIR" "2.1.m4.1.2.1.1.2.1.1.23.1"
check_eigenforms "$GAMMA0_DIR" "2.1.m4.1.2.1.1.2.1.1.31.1"
check_eigenforms "$GAMMA0_DIR" "2.1.m4.1.2.1.1.2.1.1.14.1"

# Sub target — non-congruence subgroup with known cbmf eigenforms
check_eigenforms "$SUB_DIR" "2.1.m4.1.2.1.1.2.1.1.12.2e6e4-1-2e6.h"

echo
echo "Phase 7 verification: $PASS passed / $FAIL failed"
[[ $FAIL -eq 0 ]]
