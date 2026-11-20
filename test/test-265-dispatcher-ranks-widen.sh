#!/usr/bin/env bash
# test-265-dispatcher-ranks-widen.sh — regression for issue #265 reopen.
#
# The dispatcher's gamma0_has_ranks and sub_has_ranks predicates previously
# only checked manin_rank (col 10 / col 14). Items with manin_rank populated
# but homological_rank = '\N' still passed through to cbmf-* and crashed
# downstream with (eval):1: == not found in hecke_matrix_tf. The fix widens
# both predicates to ALSO require col 6 (homological_rank) is populated.
#
# Six core cases × 2 schemas:
#   (a) both ranks populated       → has_ranks = true   (pending cbmf work)
#   (b) manin_rank populated, hrank='\N' → has_ranks = false  (NEW — was true)
#   (c) manin_rank='\N', hrank='\N'      → has_ranks = false  (unchanged)
#   (d) missing file               → has_ranks = false  (unchanged)
#   (e) hrank populated, manin_rank='\N' → has_ranks = false  (rare; pre-write order)
#   (f) both populated but hrank='0' → has_ranks = true   (hrank=0 is a valid value)
#
# Exit 0 on pass, 1 on any failure.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$REPO_ROOT/magma/scripts/dispatch.sh"

[[ -f "$DISPATCH_SH" ]] || { echo "SKIP: dispatch.sh not found at $DISPATCH_SH" >&2; exit 0; }

root="$(mktemp -d -t test-265-disp-XXXXXX)"
cleanup() { rm -rf "$root"; }
trap cleanup EXIT

mock_data="$root/mock-data"
order="2.1.m4.1.2.1.1.2.1.1"
mkdir -p "$mock_data/subgroups/$order" "$mock_data/gamma0/$order"
mkdir -p "$root/dispatch/logs" "$root/dispatch/locks"
touch "$root/dispatch/history.log"

# ── sub schema (24 fields, hrank col 6, manin_rank col 14) ───────────────────
# Field-positions: 1 abelian_rank, ..., 6 homological_rank, ..., 14 manin_rank
sub_both='2|[]|[]|[]|[]|2|12|[]|\N|\N|\N|sub-both|1|5|[]|0|'"$order"'|both|[a]|[]|[]|[]|0.0|[]'
sub_manin_only='2|[]|[]|[]|[]|\N|12|[]|\N|\N|\N|sub-manin-only|1|5|[]|0|'"$order"'|monly|[a]|[]|[]|[]|0.0|[]'
sub_hrank_only='2|[]|[]|[]|[]|2|12|[]|\N|\N|\N|sub-hrank-only|1|\N|[]|0|'"$order"'|honly|[a]|[]|[]|[]|0.0|[]'
sub_neither='\N|[]|[]|[]|[]|\N|12|[]|\N|\N|\N|sub-neither|1|\N|[]|0|'"$order"'|neither|[a]|[]|[]|[]|0.0|[]'
sub_hrank0_both='0|[]|[]|[]|[]|0|12|[]|\N|\N|\N|sub-hrank0|1|0|[]|0|'"$order"'|h0|[a]|[]|[]|[]|0.0|[]'

printf '%s\n' "$sub_both"        > "$mock_data/subgroups/$order/sub-both"
printf '%s\n' "$sub_manin_only"  > "$mock_data/subgroups/$order/sub-manin-only"
printf '%s\n' "$sub_hrank_only"  > "$mock_data/subgroups/$order/sub-hrank-only"
printf '%s\n' "$sub_neither"     > "$mock_data/subgroups/$order/sub-neither"
printf '%s\n' "$sub_hrank0_both" > "$mock_data/subgroups/$order/sub-hrank0"

# ── gamma0 schema (17 fields, hrank col 6, manin_rank col 10) ────────────────
g0_both='[]|[]|both_def|[]|[]|2|12|g0-both|99|5|[]|[]|0|'"$order"'|0|[]|0.0'
g0_manin_only='[]|[]|monly_def|[]|[]|\N|12|g0-manin-only|99|5|[]|[]|0|'"$order"'|0|[]|0.0'
g0_hrank_only='[]|[]|honly_def|[]|[]|2|12|g0-hrank-only|99|\N|[]|[]|0|'"$order"'|0|[]|0.0'
g0_neither='[]|[]|neither_def|[]|[]|\N|12|g0-neither|99|\N|[]|[]|0|'"$order"'|0|[]|0.0'
g0_hrank0_both='[]|[]|h0_def|[]|[]|0|12|g0-hrank0|99|0|[]|[]|0|'"$order"'|0|[]|0.0'

printf '%s\n' "$g0_both"        > "$mock_data/gamma0/$order/g0-both"
printf '%s\n' "$g0_manin_only"  > "$mock_data/gamma0/$order/g0-manin-only"
printf '%s\n' "$g0_hrank_only"  > "$mock_data/gamma0/$order/g0-hrank-only"
printf '%s\n' "$g0_neither"     > "$mock_data/gamma0/$order/g0-neither"
printf '%s\n' "$g0_hrank0_both" > "$mock_data/gamma0/$order/g0-hrank0"

# ── source dispatch.sh ───────────────────────────────────────────────────────
export DISPATCH_DIR="$root/dispatch"
export INFLIGHT="$root/dispatch/inflight.txt"
export HISTORY="$root/dispatch/history.log"
export LOCKS_DIR="$root/dispatch/locks"
export DATA_DIR="$mock_data"

# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

DISPATCH_DIR="$root/dispatch"
INFLIGHT="$root/dispatch/inflight.txt"
HISTORY="$root/dispatch/history.log"
LOCKS_DIR="$root/dispatch/locks"
DATA_DIR="$mock_data"

pass=0
fail=0

assert_true() {
    local desc="$1"; shift
    if "$@"; then echo "  PASS: $desc"; pass=$((pass+1))
    else          echo "  FAIL: $desc (expected true)"; fail=$((fail+1)); fi
}
assert_false() {
    local desc="$1"; shift
    if "$@"; then echo "  FAIL: $desc (expected false)"; fail=$((fail+1))
    else          echo "  PASS: $desc"; pass=$((pass+1)); fi
}

echo "test-265-dispatcher-ranks-widen (sub_has_ranks):"
assert_true  "(a) both ranks populated → true"             sub_has_ranks "$order" "sub-both"
assert_false "(b) manin populated, hrank=\\N → false (NEW)" sub_has_ranks "$order" "sub-manin-only"
assert_false "(c) hrank populated, manin=\\N → false"       sub_has_ranks "$order" "sub-hrank-only"
assert_false "(d) both \\N → false"                         sub_has_ranks "$order" "sub-neither"
assert_false "(e) missing file → false"                    sub_has_ranks "$order" "no-such-sub"
assert_true  "(f) both populated, hrank=0 → true"          sub_has_ranks "$order" "sub-hrank0"

echo
echo "test-265-dispatcher-ranks-widen (gamma0_has_ranks):"
assert_true  "(a) both ranks populated → true"              gamma0_has_ranks "$order" "g0-both"
assert_false "(b) manin populated, hrank=\\N → false"        gamma0_has_ranks "$order" "g0-manin-only"
# (c) hrank populated, manin=\N → TRUE (he-5v8b semantics change: gamma0_has_ranks
# now only checks hrank; manin_rank is derivable and may lag the fast-path writes).
assert_true  "(c) hrank populated, manin=\\N → true (fast-path)" gamma0_has_ranks "$order" "g0-hrank-only"
assert_false "(d) both \\N → false"                          gamma0_has_ranks "$order" "g0-neither"
assert_false "(e) missing file → false"                     gamma0_has_ranks "$order" "no-such-gamma0"
assert_true  "(f) both populated, hrank=0 → true"           gamma0_has_ranks "$order" "g0-hrank0"

echo
echo "test-265-dispatcher-ranks-widen: $pass passed, $fail failed"

[[ $fail -eq 0 ]] || exit 1
exit 0
