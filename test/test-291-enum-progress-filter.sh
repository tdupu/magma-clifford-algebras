#!/usr/bin/env bash
# test-291-enum-progress-filter.sh
#
# Verifies the cache-reader in dispatch.sh's enum_pending_gamma0_{pp,comp}
# correctly skips "# PROGRESS ..." trail lines emitted by dispatch-enum.mag
# (#291) while still emitting actual `<item>\t<label>` rows.
#
# Pre-#291: dispatch-enum.mag printed only `<item>\t<label>` rows. A 4hr stall
# inside Magma's `snfs_up_to(Hurwitz_O, 420)` left the daemon wedged with no
# operator visibility into "is it making progress or hung?"
#
# Post-#291: dispatch-enum.mag prints "# PROGRESS ..." breadcrumbs throughout
# (start, snfs_up_to entry/exit, per-pdet scan, done). dispatch.sh's
# enum_pending_gamma0_{pp,comp} skip lines starting with "#" so the parser
# behavior is unchanged.
#
# Run from magma/test/:  bash test-291-enum-progress-filter.sh

set -uo pipefail

TMP=$(mktemp -d -t enum-progress-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

# Synthetic cache file with interleaved progress + data
cat > "$TMP/cache" <<'EOF'
# PROGRESS start: order=2.1.m4.x.y.z step=gamma0-pp pdet_max=29
# PROGRESS calling snfs_up_to(O, 29) — the expensive step
matrix=[[2,0],[0,1]]	2.1.m4.x.y.z.2.1
# PROGRESS snfs_up_to returned 11 pdets
matrix=[[3,0],[0,1]]	2.1.m4.x.y.z.3.1
matrix=[[5,0],[0,1]]	2.1.m4.x.y.z.5.1
# PROGRESS done: emitted 3 pending items
EOF

# Replicate the parser loop from enum_pending_gamma0_pp() — just the cache
# read + filter, not the inflight/done checks (those need a real daemon).
parse_cache() {
    local cache="$1"
    while IFS=$'\t' read -r item expected_label; do
        [[ "$item" == \#* ]] && continue
        [[ -z "$item" || -z "$expected_label" ]] && continue
        printf '%s\t%s\n' "synthetic-order" "$item"
    done < "$cache"
}

output="$(parse_cache "$TMP/cache")"

# Expectation: 3 data rows emitted, 4 progress lines filtered out.
emitted="$(printf '%s\n' "$output" | grep -c '^synthetic-order' || true)"
if [[ "$emitted" == "3" ]]; then
    echo "A. parser emits exactly 3 data rows (PROGRESS filtered) ✓"
    (( pass++ ))
else
    echo "A. FAIL: expected 3, got $emitted"
    printf '%s\n' "$output" | sed 's/^/    /'
    (( fail++ ))
fi

# Expectation: no progress lines appear in output
if ! printf '%s\n' "$output" | grep -q '^#'; then
    echo "B. no PROGRESS lines leak into output ✓"
    (( pass++ ))
else
    echo "B. FAIL: PROGRESS lines leaked"
    (( fail++ ))
fi

# Expectation: data rows are the right items
expected="matrix=[[2,0],[0,1]]
matrix=[[3,0],[0,1]]
matrix=[[5,0],[0,1]]"
actual="$(printf '%s\n' "$output" | awk '{print $2}')"
if [[ "$actual" == "$expected" ]]; then
    echo "C. data rows preserved in order ✓"
    (( pass++ ))
else
    echo "C. FAIL — expected:"
    echo "$expected" | sed 's/^/    /'
    echo "   actual:"
    echo "$actual" | sed 's/^/    /'
    (( fail++ ))
fi

# dispatch.sh bash syntax check (the actual file, not just the parser snippet)
WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if bash -n "$WORKTREE_ROOT/magma/scripts/dispatch.sh" 2>"$TMP/syntax.err"; then
    echo "D. dispatch.sh bash syntax OK ✓"
    (( pass++ ))
else
    echo "D. FAIL:"
    sed 's/^/    /' "$TMP/syntax.err"
    (( fail++ ))
fi

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
