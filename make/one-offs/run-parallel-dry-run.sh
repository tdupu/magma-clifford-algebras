#!/usr/bin/env bash
# run-parallel-dry-run.sh
# Launch one Magma DRY_RUN worker per gamma0 order directory.
# Run from: magma/make/one-offs/
# Usage: DRY_RUN_TIMEB=120 bash run-parallel-dry-run.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

DATA_GAMMA0="../../DATA/gamma0"
TIMEB="${DRY_RUN_TIMEB:-120}"

mkdir -p logs

# Pre-warm the Magma .sig cache before parallel launch.
# When 15+ processes all AttachSpec simultaneously after a .sig purge, they race
# to write the same .sig files; all but one see "Incomplete signature" and exit.
# One serial attach creates all .sig files; the parallel workers then just read them.
echo "Pre-warming Magma spec cache..."
printf 'AttachSpec("../../hecke.spec"); quit;\n' | magma > /dev/null 2>&1
echo "Spec cache ready."

# Get list of orders
mapfile -t ORDERS < <(ls "$DATA_GAMMA0" 2>/dev/null | grep -v '^\.' | sort)
echo "Found ${#ORDERS[@]} orders in $DATA_GAMMA0"

if [[ ${#ORDERS[@]} -eq 0 ]]; then
    echo "ERROR: no orders found in $DATA_GAMMA0"
    exit 1
fi

PIDS=()
LOG_FILES=()

for order in "${ORDERS[@]}"; do
    LOG="logs/dry-run-v2-${order}.log"
    LOG_FILES+=("$LOG")
    ORDER_FILTER="$order" \
        DRY_RUN=1 \
        ALLOW_RECOMPUTE_FALLBACK=1 \
        DRY_RUN_TIMEB="$TIMEB" \
        magma make-repair-gamma0-generators.mag > "$LOG" 2>&1 &
    PID=$!
    PIDS+=($PID)
    echo "  Launched order=$order PID=$PID log=$LOG"
done

echo ""
echo "Waiting for ${#PIDS[@]} parallel workers..."
FAILED=0
for i in "${!PIDS[@]}"; do
    pid="${PIDS[$i]}"
    order="${ORDERS[$i]}"
    if wait "$pid"; then
        echo "  DONE: $order (PID $pid)"
    else
        echo "  FAIL: $order (PID $pid, exit $?)"
        FAILED=$((FAILED + 1))
    fi
done

echo ""
echo "=== Aggregated route counts ==="
echo "OK:                 $(cat "${LOG_FILES[@]}" 2>/dev/null | grep -c '\[OK\]' || echo 0)"
echo "REORDER:            $(cat "${LOG_FILES[@]}" 2>/dev/null | grep -c 'route=REORDER' || echo 0)"
echo "RECOMPUTE_IQ:       $(cat "${LOG_FILES[@]}" 2>/dev/null | grep -c 'route=RECOMPUTE_IQ' || echo 0)"
echo "TIMED_OUT:          $(cat "${LOG_FILES[@]}" 2>/dev/null | grep -c 'route=TIMED_OUT' || echo 0)"

# Extract per-route lists into canonical files.
# Log line format (single-file): "  <label>: [DRY_RUN] route=REORDER ..."
# When grep reads multiple files it prepends "filename:"; strip that first.
grep 'route=RECOMPUTE_IQ' "${LOG_FILES[@]}" 2>/dev/null \
    | sed 's/^[^:]*\.log://; s/^[[:space:]]*//' \
    | sed 's/: \[DRY_RUN\] route=RECOMPUTE_IQ.*//' \
    > logs/recompute-iq-list.txt || true
grep 'route=TIMED_OUT' "${LOG_FILES[@]}" 2>/dev/null \
    | sed 's/^[^:]*\.log://; s/^[[:space:]]*//' \
    | sed 's/: \[DRY_RUN\] route=TIMED_OUT.*//' \
    > logs/timed-out-list.txt || true
grep 'route=REORDER' "${LOG_FILES[@]}" 2>/dev/null \
    | sed 's/^[^:]*\.log://; s/^[[:space:]]*//' \
    | sed 's/: \[DRY_RUN\] route=REORDER.*//' \
    > logs/reorder-list.txt || true
echo ""
echo "REORDER list:      logs/reorder-list.txt ($(wc -l < logs/reorder-list.txt 2>/dev/null || echo 0) items)"
echo "RECOMPUTE_IQ list: logs/recompute-iq-list.txt ($(wc -l < logs/recompute-iq-list.txt 2>/dev/null || echo 0) items)"
echo "TIMED_OUT list:    logs/timed-out-list.txt ($(wc -l < logs/timed-out-list.txt 2>/dev/null || echo 0) items)"

# Touch sentinel
touch logs/dry-run-v2-sentinel.txt
echo ""
echo "Sentinel written: logs/dry-run-v2-sentinel.txt"
if [[ $FAILED -gt 0 ]]; then
    echo "WARNING: $FAILED worker(s) failed."
    exit 1
fi
echo "All workers succeeded."
