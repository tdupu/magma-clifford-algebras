#!/bin/bash
# bomb.sh — worker pool launcher for one (step, dim, bound) combination.
#
# Enumerates orders from DATA/sl2/ for the given dim, then runs up to --procs
# Magma processes in parallel (one per order). As each finishes the next order
# is dispatched (worker pool, not fixed batch). Writes per-order logs and a
# combined summary to --main-log so crunch.sh DONE detection works unchanged.
#
# Usage (called by mini-crunch.sh when --procs > 0):
#   bash bomb.sh --step prime-power --dim 2 --bound 59 --procs 8 \
#                --make-dir /path/magma/make --data-dir /path/magma/DATA \
#                --log-dir  /path/logs --main-log /path/logs/make-gamma0-prime-power-2.log
#
# Per-order parallelism (ranks, subs-ranks, cbmf-gamma0, cbmf-sub only):
#   --workers-per-order W   launch W Magma processes per order, each processing a
#                           stride-interleaved subset of entries (MAGMA_WORKER_IDX/
#                           MAGMA_NUM_WORKERS env vars). Default: 1 (current behaviour).
#   Per-worker logs: make-${STEP}-${DIM}-${order}-w${wid}.log
#
# Steps: prime-power | composite | subs | ranks | subs-ranks | sl2 | cbmf-gamma0 | cbmf-sub
# For ranks / subs-ranks / sl2 / cbmf-*, --bound is ignored.
# For sl2, orders are enumerated from DATA/orders/ instead of DATA/sl2/.
#
# Requires bash 4.3+ for wait -n (standard on Linux).

set -euo pipefail

STEP=""; DIM=""; BOUND=""; PROCS=1; WORKERS_PER_ORDER=1
MAKE_DIR=""; DATA_DIR=""; LOG_DIR=""; MAIN_LOG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --step)              STEP="$2";              shift 2 ;;
        --dim)               DIM="$2";               shift 2 ;;
        --bound)             BOUND="$2";             shift 2 ;;
        --procs)             PROCS="$2";             shift 2 ;;
        --workers-per-order) WORKERS_PER_ORDER="$2"; shift 2 ;;
        --make-dir)          MAKE_DIR="$2";          shift 2 ;;
        --data-dir)          DATA_DIR="$2";          shift 2 ;;
        --log-dir)           LOG_DIR="$2";           shift 2 ;;
        --main-log)          MAIN_LOG="$2";          shift 2 ;;
        *) echo "bomb.sh: unknown flag $1" >&2; exit 1 ;;
    esac
done

for v in STEP DIM PROCS MAKE_DIR DATA_DIR LOG_DIR MAIN_LOG; do
    [[ -n "${!v}" ]] || { echo "bomb.sh: missing --${v,,}" >&2; exit 1; }
done

# Map step name to script file.
case "$STEP" in
    prime-power)  SCRIPT="make-gamma0-prime-power.mag"        ;;
    composite)    SCRIPT="make-gamma0-composite.mag"          ;;
    subs)         SCRIPT="make-subs.mag"                      ;;
    ranks)        SCRIPT="make-gamma0-ranks.mag"              ;;
    subs-ranks)   SCRIPT="make-subs-ranks.mag"                ;;
    sl2)          SCRIPT="make-sl2.mag"                       ;;
    cbmf-gamma0)  SCRIPT="make-cbmf-gamma0-eigenforms.mag"   ;;
    cbmf-sub)     SCRIPT="make-cbmf-sub-eigenforms.mag"      ;;
    *) echo "bomb.sh: unknown step '$STEP'" >&2; exit 1 ;;
esac

mkdir -p "$LOG_DIR"
# Workers use relative paths like AttachSpec("../hecke.spec") inside the .mag
# scripts; cd into MAKE_DIR so those resolve consistently regardless of where
# bomb.sh itself was invoked from.
cd "$MAKE_DIR"
echo "=== bomb.sh — $(date '+%Y-%m-%d %H:%M:%S') ===" >> "$MAIN_LOG"
echo "    step=$STEP  dim=$DIM  bound=${BOUND:-n/a}  procs=$PROCS  workers-per-order=$WORKERS_PER_ORDER" >> "$MAIN_LOG"

# Only ranks/subs-ranks/cbmf-* support per-order worker stride.
case "$STEP" in
    ranks|subs-ranks|cbmf-gamma0|cbmf-sub) : ;;
    *) WORKERS_PER_ORDER=1 ;;
esac

# ---------------------------------------------------------------------------
# Enumerate orders for this dim.
#
# For most steps: read DATA/sl2/ files, extract labels from field 7 (since the
# step consumes already-computed Clifford-Bianchi groups).
#
# For sl2 itself: read DATA/orders/ files instead — those are the INPUT to
# make-sl2. The label is field 8 (orders schema); files representing the same
# order via short and long filename are deduplicated.
# ---------------------------------------------------------------------------
orders=()
if [[ "$STEP" == "sl2" ]]; then
    SRC_DIR="$DATA_DIR/orders"
    LABEL_FIELD=8
else
    SRC_DIR="$DATA_DIR/sl2"
    LABEL_FIELD=7
fi

# Gather all candidate labels, then dedupe via sort -u (bash 3.2 compatible —
# we cannot use `declare -A` since macOS dev shells still ship bash 3.2).
# Multiple filenames can encode the same canonical label (e.g. "3.1_1" and
# "3.1_1.m64.1.2.1.4.2.1.1" in DATA/orders/), which would launch redundant
# workers without dedupe.
if [[ -d "$SRC_DIR" ]]; then
    raw_labels=$(
        for f in "$SRC_DIR"/*; do
            [[ -f "$f" ]] || continue
            base=$(basename "$f")
            [[ "$base" == progress-* ]] && continue
            # Read every line (sl2 files may legitimately contain multiple
            # entries; orders files have one per file).
            while IFS= read -r line; do
                [[ -z "$line" ]] && continue
                echo "$line" | cut -d'|' -f"$LABEL_FIELD"
            done < "$f"
        done | sort -u
    )
    while IFS= read -r lbl; do
        [[ -z "$lbl" ]] && continue
        lbl_dim=$(echo "$lbl" | cut -d'.' -f1)
        if [[ "$DIM" == "5" ]]; then
            if [[ "$lbl_dim" =~ ^[0-9]+$ ]] && [[ "$lbl_dim" -ge 5 ]]; then
                orders+=("$lbl")
            fi
        else
            if [[ "$lbl_dim" == "$DIM" ]]; then
                orders+=("$lbl")
            fi
        fi
    done <<< "$raw_labels"
fi

if [[ ${#orders[@]} -eq 0 ]]; then
    echo "bomb.sh: no orders found for dim=$DIM — exiting." >> "$MAIN_LOG"
    printf "SUMMARY dim=%s written=0 skipped=0\n" "$DIM" >> "$MAIN_LOG"
    echo "All done." >> "$MAIN_LOG"
    exit 0
fi

echo "    orders(${#orders[@]}): ${orders[*]}" >> "$MAIN_LOG"

# ---------------------------------------------------------------------------
# Worker pool: dispatch up to PROCS concurrent Magma jobs.
# With WORKERS_PER_ORDER > 1, each order gets W workers (stride-interleaved).
# ---------------------------------------------------------------------------
running=0
declare -a child_pids=()
declare -a child_exit_files=()
declare -a child_orders_arr=()
declare -a child_wids_arr=()
declare -a all_per_logs=()

for order in "${orders[@]}"; do
    safe_order="${order//\//_}"   # sanitise for filenames

    if [[ -n "$BOUND" ]]; then
        base_env="MAGMA_DIM=$DIM MAGMA_BOUND=$BOUND MAGMA_ORDER=$order"
    else
        base_env="MAGMA_DIM=$DIM MAGMA_ORDER=$order"
    fi

    for (( wid=0; wid < WORKERS_PER_ORDER; wid++ )); do
        if [[ "$WORKERS_PER_ORDER" -gt 1 ]]; then
            per_log="$LOG_DIR/make-${STEP}-${DIM}-${safe_order}-w${wid}.log"
            env_args="$base_env MAGMA_WORKER_IDX=$wid MAGMA_NUM_WORKERS=$WORKERS_PER_ORDER"
        else
            per_log="$LOG_DIR/make-${STEP}-${DIM}-${safe_order}.log"
            env_args="$base_env"
        fi
        exit_file="${per_log%.log}.exit"
        all_per_logs+=("$per_log")

        # Wrap in a subshell so the real exit code is captured to a file.
        # The subshell always exits 0 (printf succeeds), keeping wait -n's
        # slot-accounting logic clean regardless of worker outcome.
        # shellcheck disable=SC2086
        ( env $env_args magma -b "$MAKE_DIR/$SCRIPT" >> "$per_log" 2>&1; printf '%d\n' $? > "$exit_file" ) &
        child_pids+=($!)
        child_exit_files+=("$exit_file")
        child_orders_arr+=("$order")
        child_wids_arr+=("$wid")
        ((running++)) || true

        # If at capacity, wait for one child to finish before dispatching next.
        if [[ $running -ge $PROCS ]]; then
            wait -n 2>/dev/null || true
            ((running--)) || true
        fi
    done
done

# Drain remaining workers.
wait

# ---------------------------------------------------------------------------
# Collect per-worker exit codes → WORKER lines in main log.
# ---------------------------------------------------------------------------
any_worker_failed=0
for i in "${!child_pids[@]}"; do
    ec=$(cat "${child_exit_files[$i]}" 2>/dev/null || echo "missing")
    printf "WORKER order=%s wid=%s exit=%s\n" \
        "${child_orders_arr[$i]}" "${child_wids_arr[$i]}" "$ec" >> "$MAIN_LOG"
    [[ "$ec" == "0" ]] || any_worker_failed=1
done

# ---------------------------------------------------------------------------
# Aggregate SUMMARY lines from all per-order (per-worker) logs → main log.
# ---------------------------------------------------------------------------
total_written=0
total_skipped=0
for per_log in "${all_per_logs[@]}"; do
    [[ -f "$per_log" ]] || continue
    w=$(grep "^SUMMARY " "$per_log" 2>/dev/null | grep -o "written=[0-9]*" | cut -d= -f2 | paste -sd+ | bc 2>/dev/null || echo 0)
    s=$(grep "^SUMMARY " "$per_log" 2>/dev/null | grep -o "skipped=[0-9]*" | cut -d= -f2 | paste -sd+ | bc 2>/dev/null || echo 0)
    total_written=$(( total_written + ${w:-0} ))
    total_skipped=$(( total_skipped + ${s:-0} ))
done

printf "SUMMARY dim=%s written=%s skipped=%s\n" \
    "$DIM" "$total_written" "$total_skipped" >> "$MAIN_LOG"
echo "All done." >> "$MAIN_LOG"

if [[ $any_worker_failed -ne 0 ]]; then
    echo "bomb.sh: one or more workers exited non-zero — check WORKER lines in $MAIN_LOG" >&2
    exit 1
fi
