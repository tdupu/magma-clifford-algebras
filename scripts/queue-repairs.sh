#!/usr/bin/env bash
# queue-repairs.sh — populate the dispatch priority queue with #335 repair items.
# Reads reorder-list.txt and recompute-iq-list.txt from DRY_RUN output logs.
# Usage: bash queue-repairs.sh [--dry-run] [--reorder-only] [--recompute-only] [--limit N]

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SELF_DIR/../.." && pwd)"
PRIORITY="$REPO_DIR/dispatch/priority.conf"
DATA_DIR="$REPO_DIR/magma/DATA"
LOG_DIR="$REPO_DIR/magma/make/one-offs/logs"

dry_run=0
reorder_only=0
recompute_only=0
limit=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)       dry_run=1 ;;
        --reorder-only)  reorder_only=1 ;;
        --recompute-only) recompute_only=1 ;;
        --limit)         shift; limit="$1" ;;
        *) echo "Unknown flag: $1" >&2; exit 1 ;;
    esac
    shift
done

if [[ $dry_run -eq 1 ]]; then
    echo "[dry-run] No changes will be written to priority.conf"
fi

# Find the order for a gamma0 label by locating it under DATA/gamma0/.
find_order() {
    local label="$1"
    local match
    match="$(find "$DATA_DIR/gamma0" -name "$label" -maxdepth 2 2>/dev/null | head -1)"
    if [[ -z "$match" ]]; then echo ""; return; fi
    dirname "$match" | xargs basename
}

# Check if an item is already queued.
already_queued() {
    local label="$1"
    [[ -f "$PRIORITY" ]] && grep -qF "item=$label" "$PRIORITY" 2>/dev/null
}

n_reorder=0
n_recompute=0
n_skipped=0
lines_out=()

process_list() {
    local list_file="$1" route="$2"
    if [[ ! -f "$list_file" ]]; then
        if [[ "$route" == "REORDER" && $recompute_only -eq 1 ]]; then
            echo "  WARNING: $list_file not found — skipping $route items (--recompute-only specified)"
            return
        fi
        echo "ERROR: $list_file not found — run extract-repair-lists.sh first or use --recompute-only to skip REORDER items" >&2
        exit 1
    fi
    local count=0
    while IFS= read -r label; do
        [[ -z "$label" || "$label" =~ ^# ]] && continue
        if [[ $limit -gt 0 && $(( n_reorder + n_recompute )) -ge $limit ]]; then break; fi
        if already_queued "$label"; then
            n_skipped=$(( n_skipped + 1 ))
            continue
        fi
        local order
        order="$(find_order "$label")"
        if [[ -z "$order" ]]; then
            echo "  WARNING: order not found for $label — skipping"
            continue
        fi
        local entry="step=repair order=$order item=$label route=$route"
        lines_out+=("$entry")
        if [[ "$route" == "REORDER" ]]; then n_reorder=$(( n_reorder + 1 )); else n_recompute=$(( n_recompute + 1 )); fi
        count=$(( count + 1 ))
    done < "$list_file"
    echo "  $route: $count items from $list_file"
}

if [[ $recompute_only -eq 0 ]]; then
    process_list "$LOG_DIR/reorder-list.txt" "REORDER"
fi
if [[ $reorder_only -eq 0 ]]; then
    process_list "$LOG_DIR/recompute-iq-list.txt" "RECOMPUTE_IQ"
fi

# Count deferred items (not queued).
n_defer=0
if [[ -f "$LOG_DIR/defer-quaternionic-list.txt" ]]; then
    n_defer=$(grep -c '^[^#]' "$LOG_DIR/defer-quaternionic-list.txt" 2>/dev/null || echo 0)
fi

echo ""
echo "Summary: $n_reorder REORDER, $n_recompute RECOMPUTE_IQ to queue; $n_skipped already-present skipped; $n_defer deferred (quaternionic, NOT queued)"

if [[ ${#lines_out[@]} -eq 0 ]]; then
    echo "Nothing to queue."
    exit 0
fi

if [[ $dry_run -eq 1 ]]; then
    echo ""
    echo "Would append to $PRIORITY:"
    ts="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "# queue-repairs $ts: $n_reorder reorder, $n_recompute recompute-iq queued"
    for entry in "${lines_out[@]}"; do echo "$entry"; done
    exit 0
fi

mkdir -p "$(dirname "$PRIORITY")"
ts="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
{
    echo "# queue-repairs $ts: $n_reorder reorder, $n_recompute recompute-iq queued"
    for entry in "${lines_out[@]}"; do echo "$entry"; done
} >> "$PRIORITY"
echo "Appended to $PRIORITY"
