#!/bin/bash
# run-quat-hom-ranks-phase.sh — Run one phase of the quaternion homological-rank
# computation on this machine (intended for UPF aia-s27).
#
# Usage:
#   bash run-quat-hom-ranks-phase.sh <phase> [--workers N]
#
# Phases:
#   1  →  index  1–200
#   2  →  index 201–400
#   3  →  index 401–600
#   4  →  index 601–800
#   5  →  index 801–1000
#
# Each phase fans out WORKERS parallel Magma processes using stride parallelism.
# Logs go to   ~/hecke/logs/quat-hom-ranks-phase-<N>-worker-<W>.log
#
# Example (run all 5 phases sequentially, 8 workers each):
#   for p in 1 2 3 4 5; do
#     bash ~/hecke/magma/scripts/run-quat-hom-ranks-phase.sh $p --workers 8
#     echo "Phase $p done."
#   done

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
CRUNCH_DIR="$REPO_DIR/magma/make/crunch"
LOG_DIR="$REPO_DIR/logs"
MAGMA_SCRIPT="make-gamma0-hom-ranks-quat.mag"

PHASE="${1:-}"
WORKERS=4  # default parallelism

shift || true
while [[ $# -gt 0 ]]; do
    case "$1" in
        --workers) WORKERS="$2"; shift 2 ;;
        *) echo "Unknown flag: $1"; exit 1 ;;
    esac
done

if [[ -z "$PHASE" ]]; then
    echo "Usage: $0 <phase 1-5> [--workers N]"
    exit 1
fi

case "$PHASE" in
    1) IDX_MIN=1;   IDX_MAX=200  ;;
    2) IDX_MIN=201; IDX_MAX=400  ;;
    3) IDX_MIN=401; IDX_MAX=600  ;;
    4) IDX_MIN=601; IDX_MAX=800  ;;
    5) IDX_MIN=801; IDX_MAX=1000 ;;
    *) echo "Phase must be 1-5"; exit 1 ;;
esac

mkdir -p "$LOG_DIR"

echo "=== Phase $PHASE: index [$IDX_MIN, $IDX_MAX], $WORKERS workers ==="

PIDS=()
for (( w=0; w<WORKERS; w++ )); do
    LOG="$LOG_DIR/quat-hom-ranks-phase-${PHASE}-worker-${w}.log"
    MAGMA_INDEX_MIN="$IDX_MIN" \
    MAGMA_INDEX_MAX="$IDX_MAX" \
    MAGMA_WORKER_IDX="$w" \
    MAGMA_NUM_WORKERS="$WORKERS" \
    magma "$CRUNCH_DIR/$MAGMA_SCRIPT" > "$LOG" 2>&1 &
    PIDS+=($!)
    echo "  Worker $w started (PID $!) → $LOG"
done

echo "Waiting for all $WORKERS workers..."
FAIL=0
for pid in "${PIDS[@]}"; do
    wait "$pid" || FAIL=1
done

if [[ $FAIL -eq 0 ]]; then
    echo "Phase $PHASE complete."
else
    echo "WARNING: one or more workers exited non-zero."
fi

# Print any CUSP FORM FOUND banners from the logs
echo ""
echo "=== Positive hom_rank results from Phase $PHASE ==="
for (( w=0; w<WORKERS; w++ )); do
    LOG="$LOG_DIR/quat-hom-ranks-phase-${PHASE}-worker-${w}.log"
    grep -h "CUSP FORM FOUND\|hom_rank=[1-9]" "$LOG" 2>/dev/null || true
done
