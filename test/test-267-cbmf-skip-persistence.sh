#!/usr/bin/env bash
# test-267-cbmf-skip-persistence.sh — regression for issue #267
#
# dispatch.sh was re-queueing cbmf-sub / cbmf-gamma0 items whose underlying
# sub/gamma0 had homological_rank = 0. Workers correctly SKIP'd on hrank=0,
# but the dispatcher kept re-spawning them every loop iteration.
#
# The first fix (commit 0e02846) added pre-filter helpers
# sub_has_positive_hrank / gamma0_has_positive_hrank. Per maintainer feedback
# that was structurally wrong — hrank=0 items are not "pending but filtered",
# they are TERMINALLY DONE (no cuspforms can ever exist). The new fix folds
# that recognition directly into cbmf_*_done:
#
#   cbmf_*_done is true iff EITHER
#     (a) an eigenform file exists, OR
#     (b) the source data file exists AND col 6 (homological_rank) == '0'.
#
#   Crucially the hrank=0 branch does NOT fire when:
#     - the source file is missing (item not enumerated yet)
#     - col 6 is '\N'                (rank not yet computed)
#     - col 6 is ''                  (data file malformed)
#
# This test:
#   1. Builds a mock DATA/ tree with hrank=0 and hrank=2 sub and gamma0 files.
#      (Templates copied from real magma/DATA/ rows so field-counts and
#      pipe-delimited structure match production schemas.)
#   2. Sources dispatch.sh (BASH_SOURCE guard prevents main() from running).
#   3. Asserts the new cbmf_sub_done and cbmf_gamma0_done semantics across
#      the three core cases (hrank=0, hrank>0 no eigenform, hrank>0 with
#      eigenform) plus the missing-file and \N edge cases.
#
# Exit 0 on pass, 1 on any assertion failure.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$REPO_ROOT/magma/scripts/dispatch.sh"

[[ -f "$DISPATCH_SH" ]] || { echo "SKIP: dispatch.sh not found at $DISPATCH_SH" >&2; exit 0; }

# ── isolated sandbox ──────────────────────────────────────────────────────────

root="$(mktemp -d -t test-267-cbmf-XXXXXX)"
cleanup() { rm -rf "$root"; }
trap cleanup EXIT

mock_data="$root/mock-data"
sub_order="2.1.m4.1.2.1.1.2.1.1"
g0_order="$sub_order"
mkdir -p "$mock_data/subgroups/$sub_order" "$mock_data/gamma0/$g0_order"
mkdir -p "$mock_data/cbmf_sub_eigenforms/$sub_order"
mkdir -p "$mock_data/cbmf_gamma0_eigenforms/$g0_order"
mkdir -p "$root/dispatch/logs" "$root/dispatch/locks"
touch "$root/dispatch/history.log"

# ── seed mock sub files ───────────────────────────────────────────────────────
# Sub schema (LMFDBPSL2GrpCliffSub_ATTRS, 24 fields, alphabetical):
#   1:abelian_rank  2:coset_table  3:cusp_representatives  4:generators_fp
#   5:generators_matrix  6:homological_rank  7:index  8:involutions
#   9:known_conjugate_intersection  10:known_gamma0_level  11:known_level_pdet
#   12:label  13:low_index_number  14:manin_rank  15:modular_symbols_labels
#   16:num_cusps  17:order  18:prelabel  19:provisional_ordinals  20:relations
#   21:right_transversal_fp  22:right_transversal_matrix  23:timing  24:torsion
#
# Three rows: hrank=0, hrank=2, hrank=\N (ranks not yet computed).
# Helper opaque-payload fields are stubbed with [] / \N so the row stays
# well-formed without depending on full real content.

sub_hrank0_label="$sub_order.12.hrank0.a"
sub_hrank2_label="$sub_order.12.hrank2.a"
sub_hrankN_label="$sub_order.12.hrankN.a"

# fields 1..24, hrank=0 (col 6), manin_rank=0 (col 14)
sub_hrank0_row='0|[]|[]|[]|[]|0|12|[]|\N|\N|\N|'"$sub_hrank0_label"'|1|0|[]|0|'"$sub_order"'|hrank0|[a]|[]|[]|[]|0.0|[]'
# fields 1..24, hrank=2 (col 6), manin_rank=5 (col 14)
sub_hrank2_row='2|[]|[]|[]|[]|2|12|[]|\N|\N|\N|'"$sub_hrank2_label"'|1|5|[]|0|'"$sub_order"'|hrank2|[a]|[]|[]|[]|0.0|[]'
# fields 1..24, hrank=\N (col 6), manin_rank=\N (col 14) — ranks not yet computed
sub_hrankN_row='\N|[]|[]|[]|[]|\N|12|[]|\N|\N|\N|'"$sub_hrankN_label"'|1|\N|[]|0|'"$sub_order"'|hrankN|[a]|[]|[]|[]|0.0|[]'

printf '%s\n' "$sub_hrank0_row" > "$mock_data/subgroups/$sub_order/$sub_hrank0_label"
printf '%s\n' "$sub_hrank2_row" > "$mock_data/subgroups/$sub_order/$sub_hrank2_label"
printf '%s\n' "$sub_hrankN_row" > "$mock_data/subgroups/$sub_order/$sub_hrankN_label"

# ── seed mock gamma0 files ────────────────────────────────────────────────────
# Gamma0 schema (LMFDBGrpSL2CliffGamma0_ATTRS, 17 fields, alphabetical):
#   1:abelianization  2:defining_element  3:defining_element_label
#   4:fp_coset_representatives  5:fp_generators  6:homological_rank  7:index
#   8:label  9:level_norm  10:manin_rank  11:matrix_coset_representatives
#   12:matrix_generators  13:num_cusps  14:order  15:rank  16:relations
#   17:timing

g0_hrank0_label="$g0_order.99.hrank0"
g0_hrank2_label="$g0_order.99.hrank2"
g0_hrankN_label="$g0_order.99.hrankN"

g0_hrank0_row='[]|[]|hrank0_def|[]|[]|0|12|'"$g0_hrank0_label"'|99|0|[]|[]|0|'"$g0_order"'|0|[]|0.0'
g0_hrank2_row='[]|[]|hrank2_def|[]|[]|2|12|'"$g0_hrank2_label"'|99|5|[]|[]|0|'"$g0_order"'|0|[]|0.0'
g0_hrankN_row='[]|[]|hrankN_def|[]|[]|\N|12|'"$g0_hrankN_label"'|99|\N|[]|[]|0|'"$g0_order"'|0|[]|0.0'

printf '%s\n' "$g0_hrank0_row" > "$mock_data/gamma0/$g0_order/$g0_hrank0_label"
printf '%s\n' "$g0_hrank2_row" > "$mock_data/gamma0/$g0_order/$g0_hrank2_label"
printf '%s\n' "$g0_hrankN_row" > "$mock_data/gamma0/$g0_order/$g0_hrankN_label"

# ── override dispatch.sh globals before sourcing ──────────────────────────────
export DISPATCH_DIR="$root/dispatch"
export INFLIGHT="$root/dispatch/inflight.txt"
export HISTORY="$root/dispatch/history.log"
export LOCKS_DIR="$root/dispatch/locks"
export DATA_DIR="$mock_data"

# Source dispatch.sh — BASH_SOURCE guard prevents main() from running.
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

# Reassign after sourcing so sourced functions see our overrides.
DISPATCH_DIR="$root/dispatch"
INFLIGHT="$root/dispatch/inflight.txt"
HISTORY="$root/dispatch/history.log"
LOCKS_DIR="$root/dispatch/locks"
DATA_DIR="$mock_data"

# ── helpers ───────────────────────────────────────────────────────────────────

pass_count=0
fail_count=0

assert_true() {
    local desc="$1"; shift
    if "$@"; then
        echo "  PASS: $desc"
        pass_count=$((pass_count + 1))
    else
        echo "  FAIL: $desc (expected true, got exit $?)"
        fail_count=$((fail_count + 1))
    fi
}

assert_false() {
    local desc="$1"; shift
    if "$@"; then
        echo "  FAIL: $desc (expected false, got exit 0)"
        fail_count=$((fail_count + 1))
    else
        echo "  PASS: $desc"
        pass_count=$((pass_count + 1))
    fi
}

# ── confirm helpers exist (catches accidental rename) ─────────────────────────
if ! declare -F cbmf_sub_done >/dev/null; then
    echo "FAIL: cbmf_sub_done not defined after sourcing dispatch.sh"
    exit 1
fi
if ! declare -F cbmf_gamma0_done >/dev/null; then
    echo "FAIL: cbmf_gamma0_done not defined after sourcing dispatch.sh"
    exit 1
fi
# The prior pre-filter helpers must be gone — this fix supersedes them.
if declare -F sub_has_positive_hrank >/dev/null; then
    echo "FAIL: sub_has_positive_hrank still defined (should be removed per #267 cleanup)"
    exit 1
fi
if declare -F gamma0_has_positive_hrank >/dev/null; then
    echo "FAIL: gamma0_has_positive_hrank still defined (should be removed per #267 cleanup)"
    exit 1
fi

# ── run assertions ────────────────────────────────────────────────────────────

echo "test-267-cbmf-skip-persistence:"

# --- cbmf_sub_done ----------------------------------------------------------

# Core case 1: source data has hrank=0 → terminally done.
assert_true  "cbmf_sub_done true for hrank=0 (terminally done, no eigenforms can exist)" \
    cbmf_sub_done "$sub_order" "$sub_hrank0_label"

# Core case 2: hrank>0 and no eigenform on disk → NOT done.
assert_false "cbmf_sub_done false for hrank=2 with no eigenform file" \
    cbmf_sub_done "$sub_order" "$sub_hrank2_label"

# Core case 3: hrank>0 with an eigenform file → done (eigenform branch).
touch "$mock_data/cbmf_sub_eigenforms/$sub_order/$sub_hrank2_label-1.0.0.a"
assert_true  "cbmf_sub_done true for hrank=2 once an eigenform file is written" \
    cbmf_sub_done "$sub_order" "$sub_hrank2_label"

# Edge case: missing source file → not done (item not yet enumerated).
assert_false "cbmf_sub_done false when source file is missing" \
    cbmf_sub_done "$sub_order" "no-such-label"

# Edge case: hrank=\N → not done (ranks not yet computed, must wait for ranks tier).
assert_false "cbmf_sub_done false when hrank=\\N (ranks not yet computed)" \
    cbmf_sub_done "$sub_order" "$sub_hrankN_label"

# --- cbmf_gamma0_done -------------------------------------------------------

# Core case 1: source data has hrank=0 → terminally done.
assert_true  "cbmf_gamma0_done true for hrank=0 (terminally done, no eigenforms can exist)" \
    cbmf_gamma0_done "$g0_order" "$g0_hrank0_label"

# Core case 2: hrank>0 and no eigenform on disk → NOT done.
assert_false "cbmf_gamma0_done false for hrank=2 with no eigenform file" \
    cbmf_gamma0_done "$g0_order" "$g0_hrank2_label"

# Core case 3: hrank>0 with an eigenform file → done (eigenform branch).
touch "$mock_data/cbmf_gamma0_eigenforms/$g0_order/$g0_hrank2_label-1.0.0.a"
assert_true  "cbmf_gamma0_done true for hrank=2 once an eigenform file is written" \
    cbmf_gamma0_done "$g0_order" "$g0_hrank2_label"

# Edge case: missing source file → not done.
assert_false "cbmf_gamma0_done false when source file is missing" \
    cbmf_gamma0_done "$g0_order" "no-such-label"

# Edge case: hrank=\N → not done.
assert_false "cbmf_gamma0_done false when hrank=\\N (ranks not yet computed)" \
    cbmf_gamma0_done "$g0_order" "$g0_hrankN_label"

echo
echo "test-267: $pass_count passed, $fail_count failed"

[[ $fail_count -eq 0 ]] || exit 1
exit 0
