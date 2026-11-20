#!/bin/bash
# benchmark-gh232-workers-per-order.sh — A/B wall-clock benchmark for the
# bomb.sh --workers-per-order flag (GH #232 per-order stride parallelism).
#
# Compares W workers per order (stride-interleaved entries, MAGMA_WORKER_IDX /
# MAGMA_NUM_WORKERS) against the W=1 baseline on a fixed, seeded panel of
# gamma0 entries. Every run starts from an identical seed state so runs are
# directly comparable: do_over=true in make-gamma0-ranks.mag recomputes every
# entry, and re-seeding the CBMF eigenform dir makes the inline CBMF trigger
# fire (or skip) identically in every run.
#
# Expected layout under --base (see the report in latex/scratch/ for setup):
#   $BASE/hecke/                          clone of the repo (crunch layout)
#   $BASE/hecke/magma/DATA/{orders,sl2}/  files for the panel orders only
#   $BASE/seed/gamma0/<order>/            panel gamma0 entry files (the work)
#   $BASE/seed/cbmf_gamma0_eigenforms/<order>/  pre-existing eigenforms
#   $BASE/logs/                           per-run logs + results.csv
#
# Usage:
#   bash benchmark-gh232-workers-per-order.sh --base ~/bench-gh232 \
#        [--runs "2:1 2:2 2:1 2:2"] [--cap 3600]
#
# Each run spec is DIM:W (dim as in bomb.sh --dim; W = workers per order).
# Runs execute sequentially in the given order — interleave configs (ABAB)
# so background-load drift hits both configs symmetrically.

set -euo pipefail

BASE=""; RUNS="3:1 3:2 3:1 3:2 2:1 2:2 2:1 2:2"; CAP=3600; REP_OFFSET=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --base)       BASE="$2";       shift 2 ;;
        --runs)       RUNS="$2";       shift 2 ;;
        --cap)        CAP="$2";        shift 2 ;;
        --rep-offset) REP_OFFSET="$2"; shift 2 ;;  # continue rep numbering across invocations
        *) echo "unknown flag $1" >&2; exit 1 ;;
    esac
done
[[ -n "$BASE" ]] || { echo "missing --base" >&2; exit 1; }

HECKE="$BASE/hecke"
D="$HECKE/magma/DATA"
CSV="$BASE/logs/results.csv"
mkdir -p "$BASE/logs"

# Guard the shared server: a runaway Magma worker dies at 30 GB VM rather
# than eating the production headroom (worker RSS on this panel is ~1-6 GB).
ulimit -v 31457280

[[ -f "$CSV" ]] || echo "run_id,dim,workers,rep,status,wall_s,load1_before,load1_after,entries_computed,cbmf_written,outhash" > "$CSV"

declare -A REP_COUNT

for spec in $RUNS; do
    DIM="${spec%%:*}"; W="${spec##*:}"
    key="$DIM:$W"
    REP_COUNT[$key]=$(( ${REP_COUNT[$key]:-0} + 1 ))
    rep=$(( REP_COUNT[$key] + REP_OFFSET ))
    run_id="d${DIM}-w${W}-r${rep}"

    # Reset to seed state: gamma0 panel files + eigenform files + alert log.
    rsync -a --delete "$BASE/seed/gamma0/" "$D/gamma0/"
    rsync -a --delete "$BASE/seed/cbmf_gamma0_eigenforms/" "$D/cbmf_gamma0_eigenforms/"
    rm -f "$HECKE/magma/ALERT.log"

    LOG_DIR="$BASE/logs/$run_id"
    rm -rf "$LOG_DIR"; mkdir -p "$LOG_DIR"
    MAIN_LOG="$LOG_DIR/main.log"

    load_before=$(cut -d' ' -f1 /proc/loadavg)
    t0=$(date +%s)
    status=ok
    timeout --signal=TERM "$CAP" \
        bash "$HECKE/magma/scripts/bomb.sh" \
            --step ranks --dim "$DIM" \
            --procs "$W" --workers-per-order "$W" \
            --make-dir "$HECKE/magma/make/crunch" \
            --data-dir "$D" \
            --log-dir "$LOG_DIR" \
            --main-log "$MAIN_LOG" \
        || status="timeout_or_error"
    t1=$(date +%s)
    load_after=$(cut -d' ' -f1 /proc/loadavg)
    wall=$(( t1 - t0 ))

    # make-gamma0-ranks prints one "  Computing: <label>" per non-skipped
    # entry and the CBMF trigger prints "    cbmf: wrote ..." per firing.
    computed=$(cat "$LOG_DIR"/make-ranks-*.log 2>/dev/null | grep -c '^  Computing:' || true)
    cbmf=$(cat "$LOG_DIR"/make-ranks-*.log 2>/dev/null | grep -c '^    cbmf: wrote' || true)

    # Output-state hash: identical hash across runs of the same dim proves the
    # stride split covered exactly the same entries with identical results.
    outhash=$(find "$D/gamma0" "$D/cbmf_gamma0_eigenforms" -type f | sort | xargs cat 2>/dev/null | sha256sum | cut -c1-12)

    echo "$run_id,$DIM,$W,$rep,$status,$wall,$load_before,$load_after,$computed,$cbmf,$outhash" >> "$CSV"
    echo "[$(date '+%H:%M:%S')] $run_id  status=$status  wall=${wall}s  computed=$computed cbmf=$cbmf load=$load_before->$load_after hash=$outhash"
done

echo
column -t -s, "$CSV"
