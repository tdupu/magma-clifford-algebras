#!/usr/bin/env bash
# repair-blanked-ranks.sh
#
# Scans DATA/gamma0/ and DATA/subgroups/ for files where rank columns were
# blanked by the rm-PrintFile non-atomic write race (#272). Reports affected
# items and, unless DRY_RUN=1, deletes them so the dispatcher re-queues them.
#
# Rank columns (pipe-separated, 1-indexed):
#   gamma0:    col 6  = homological_rank,  col 10 = manin_rank
#   subgroups: col 6  = homological_rank,  col 14 = manin_rank
#
# Usage (from magma/make/one-offs/):
#   DRY_RUN=1 bash repair-blanked-ranks.sh          # scan only, no deletions
#   bash repair-blanked-ranks.sh                     # delete corrupted files
#   DATA_ROOT=/path/to/magma bash repair-blanked-ranks.sh   # override data root
#
# Run from magma/make/one-offs/ (default DATA_ROOT is ../../).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_ROOT="${DATA_ROOT:-$SCRIPT_DIR/../../}"
DATA_DIR="$DATA_ROOT/DATA"
DRY_RUN="${DRY_RUN:-0}"

gamma0_dir="$DATA_DIR/gamma0"
subs_dir="$DATA_DIR/subgroups"

corrupted=()

scan_dir() {
    local dir="$1"
    local col_rank="$2"    # homological_rank column index
    local col_manin="$3"   # manin_rank column index
    local label="$4"

    [[ -d "$dir" ]] || return 0

    while IFS= read -r -d '' f; do
        # Check for empty string in either rank column.
        # Empty = field exists but is zero-length (not \N, which is a valid null).
        # Use grep exit code to avoid set -e tripping on awk exit 1 for clean files.
        local is_corrupt
        is_corrupt=$(awk -F"|" -v r="$col_rank" -v m="$col_manin" \
            'NR==1 { print ($r=="" || $m=="") ? "1" : "0" }' "$f" 2>/dev/null || echo "0")
        if [[ "$is_corrupt" == "1" ]]; then
            corrupted+=("$label:$f")
        fi
    done < <(find "$dir" -mindepth 2 -maxdepth 2 -type f -print0 2>/dev/null)
}

echo "==> Scanning $gamma0_dir (col6=homological_rank, col10=manin_rank)"
scan_dir "$gamma0_dir" 6 10 "gamma0"

echo "==> Scanning $subs_dir (col6=homological_rank, col14=manin_rank)"
scan_dir "$subs_dir" 6 14 "subgroups"

if [[ ${#corrupted[@]} -eq 0 ]]; then
    echo "==> No corrupted files found. Nothing to do."
    exit 0
fi

echo ""
echo "==> Found ${#corrupted[@]} corrupted file(s):"
for entry in "${corrupted[@]}"; do
    local_type="${entry%%:*}"
    fpath="${entry#*:}"
    echo "  [$local_type] $fpath"
done

if [[ "$DRY_RUN" == "1" ]]; then
    echo ""
    echo "==> DRY_RUN=1: no files deleted. Re-run without DRY_RUN=1 to repair."
    exit 0
fi

echo ""
echo "==> Deleting ${#corrupted[@]} corrupted file(s) so dispatcher re-queues them..."
for entry in "${corrupted[@]}"; do
    fpath="${entry#*:}"
    rm -f "$fpath"
    echo "  DELETED: $fpath"
done

echo "==> Done. Dispatcher will re-queue deleted items on next cycle."
