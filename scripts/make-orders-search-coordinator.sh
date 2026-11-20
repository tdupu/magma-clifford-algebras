#!/usr/bin/env bash
# make-orders-search-coordinator.sh — parallel coordinator for order search.
#
# For each N-level, enumerates (a,...) tuples, dispatches one Magma worker per
# tuple (up to --procs in parallel), waits for all to finish, then writes the
# N-level checkpoint. Delegates per-tuple computation to make-orders-search-dimK.mag
# in single-tuple worker mode (MAGMA_A/B/C/D env vars).
#
# Usage:
#   bash make-orders-search-coordinator.sh \
#       --dim 3 --procs 8 --bound 26 --n-upper 78 \
#       --make-dir /path/magma/make \
#       --data-dir /path/magma/DATA \
#       --log-dir  /path/logs
#
# Defaults: --n-lower 0 (resume from checkpoint), --n-upper depends on dim.

set -uo pipefail

DIM=2; PROCS=4; BOUND=0; N_LOWER=0; N_UPPER=0
MAKE_DIR=""; DATA_DIR=""; LOG_DIR=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dim)      DIM="$2";      shift 2 ;;
        --procs)    PROCS="$2";    shift 2 ;;
        --bound)    BOUND="$2";    shift 2 ;;
        --n-lower)  N_LOWER="$2";  shift 2 ;;
        --n-upper)  N_UPPER="$2";  shift 2 ;;
        --make-dir) MAKE_DIR="$2"; shift 2 ;;
        --data-dir) DATA_DIR="$2"; shift 2 ;;
        --log-dir)  LOG_DIR="$2";  shift 2 ;;
        *) echo "unknown flag $1" >&2; exit 1 ;;
    esac
done

for v in MAKE_DIR DATA_DIR LOG_DIR; do
    [[ -n "${!v}" ]] || { echo "missing --${v,,}" >&2; exit 1; }
done

# Defaults per dim
case "$DIM" in
    2) SCRIPT="make-orders-search-dim2.mag"
       [[ $BOUND -eq 0 ]] && BOUND=30
       [[ $N_UPPER -eq 0 ]] && N_UPPER=60 ;;
    3) SCRIPT="make-orders-search-dim3.mag"
       [[ $BOUND -eq 0 ]] && BOUND=26
       [[ $N_UPPER -eq 0 ]] && N_UPPER=78 ;;
    4) SCRIPT="make-orders-search-dim4.mag"
       [[ $BOUND -eq 0 ]] && BOUND=20
       [[ $N_UPPER -eq 0 ]] && N_UPPER=80 ;;
    *) echo "unknown dim $DIM (must be 2, 3, or 4)" >&2; exit 1 ;;
esac

CHECKPOINT="$DATA_DIR/orders/progress-search-dim${DIM}"
MAIN_LOG="$LOG_DIR/search-coordinator-dim${DIM}.log"
mkdir -p "$LOG_DIR" "$DATA_DIR/orders"

# Determine start N from checkpoint if N_LOWER=0
if [[ $N_LOWER -eq 0 ]]; then
    if [[ -f "$CHECKPOINT" ]]; then
        last_N=$(cat "$CHECKPOINT" 2>/dev/null || echo $((DIM - 1)))
        N_LOWER=$((last_N + 1))
    else
        N_LOWER=$DIM
    fi
fi

echo "=== make-orders-search-coordinator dim=$DIM N=$N_LOWER..$N_UPPER bound=$BOUND procs=$PROCS ===" \
    | tee -a "$MAIN_LOG"

cd "$MAKE_DIR"

for ((N=N_LOWER; N<=N_UPPER; N++)); do
    # Generate all valid tuples for this N
    tuples=()
    if [[ $DIM -eq 2 ]]; then
        for ((a=1; a<=N/2 && a<=BOUND; a++)); do
            b=$((N-a))
            ((b >= a && b <= BOUND)) && tuples+=("${a} ${b}")
        done
    elif [[ $DIM -eq 3 ]]; then
        for ((a=1; a<=N/3 && a<=BOUND; a++)); do
            rem_ab=$((N-a))
            for ((b=a; b<=rem_ab/2 && b<=BOUND; b++)); do
                c=$((rem_ab-b))
                ((c >= b && c <= BOUND)) && tuples+=("${a} ${b} ${c}")
            done
        done
    elif [[ $DIM -eq 4 ]]; then
        for ((a=1; a<=N/4 && a<=BOUND; a++)); do
            for ((b=a; b<=(N-a)/3 && b<=BOUND; b++)); do
                for ((c=b; c<=(N-a-b)/2 && c<=BOUND; c++)); do
                    d=$((N-a-b-c))
                    ((d >= c && d <= BOUND)) && tuples+=("${a} ${b} ${c} ${d}")
                done
            done
        done
    fi

    if [[ ${#tuples[@]} -eq 0 ]]; then
        echo "N=$N: no tuples" | tee -a "$MAIN_LOG"
        echo "$N" > "$CHECKPOINT"
        continue
    fi

    echo "N=$N: ${#tuples[@]} tuples" | tee -a "$MAIN_LOG"

    running=0
    declare -a child_pids=()

    for tuple in "${tuples[@]}"; do
        read -ra parts <<< "$tuple"
        # Build a safe log filename and env args
        tuple_tag="${parts[*]// /_}"
        per_log="$LOG_DIR/search-dim${DIM}-${tuple_tag}.log"
        case "$DIM" in
            2) env_args="MAGMA_A=${parts[0]} MAGMA_B=${parts[1]}" ;;
            3) env_args="MAGMA_A=${parts[0]} MAGMA_B=${parts[1]} MAGMA_C=${parts[2]}" ;;
            4) env_args="MAGMA_A=${parts[0]} MAGMA_B=${parts[1]} MAGMA_C=${parts[2]} MAGMA_D=${parts[3]}" ;;
        esac

        # shellcheck disable=SC2086
        env $env_args magma -b "$MAKE_DIR/$SCRIPT" >> "$per_log" 2>&1 &
        child_pids+=($!)
        ((running++)) || true

        if [[ $running -ge $PROCS ]]; then
            wait -n 2>/dev/null || true
            ((running--)) || true
        fi
    done

    # Drain remaining workers for this N-level
    wait

    # Aggregate SUMMARY lines and write N-level checkpoint
    total_written=0; total_skipped=0
    for tuple in "${tuples[@]}"; do
        tuple_tag="${tuple// /_}"
        per_log="$LOG_DIR/search-dim${DIM}-${tuple_tag}.log"
        [[ -f "$per_log" ]] || continue
        w=$(grep "^SUMMARY " "$per_log" 2>/dev/null | grep -o "written=[0-9]*" | cut -d= -f2 | tail -1 || echo 0)
        s=$(grep "^SUMMARY " "$per_log" 2>/dev/null | grep -o "skipped=[0-9]*" | cut -d= -f2 | tail -1 || echo 0)
        total_written=$(( total_written + ${w:-0} ))
        total_skipped=$(( total_skipped + ${s:-0} ))
    done

    echo "$N" > "$CHECKPOINT"
    echo "  checkpoint N=$N  written=$total_written skipped=$total_skipped" | tee -a "$MAIN_LOG"
done

echo "=== Done ===" | tee -a "$MAIN_LOG"
