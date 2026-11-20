#!/usr/bin/env bash
# test-318-subs-empty-sentinel.sh
#
# Tests for #318: dispatch-subs.mag writes a .empty sentinel when
# LowIndexSubgroups returns 0 subgroups at the requested index (nw=ns=0),
# and subs_index_done in dispatch.sh recognizes the sentinel as "done".
#
# Structural tests (grep dispatch-subs.mag body for required patterns).
# Behavioral test (subs_index_done returns true given a synthetic .empty file).
# No Magma invocation.
# Run from magma/test/:  bash test-318-subs-empty-sentinel.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"
DISPATCH_SUBS_MAG="$SCRIPT_DIR/../make/dispatch/dispatch-subs.mag"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# Syntax sanity
if ! bash -n "$DISPATCH_SH" 2>/dev/null; then
    echo "FAIL: dispatch.sh syntax error"; exit 1
fi

# ── Structural tests: dispatch-subs.mag ──────────────────────────────────────

subs_mag=$(cat "$DISPATCH_SUBS_MAG")

# T1 — elif ns gt 0 branch emits exists
if echo "$subs_mag" | grep -q 'elif ns gt 0 then'; then
    check_pass "T1: dispatch-subs.mag has elif ns gt 0 branch"
else
    check_fail "T1: dispatch-subs.mag has elif ns gt 0 branch"
fi

# T2 — else branch writes .empty sentinel
if echo "$subs_mag" | grep -q '\.empty'; then
    check_pass "T2: dispatch-subs.mag writes .empty sentinel"
else
    check_fail "T2: dispatch-subs.mag writes .empty sentinel"
fi

# T3 — else branch emits no_subgroups_at_index
if echo "$subs_mag" | grep -q 'no_subgroups_at_index'; then
    check_pass "T3: dispatch-subs.mag emits reason=no_subgroups_at_index"
else
    check_fail "T3: dispatch-subs.mag emits reason=no_subgroups_at_index"
fi

# T4 — sentinel uses get_lmfdb_psl2_grp_cliff_sub_dir (not hardcoded path)
if echo "$subs_mag" | grep -q 'get_lmfdb_psl2_grp_cliff_sub_dir'; then
    check_pass "T4: sentinel path via get_lmfdb_psl2_grp_cliff_sub_dir"
else
    check_fail "T4: sentinel path via get_lmfdb_psl2_grp_cliff_sub_dir"
fi

# T5 — mkdir -p guard before PrintFile
if echo "$subs_mag" | grep -q 'mkdir -p'; then
    check_pass "T5: mkdir -p guard before PrintFile"
else
    check_fail "T5: mkdir -p guard before PrintFile"
fi

# ── Structural tests: subs_index_done in dispatch.sh ─────────────────────────

done_fn=$(awk '/^subs_index_done\(\)/,/^}/' "$DISPATCH_SH")

# T6 — subs_index_done still matches subgroup label files
if echo "$done_fn" | grep -q '"${order}.${idx}.*"'; then
    check_pass "T6: subs_index_done still matches ${order}.${idx}.* (subgroup files)"
else
    check_fail "T6: subs_index_done still matches ${order}.${idx}.* (subgroup files)"
fi

# T7 — subs_index_done explicitly matches .empty sentinel
if echo "$done_fn" | grep -q '"${order}.${idx}.empty"'; then
    check_pass "T7: subs_index_done explicitly matches .empty sentinel"
else
    check_fail "T7: subs_index_done explicitly matches .empty sentinel"
fi

# ── Behavioral tests ─────────────────────────────────────────────────────────

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

order="3.1_1.m64.1.2.1.4.2.1.1"
idx="20"

# Source dispatch.sh first (it sets DATA_DIR to real path); then override.
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null
DATA_DIR="$tmpdir/DATA"

mkdir -p "$tmpdir/DATA/subgroups/$order"
mkdir -p "$tmpdir/DATA/subgroups/2.3.m3.12.6.1.3.3.1.1"

# T8 — subs_index_done returns true when a .empty sentinel exists for the index
touch "$tmpdir/DATA/subgroups/$order/${order}.${idx}.empty"

if subs_index_done "$order" "$idx"; then
    check_pass "T8 (behavioral): subs_index_done returns true when .empty sentinel present"
else
    check_fail "T8 (behavioral): subs_index_done returns true when .empty sentinel present"
fi

# T9 — subs_index_done returns false when NO sentinel or subgroup file present
if subs_index_done "2.3.m3.12.6.1.3.3.1.1" "11"; then
    check_fail "T9 (behavioral): subs_index_done returns false when no sentinel present"
else
    check_pass "T9 (behavioral): subs_index_done returns false when no sentinel present"
fi

# ── Summary ──────────────────────────────────────────────────────────────────
echo ""
echo "Results: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
