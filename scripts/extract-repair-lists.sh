#!/usr/bin/env bash
# extract-repair-lists.sh
# One-shot script: pull DRY_RUN logs from server (optional) and extract
# REORDER / RECOMPUTE_IQ / DEFER_QUATERNIONIC route lists.
# Usage: bash magma/scripts/extract-repair-lists.sh [--server aia-s27] [--log-dir magma/make/one-offs/logs]

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SELF_DIR/../.." && pwd)"

# Defaults
SERVER="aia-s27"
LOG_DIR="$REPO_DIR/magma/make/one-offs/logs"

# Arg parsing
while [[ $# -gt 0 ]]; do
    case "$1" in
        --server)   shift; SERVER="$1" ;;
        --log-dir)  shift; LOG_DIR="$1" ;;
        *)          echo "Unknown flag: $1" >&2; exit 1 ;;
    esac
    shift
done

mkdir -p "$LOG_DIR"

# Step 1: fetch logs from server (if server given)
if [[ -n "$SERVER" ]]; then
    echo "Fetching dry-run-v2-*.log from $SERVER ..."
    scp -n "${SERVER}:~/hecke/magma/make/one-offs/logs/dry-run-v2-*.log" "$LOG_DIR/" 2>/dev/null || true
    echo "Fetch complete."
fi

# Step 2: glob local logs (use word-splitting-safe glob, not mapfile, for bash 3.x compat)
LOG_FILES=()
while IFS= read -r f; do LOG_FILES+=("$f"); done < <(ls "$LOG_DIR"/dry-run-v2-*.log 2>/dev/null | sort)
if [[ ${#LOG_FILES[@]} -eq 0 ]]; then
    echo "ERROR: no dry-run-v2-*.log files found in $LOG_DIR" >&2
    exit 1
fi
echo "Found ${#LOG_FILES[@]} log file(s)."

# Step 3: extract route lists (same patterns as run-parallel-dry-run.sh lines 75-86)
# sort -u deduplicates items that appear multiple times in a log (some logs have
# multiple Magma sessions appended, and the tee design emits each line twice per session).
# grep -E '^[0-9A-Za-z_.]+$' filters out malformed split-lines at session boundaries.
grep 'route=RECOMPUTE_IQ' "${LOG_FILES[@]}" 2>/dev/null \
    | sed 's/^[^:]*\.log://; s/^[[:space:]]*//' \
    | sed 's/: \[DRY_RUN\] route=RECOMPUTE_IQ.*//' \
    | grep -E '^[0-9A-Za-z_.]+$' \
    | sort -u \
    > "$LOG_DIR/recompute-iq-list.txt" || true

grep 'route=DEFER_QUATERNIONIC' "${LOG_FILES[@]}" 2>/dev/null \
    | sed 's/^[^:]*\.log://; s/^[[:space:]]*//' \
    | sed 's/: \[DRY_RUN\] route=DEFER_QUATERNIONIC.*//' \
    | grep -E '^[0-9A-Za-z_.]+$' \
    | sort -u \
    > "$LOG_DIR/defer-quaternionic-list.txt" || true

grep 'route=REORDER' "${LOG_FILES[@]}" 2>/dev/null \
    | sed 's/^[^:]*\.log://; s/^[[:space:]]*//' \
    | sed 's/: \[DRY_RUN\] route=REORDER.*//' \
    | grep -E '^[0-9A-Za-z_.]+$' \
    | sort -u \
    > "$LOG_DIR/reorder-list.txt" || true

# Step 4: print counts
echo ""
echo "=== Route list counts ==="
echo "REORDER:            $(wc -l < "$LOG_DIR/reorder-list.txt" 2>/dev/null || echo 0) items -> $LOG_DIR/reorder-list.txt"
echo "RECOMPUTE_IQ:       $(wc -l < "$LOG_DIR/recompute-iq-list.txt" 2>/dev/null || echo 0) items -> $LOG_DIR/recompute-iq-list.txt"
echo "DEFER_QUATERNIONIC: $(wc -l < "$LOG_DIR/defer-quaternionic-list.txt" 2>/dev/null || echo 0) items -> $LOG_DIR/defer-quaternionic-list.txt"

# Step 5: sentinel
touch "$LOG_DIR/extract-repair-lists-sentinel.txt"
echo ""
echo "Sentinel written: $LOG_DIR/extract-repair-lists-sentinel.txt"
echo "Done. Run queue-repairs.sh next to populate dispatch/priority.conf."
