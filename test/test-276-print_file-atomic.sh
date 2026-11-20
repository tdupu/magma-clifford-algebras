#!/usr/bin/env bash
# test-276-print_file-atomic.sh
#
# Race-condition regression for #276 (PrintFileSafe atomic rename).
#
# Strategy: spawn a Magma worker that calls PrintFileSafe with overwrite:=true
# to write a large payload. Kill the worker with SIGKILL after a short delay.
# Assert the target file is either OLD (atomic rollback) or NEW (atomic commit)
# — never partial, never deleted.
#
# Pre-#276 (`rm` then `PrintFile`): SIGKILL between `rm` and `PrintFile` left
# the file deleted. SIGKILL during `PrintFile` left a truncated/partial file.
#
# Post-#276 (`PrintFile` to tmp then `mv`): SIGKILL during tmp-write leaves the
# original intact (mv hasn't fired). SIGKILL between tmp-write and mv leaves
# the original intact (still no mv). After mv, the new content is fully on
# disk. No partial state observable.
#
# Run from magma/test/:  bash test-276-print_file-atomic.sh

set -uo pipefail

WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP=/tmp/test-276-race
ITERATIONS=20

rm -rf "$TMP"
mkdir -p "$TMP"

pass=0
fail=0

# Build a Magma helper that overwrites a target file with a ~1MB payload.
cat > "$TMP/race-helper.mag" <<'MAG'
AttachSpec("../../hecke.spec");
SetLMFDBRootFolder("../../");
SetVerbose("Clifford", 0);
target := GetEnv("TARGET");
// ~1MB payload: enough wall-clock to land a kill mid-write
chunk := &*[ "X" : i in [1..1024]];
payload := &*[ chunk : i in [1..1024]];
PrintFileSafe(target, payload : overwrite := true);
MAG

for i in $(seq 1 $ITERATIONS); do
    target="$TMP/file-$i.txt"
    echo -n "OLD_CONTENT" > "$target"

    # Spawn Magma helper in background
    (cd "$WORKTREE_ROOT/magma/test" && TARGET="$target" magma -b "$TMP/race-helper.mag" > /dev/null 2>&1) &
    pid=$!

    # Kill after random delay 5-50 ms
    sleep_ms=$(( (RANDOM % 45) + 5 ))
    sleep "0.0${sleep_ms}"
    kill -KILL "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null

    # Assert: file must exist AND be either "OLD_CONTENT" or 1MB of 'X'
    if [[ ! -f "$target" ]]; then
        echo "  iter $i: FAIL (file deleted)"
        (( fail++ ))
        continue
    fi

    size=$(stat -f%z "$target" 2>/dev/null || stat -c%s "$target")
    head=$(head -c 11 "$target")

    if [[ "$head" == "OLD_CONTENT" && "$size" == "11" ]]; then
        # Atomic rollback: original intact
        (( pass++ ))
    elif [[ "$size" == "1048576" ]]; then
        # Atomic commit: full new content (1MB of X)
        all_x=$(LC_ALL=C tr -d 'X' < "$target" | wc -c | tr -d ' ')
        if [[ "$all_x" == "0" ]]; then
            (( pass++ ))
        else
            echo "  iter $i: FAIL (1MB size but contains non-X bytes)"
            (( fail++ ))
        fi
    else
        echo "  iter $i: FAIL (partial state: size=$size, head=$head)"
        (( fail++ ))
    fi

    # No stale temp file should be left
    n_tmp=$(ls "$TMP"/.tmp.dispatch* 2>/dev/null | wc -l | tr -d ' ')
    if [[ "$n_tmp" != "0" ]]; then
        echo "  iter $i: WARNING ($n_tmp stale .tmp.dispatch.* files)"
    fi
done

echo ""
echo "test-276-print_file-atomic.sh: $pass passed, $fail failed (of $ITERATIONS)"
[[ "$fail" -eq 0 ]]
