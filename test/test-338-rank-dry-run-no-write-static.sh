#!/usr/bin/env bash
# test-338-rank-dry-run-no-write-static.sh
#
# Regression test for the #338 rank diagnostic dry run.
#
# `rank_dry_run := true` must mean "nothing is written", on EVERY path.
# The check originally sat only inside the `ab_rank ne 0` branch, so both
# zero-abelianization paths -- the stored-ab fast path and the computed
# `ab_rank eq 0` branch, which falls through to the final write -- wrote a
# record and returned before ever reaching it. Measured: a record file appeared
# on disk during a dry run, while dispatch-ranks.mag reported
# `DISPATCH: SKIP reason=rank_dry_run` for the very item it had just ranked and
# written. The value written was correct and the -1 sentinel never reached
# disk, so this is a lying log line rather than data corruption -- but a
# dry-run sweep silently ranks every zero-abelianization item.
#
# Also pinned: make_gamma0_ranks_single must FORWARD its `diagnostics`
# parameter rather than hard-code `diagnostics := true`. Forced on, every rank
# dispatch emitted one STAGE line per element of ker_ambient_list.
#
# Static, like test-336-gamma0-rank-fastpath-static.sh: it reads the source, so
# it runs without Magma. Check (M) is a mutation control -- with the dry-run
# guards deleted, checks 1-3 must fail (policy P6.2).
#
# Run from anywhere:  bash magma/test/test-338-rank-dry-run-no-write-static.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PKG="$ROOT/magma/package-make.mag"

pass=0
fail=0
check_pass() { echo "  PASS: $1"; pass=$((pass + 1)); }
check_fail() { echo "  FAIL: $1${2:+ - $2}"; fail=$((fail + 1)); }

extract_body() {
  awk '
    /^intrinsic make_gamma0_ranks_single\(/ {in_body=1}
    in_body {print}
    in_body && /^end intrinsic;/ {exit}
  ' "$1"
}

# Line number of the first match of $2 in body $1, empty if absent.
lineno() { printf '%s\n' "$1" | grep -n -- "$2" | head -1 | cut -d: -f1; }

# ---------------------------------------------------------------------------
# Checks 1-3: every write path is preceded by a rank_dry_run bail-out.
# Returns 0 if all three hold. Used on the real source and on the mutant.
# ---------------------------------------------------------------------------
guards_present() {
  local body="$1"
  local l_fast_guard l_fast_write l_abzero_guard l_final_guard l_final_write

  # (1) stored-ab zero-rank fast path
  l_fast_guard=$(lineno "$body" 'rank_dry_run: stored-ab zero-rank fast path')
  l_fast_write=$(lineno "$body" 'stored-ab zero-rank fast path: writing')
  [[ -n "$l_fast_guard" && -n "$l_fast_write" ]] || return 1
  (( l_fast_guard < l_fast_write )) || return 1

  # (2) computed ab_rank eq 0 branch, which falls through to the final write
  l_abzero_guard=$(lineno "$body" 'rank_dry_run: ab_rank=0')
  [[ -n "$l_abzero_guard" ]] || return 1

  # (3) the final write is fenced by a loud invariant, so a future branch that
  #     forgets the check fails instead of quietly writing during a "SKIP" run
  l_final_guard=$(lineno "$body" 'error if rank_dry_run')
  l_final_write=$(lineno "$body" 'calling write_lmfdb_gamma0')
  [[ -n "$l_final_guard" && -n "$l_final_write" ]] || return 1
  (( l_final_guard < l_final_write )) || return 1

  return 0
}

body="$(extract_body "$PKG")"

if [[ -n "$body" ]]; then
  check_pass "make_gamma0_ranks_single body located"
else
  check_fail "make_gamma0_ranks_single body located" "awk extraction returned nothing"
fi

l=$(lineno "$body" 'rank_dry_run: stored-ab zero-rank fast path')
w=$(lineno "$body" 'stored-ab zero-rank fast path: writing')
if [[ -n "$l" && -n "$w" ]] && (( l < w )); then
  check_pass "dry-run bail-out precedes the stored-ab zero-rank fast-path write"
else
  check_fail "dry-run bail-out precedes the stored-ab zero-rank fast-path write" \
             "a dry run writes a record on this path"
fi

if [[ -n "$(lineno "$body" 'rank_dry_run: ab_rank=0')" ]]; then
  check_pass "dry-run bail-out present in the computed ab_rank eq 0 branch"
else
  check_fail "dry-run bail-out present in the computed ab_rank eq 0 branch" \
             "this branch falls through to write_lmfdb_gamma0"
fi

g=$(lineno "$body" 'error if rank_dry_run')
fw=$(lineno "$body" 'calling write_lmfdb_gamma0')
if [[ -n "$g" && -n "$fw" ]] && (( g < fw )); then
  check_pass "final write is fenced by a loud error if rank_dry_run invariant"
else
  check_fail "final write is fenced by a loud error if rank_dry_run invariant" \
             "no invariant before the final write_lmfdb_gamma0"
fi

# ---------------------------------------------------------------------------
# diagnostics must be FORWARDED, never hard-coded true
# ---------------------------------------------------------------------------
if printf '%s\n' "$body" | grep -q 'diagnostics := diagnostics'; then
  check_pass "make_gamma0_ranks_single forwards its diagnostics parameter"
else
  check_fail "make_gamma0_ranks_single forwards its diagnostics parameter" \
             "expected diagnostics := diagnostics in the relative_h1 call"
fi

if printf '%s\n' "$body" | grep -q 'diagnostics := true'; then
  check_fail "make_gamma0_ranks_single does not force diagnostics on" \
             "diagnostics := true makes every rank dispatch emit relative_h1 STAGE lines"
else
  check_pass "make_gamma0_ranks_single does not force diagnostics on"
fi

if printf '%s\n' "$body" | grep -q 'diagnostics := false'; then
  check_pass "diagnostics defaults to false, so defaults match master's output"
else
  check_fail "diagnostics defaults to false, so defaults match master's output" \
             "expected diagnostics := false in the signature"
fi

# ---------------------------------------------------------------------------
# (M) Mutation control: delete the dry-run guards, the checks must fail.
# ---------------------------------------------------------------------------
mutant="$(printf '%s\n' "$body" \
  | grep -v 'rank_dry_run: stored-ab zero-rank fast path' \
  | grep -v 'rank_dry_run: ab_rank=0' \
  | grep -v 'error if rank_dry_run')"

if guards_present "$mutant"; then
  check_fail "mutation control: guards_present still true with the guards removed" \
             "the guard checks cannot fail and are worthless"
else
  check_pass "mutation control: removing the dry-run guards makes the checks fail"
fi

echo
echo "test-338-rank-dry-run-no-write-static.sh: pass=$pass fail=$fail"
[[ $fail -eq 0 ]]
