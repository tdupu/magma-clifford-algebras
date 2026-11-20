#!/usr/bin/env bash
# test-285-retry-guard.sh
#
# Verifies the #285 per-item max-retry guard in dispatch.sh:
#
#   - `error_count_path` returns a deterministic per-item path
#   - `record_error_and_check_max` increments the counter on each ERROR
#   - The .skip sentinel is created when count reaches MAX_ITEM_ERRORS
#   - `should_skip_max_errors` returns true once the sentinel exists
#   - MAX_ITEM_ERRORS=0 disables the guard (matches pre-#285 behavior)
#   - Operator-recovery: deleting the .skip sentinel re-enables retries
#
# Run from magma/test/:  bash test-285-retry-guard.sh

set -uo pipefail

WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$WORKTREE_ROOT/magma/scripts/dispatch.sh"
TMP=$(mktemp -d -t retry-guard-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

# Stage a synthetic DISPATCH_DIR + log helpers so the imported functions
# don't fail on missing globals.
export DISPATCH_DIR="$TMP/dispatch"
mkdir -p "$DISPATCH_DIR"
log_warn() { echo "[WARN] $*" >&2; }
export -f log_warn

# Import the three helpers + lock_key (used by error_count_path indirectly).
import_fns() {
    awk '/^lock_key\(\) \{$/,/^\}$/'                            "$DISPATCH_SH"
    awk '/^error_count_path\(\) \{$/,/^\}$/'                    "$DISPATCH_SH"
    awk '/^should_skip_max_errors\(\) \{$/,/^\}$/'              "$DISPATCH_SH"
    awk '/^record_error_and_check_max\(\) \{$/,/^\}$/'          "$DISPATCH_SH"
}
import_fns > "$TMP/fns.sh"
# shellcheck source=/dev/null
source "$TMP/fns.sh"

pass=0
fail=0

# ─────────────────────────────────────────────────────────────────────────────
# (A) Path determinism
# ─────────────────────────────────────────────────────────────────────────────
p1="$(error_count_path "cbmf-gamma0" "2.1.m4" "2.1.m4.12.1")"
p2="$(error_count_path "cbmf-gamma0" "2.1.m4" "2.1.m4.12.1")"
expected="$DISPATCH_DIR/error-counts/cbmf-gamma0/2.1.m4/2.1.m4.12.1"
if [[ "$p1" == "$expected" && "$p2" == "$expected" ]]; then
    echo "A. error_count_path is deterministic and well-formed ✓"
    (( pass++ ))
else
    echo "A. error_count_path FAIL — expected $expected, got $p1"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (B) Counter increments per ERROR; skip sentinel fires at exactly MAX
# ─────────────────────────────────────────────────────────────────────────────
export MAX_ITEM_ERRORS=3
step="cbmf-gamma0"; order="2.1.m4"; item="test.B"

# First two errors: counter increments, no sentinel
record_error_and_check_max "$step" "$order" "$item" "ces_multi_dim" 2>/dev/null
count1="$(cat "$(error_count_path "$step" "$order" "$item")")"
record_error_and_check_max "$step" "$order" "$item" "ces_multi_dim" 2>/dev/null
count2="$(cat "$(error_count_path "$step" "$order" "$item")")"
mid_skip_exists="false"
[[ -f "$(error_count_path "$step" "$order" "$item").skip" ]] && mid_skip_exists="true"

# Third error: counter increments AND sentinel fires
record_error_and_check_max "$step" "$order" "$item" "ces_multi_dim" 2>/dev/null
count3="$(cat "$(error_count_path "$step" "$order" "$item")")"
final_skip_exists="false"
[[ -f "$(error_count_path "$step" "$order" "$item").skip" ]] && final_skip_exists="true"

if [[ "$count1" == "1" && "$count2" == "2" && "$count3" == "3" \
   && "$mid_skip_exists" == "false" && "$final_skip_exists" == "true" ]]; then
    echo "B. counter 1→2→3 + sentinel fires at exactly MAX=3 ✓"
    (( pass++ ))
else
    echo "B. FAIL counter=($count1,$count2,$count3) mid_skip=$mid_skip_exists final_skip=$final_skip_exists"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (C) should_skip_max_errors detects the sentinel post-MAX
# ─────────────────────────────────────────────────────────────────────────────
if should_skip_max_errors "$step" "$order" "$item"; then
    echo "C. should_skip_max_errors returns true after MAX exceeded ✓"
    (( pass++ ))
else
    echo "C. FAIL should_skip_max_errors should return true post-MAX"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (D) Different item is unaffected (counters are per-item)
# ─────────────────────────────────────────────────────────────────────────────
if ! should_skip_max_errors "$step" "$order" "test.D-different"; then
    echo "D. different item NOT flagged (counters are per-item) ✓"
    (( pass++ ))
else
    echo "D. FAIL different item erroneously flagged"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (E) MAX_ITEM_ERRORS=0 disables guard (no counter file, no sentinel)
# ─────────────────────────────────────────────────────────────────────────────
export MAX_ITEM_ERRORS=0
step="ranks-gamma0"; order="2.1.m4"; item="test.E-disabled"
record_error_and_check_max "$step" "$order" "$item" "any_reason" 2>/dev/null
record_error_and_check_max "$step" "$order" "$item" "any_reason" 2>/dev/null
counter_path="$(error_count_path "$step" "$order" "$item")"
if [[ ! -f "$counter_path" && ! -f "${counter_path}.skip" ]]; then
    echo "E. MAX_ITEM_ERRORS=0 disables guard (no counter, no sentinel) ✓"
    (( pass++ ))
else
    echo "E. FAIL guard fired with MAX=0 (counter exists: $([[ -f $counter_path ]] && echo y || echo n), sentinel: $([[ -f ${counter_path}.skip ]] && echo y || echo n))"
    (( fail++ ))
fi
export MAX_ITEM_ERRORS=3

# ─────────────────────────────────────────────────────────────────────────────
# (F) Operator-recovery: deleting the .skip sentinel restores spawnability
# ─────────────────────────────────────────────────────────────────────────────
step="cbmf-gamma0"; order="2.1.m4"; item="test.F-recovery"
for i in 1 2 3; do
    record_error_and_check_max "$step" "$order" "$item" "boom" 2>/dev/null
done
should_skip_max_errors "$step" "$order" "$item" && pre_recovery_skip="yes" || pre_recovery_skip="no"

# Operator deletes the sentinel
rm -f "$(error_count_path "$step" "$order" "$item").skip"
should_skip_max_errors "$step" "$order" "$item" && post_recovery_skip="yes" || post_recovery_skip="no"

if [[ "$pre_recovery_skip" == "yes" && "$post_recovery_skip" == "no" ]]; then
    echo "F. operator-recovery: deleting .skip restores spawnability ✓"
    (( pass++ ))
else
    echo "F. FAIL pre=$pre_recovery_skip post=$post_recovery_skip"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (G) Counter survives operator recovery — if errors continue, MAX still
#     fires on the next ERROR (not after N more)
# ─────────────────────────────────────────────────────────────────────────────
# After (F), counter is at 3, .skip is deleted. The very next ERROR should
# re-create the .skip immediately (count is already >= MAX).
record_error_and_check_max "$step" "$order" "$item" "boom" 2>/dev/null
should_skip_max_errors "$step" "$order" "$item" && next_skip="yes" || next_skip="no"
if [[ "$next_skip" == "yes" ]]; then
    echo "G. counter persists across recovery — next ERROR re-arms sentinel ✓"
    (( pass++ ))
else
    echo "G. FAIL sentinel did not re-arm after one more ERROR (next=$next_skip)"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (H) dispatch.sh bash syntax remains clean
# ─────────────────────────────────────────────────────────────────────────────
if bash -n "$DISPATCH_SH" 2>"$TMP/syntax.err"; then
    echo "H. dispatch.sh bash syntax OK ✓"
    (( pass++ ))
else
    echo "H. dispatch.sh bash syntax FAIL:"
    sed 's/^/    /' "$TMP/syntax.err"
    (( fail++ ))
fi

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
