#!/usr/bin/env bash
# run-dispatch-dry-run.sh
#
# Classify all gamma0 items using the real dispatch-repair-gamma0.mag code path.
# One Magma process per item (matches production dispatch behavior).
# Resumable: skips items that already have a log in logs/dispatch-dry-run/.
# Uses xargs -P for reliable parallelism (no job-pool desync).
#
# Outputs: logs/dispatch-dry-run-reorder-list.txt
#          logs/dispatch-dry-run-recompute-iq-list.txt
#
# Run from: magma/make/one-offs/
# Usage:
#   CONCURRENCY=90 bash run-dispatch-dry-run.sh
#   ORDER_FILTER=2.1.m4 CONCURRENCY=10 bash run-dispatch-dry-run.sh  # single order

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONCURRENCY="${CONCURRENCY:-30}"
ORDER_FILTER="${ORDER_FILTER:-}"
DATA_GAMMA0="$SCRIPT_DIR/../../DATA/gamma0"
DATA_ROOT="$SCRIPT_DIR/../.."
DISPATCH_DIR="$SCRIPT_DIR/../dispatch"
LOG_DIR="$SCRIPT_DIR/logs"
ITEM_LOGS="$LOG_DIR/dispatch-dry-run"

mkdir -p "$ITEM_LOGS"

# Pre-warm Magma .sig cache (prevents race on parallel AttachSpec).
echo "Pre-warming Magma spec cache..."
(cd "$DISPATCH_DIR" && printf 'AttachSpec("../../hecke.spec"); quit;\n' \
    | magma > /dev/null 2>&1)
echo "Spec cache ready."

# Enumerate all items into a tab-separated list (order\titem).
echo "Enumerating gamma0 items..."
ITEM_LIST="$LOG_DIR/dispatch-dry-run-items.txt"
for order_dir in "$DATA_GAMMA0"/*/; do
    order="$(basename "$order_dir")"
    if [[ -n "$ORDER_FILTER" && "$order" != *"$ORDER_FILTER"* ]]; then
        continue
    fi
    for item_file in "$order_dir"*; do
        [[ -f "$item_file" ]] || continue
        item="$(basename "$item_file")"
        printf '%s\t%s\n' "$order" "$item"
    done
done > "$ITEM_LIST"

TOTAL="$(wc -l < "$ITEM_LIST" | tr -d ' ')"

# Build remaining list: skip items with existing log files.
# Format: two lines per item (order then item) for xargs -n 2.
REMAINING_LIST="$LOG_DIR/dispatch-dry-run-remaining.txt"
while IFS=$'\t' read -r order item; do
    [[ -f "$ITEM_LOGS/${item}.log" ]] && continue
    printf '%s\n%s\n' "$order" "$item"
done < "$ITEM_LIST" > "$REMAINING_LIST"

REMAINING=$(( $(wc -l < "$REMAINING_LIST" | tr -d ' ') / 2 ))
ALREADY_DONE=$(( TOTAL - REMAINING ))
echo "Found $TOTAL items total: $ALREADY_DONE already computed, $REMAINING remaining."

if [[ "$REMAINING" -eq 0 ]]; then
    echo "Nothing to do — all items already classified."
else
    echo "Launching up to $CONCURRENCY parallel workers (xargs -P)..."
    echo ""

    # Export variables needed in xargs subprocesses.
    export DISPATCH_DIR DATA_ROOT ITEM_LOGS

    # xargs -n 2: reads (order, item) as two whitespace-separated tokens per invocation.
    # _ is $0; $1=order $2=item inside the bash -c body.
    cat "$REMAINING_LIST" | xargs -P "$CONCURRENCY" -n 2 bash -c '
order=$1; item=$2
log="${ITEM_LOGS}/${item}.log"
cd "$DISPATCH_DIR" && \
DISPATCH_STEP=repair \
DISPATCH_ORDER="$order" \
DISPATCH_ITEM="$item" \
DISPATCH_ROUTE=REORDER \
DISPATCH_DRY_RUN=1 \
DISPATCH_DATA_DIR="${DATA_ROOT}/magma/DATA" \
magma dispatch-repair-gamma0.mag > "$log" 2>&1
' _

    echo "All workers complete."
fi
echo ""

# Aggregate results across all logs (including previously computed).
CLASSIFIED="$(find "$ITEM_LOGS" -name '*.log' 2>/dev/null | wc -l | tr -d ' ')"
echo "=== Classification results ($CLASSIFIED classified logs) ==="
N_REORDER="$(grep -rl 'reason=DRY_REORDER'      "$ITEM_LOGS/" 2>/dev/null | wc -l | tr -d ' ')"
N_RECOMPUTE="$(grep -rl 'reason=DRY_RECOMPUTE_IQ' "$ITEM_LOGS/" 2>/dev/null | wc -l | tr -d ' ')"
N_CLEAN="$(grep -rl 'reason=already_clean'        "$ITEM_LOGS/" 2>/dev/null | wc -l | tr -d ' ')"
N_ERROR=$(( TOTAL - N_REORDER - N_RECOMPUTE - N_CLEAN ))

printf 'CLEAN (already OK): %d\n' "$N_CLEAN"
printf 'REORDER:            %d\n' "$N_REORDER"
printf 'RECOMPUTE_IQ:       %d\n' "$N_RECOMPUTE"
printf 'ERROR/MISSING:      %d\n' "$N_ERROR"
echo ""

# Write label lists.
grep -rl 'reason=DRY_REORDER' "$ITEM_LOGS/" 2>/dev/null \
    | xargs -I{} basename {} .log \
    | sort > "$LOG_DIR/dispatch-dry-run-reorder-list.txt" || true

grep -rl 'reason=DRY_RECOMPUTE_IQ' "$ITEM_LOGS/" 2>/dev/null \
    | xargs -I{} basename {} .log \
    | sort > "$LOG_DIR/dispatch-dry-run-recompute-iq-list.txt" || true

echo "REORDER list:      $LOG_DIR/dispatch-dry-run-reorder-list.txt ($N_REORDER items)"
echo "RECOMPUTE_IQ list: $LOG_DIR/dispatch-dry-run-recompute-iq-list.txt ($N_RECOMPUTE items)"

# Sentinel.
touch "$LOG_DIR/dispatch-dry-run-sentinel.txt"
echo "Sentinel: $LOG_DIR/dispatch-dry-run-sentinel.txt"
