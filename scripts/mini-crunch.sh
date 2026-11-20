#!/bin/bash
# mini-crunch.sh — pipeline job launcher.
#
# Checks logs and running processes; starts any job that is not RUNNING or DONE.
# Bounds are read from make-config.conf at launch time and never modified here.
# Advancing bounds is done manually (edit make-config.conf, commit, push, re-run).
# All DONE jobs stay DONE. To restart after advancing a bound, truncate the log.
#
# Usage:
#   bash mini-crunch.sh            # start needed jobs (sequential per script)
#   bash mini-crunch.sh --dry-run  # show what would be done, no action
#   bash mini-crunch.sh --procs 60 # worker pool: 60 Magma processes total,
#                                  # distributed uniformly across active scripts
#
# Path layout (all relative to this script's location in magma/scripts/):
#   MAKE_DIR  = ../make/crunch/    (crunch-system magma scripts)
#   CONF_FILE = ../make/make-config.conf  (shared bounds config, at make/ root)
#   DATA_DIR  = ../DATA/           (generated data)
#   LOG_DIR   = ../../logs/        (repo-root/logs/)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAKE_ROOT="$(cd "$SCRIPT_DIR/../make" && pwd)"
MAKE_DIR="$MAKE_ROOT/crunch"
DATA_DIR="$(cd "$SCRIPT_DIR/.." && pwd)/DATA"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
LOG_DIR="$REPO_DIR/logs"
BOMB_SH="$SCRIPT_DIR/bomb.sh"
mkdir -p "$LOG_DIR"

CONF_FILE="$MAKE_ROOT/make-config.conf"

DRY_RUN=0
PROCS=0
# --disable-step <name>: skip the named KNOWN_NAMES row in Phase 2 (slot budget)
# AND Phase 3 (launch). Used by the #256 deploy ceremony: the coordinator
# disables the make-* job that the tier is about to take over, runs the current
# bomb.sh tree to natural completion, then flips TIER_*=true. Names match
# KNOWN_NAMES entries exactly (e.g. "make-gamma0-prime-power-2").
DISABLED_STEPS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)      DRY_RUN=1;    shift ;;
        --procs)        PROCS="$2";   shift 2 ;;
        --log-dir)      LOG_DIR="$2"; shift 2 ;;
        --make-dir)     MAKE_DIR="$2"; MAKE_ROOT="$(dirname "$MAKE_DIR")"; CONF_FILE="$MAKE_ROOT/make-config.conf"; shift 2 ;;
        --disable-step) DISABLED_STEPS+=("$2"); shift 2 ;;
        *) echo "Unknown flag: $1"; exit 1 ;;
    esac
done

# Returns 0 iff the given KNOWN_NAMES entry is in DISABLED_STEPS.
is_disabled() {
    local name="$1" d
    for d in "${DISABLED_STEPS[@]:-}"; do
        [[ "$d" == "$name" ]] && return 0
    done
    return 1
}

# ---------------------------------------------------------------------------
# Config helpers
# ---------------------------------------------------------------------------

conf_get() { grep "^${1}=" "$CONF_FILE" 2>/dev/null | cut -d= -f2 | head -1; }

# Return the make-config.conf key for a given step and dim.
# Returns "" for steps that have no bound (RANKS, SUBS_RANKS).
bound_key() {
    local step="$1" dim="$2"
    case "$step" in
        SUBS)        [ "$dim" -le 4 ] && echo "MAX_INDEX_${dim}" || echo "MAX_INDEX" ;;
        PRIME_POWER) [ "$dim" -le 4 ] && echo "PRIME_POWER_D_${dim}" || echo "PRIME_POWER_D" ;;
        COMPOSITE)   [ "$dim" -le 4 ] && echo "COMPOSITE_D_${dim}" || echo "COMPOSITE_D" ;;
        RANKS|SUBS_RANKS|SL2|CBMF_GAMMA0|CBMF_SUB) echo "" ;;  # no bound parameter
    esac
}

# Defaults when a key is missing from config.
bound_default() {
    local step="$1" dim="$2"
    case "$step" in
        PRIME_POWER) [ "$dim" -le 4 ] && echo 2 || echo 5 ;;
        COMPOSITE)   [ "$dim" -le 4 ] && echo 4 || echo 6 ;;
        SUBS)        [ "$dim" -le 4 ] && echo 3 || echo 3 ;;
        RANKS|SUBS_RANKS|SL2|CBMF_GAMMA0|CBMF_SUB) echo "" ;;
    esac
}

# bomb.sh --step argument for a KNOWN_STEPS value.
step_to_bomb() {
    case "$1" in
        PRIME_POWER) echo "prime-power" ;;
        COMPOSITE)   echo "composite"   ;;
        SUBS)        echo "subs"        ;;
        RANKS)       echo "ranks"       ;;
        SUBS_RANKS)  echo "subs-ranks"  ;;
        SL2)         echo "sl2"         ;;
        CBMF_GAMMA0) echo "cbmf-gamma0" ;;
        CBMF_SUB)    echo "cbmf-sub"    ;;
    esac
}

# ---------------------------------------------------------------------------
# Job table
# Parallel arrays (bash 3.2 compatible).
# KNOWN_DIMS: empty = fixed job (no env vars, never parallelized with bomb.sh).
#             "2"/"3"/"4"/"5" = dimension-aware.
# KNOWN_STEPS: SL2 | RANKS | SUBS_RANKS | CBMF_GAMMA0 | CBMF_SUB | ""
# (PRIME_POWER, SUBS, COMPOSITE all removed when those tiers moved to dispatch.sh per #256)
# ---------------------------------------------------------------------------

KNOWN_NAMES=(
    "make-orders-search-dim2"
    "make-orders-search-dim3"
    "make-sl2-2"
    "make-sl2-3"
    "make-sl2-4"
    "make-gamma0-ranks-2"
    "make-gamma0-ranks-3"
    "make-subs-ranks-2"
    "make-subs-ranks-3"
    "make-cbmf-gamma0-eigenforms-2"
    "make-cbmf-gamma0-eigenforms-3"
    "make-cbmf-sub-eigenforms-2"
    "make-cbmf-sub-eigenforms-3"
)
KNOWN_FILES=(
    "make-orders-search-dim2.mag"
    "make-orders-search-dim3.mag"
    "make-sl2.mag"
    "make-sl2.mag"
    "make-sl2.mag"
    "make-gamma0-ranks.mag"
    "make-gamma0-ranks.mag"
    "make-subs-ranks.mag"
    "make-subs-ranks.mag"
    "make-cbmf-gamma0-eigenforms.mag"
    "make-cbmf-gamma0-eigenforms.mag"
    "make-cbmf-sub-eigenforms.mag"
    "make-cbmf-sub-eigenforms.mag"
)
KNOWN_DIMS=(
    ""  ""
    "2" "3" "4"
    "2" "3"
    "2" "3"
    "2" "3"
    "2" "3"
)
KNOWN_STEPS=(
    ""  ""
    "SL2" "SL2" "SL2"
    "RANKS"     "RANKS"
    "SUBS_RANKS" "SUBS_RANKS"
    "CBMF_GAMMA0" "CBMF_GAMMA0"
    "CBMF_SUB"    "CBMF_SUB"
)

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

echo "=== mini-crunch.sh — $(date '+%Y-%m-%d %H:%M:%S') ==="
echo "  make:  $MAKE_DIR  (conf: $CONF_FILE)"
echo "  data:  $DATA_DIR"
echo "  logs:  $LOG_DIR"
echo "  conf:  $CONF_FILE"
echo "  procs: $PROCS"
[[ ${#DISABLED_STEPS[@]:-0} -gt 0 ]] && echo "  disabled steps (${#DISABLED_STEPS[@]}): ${DISABLED_STEPS[*]}"
[[ $DRY_RUN -eq 1 ]] && echo "  mode:  DRY RUN"
echo ""

# Magma process list for fixed-job dead detection.
RUNNING_PROCS=$(pgrep -u "$USER" -a magma 2>/dev/null || true)

cd "$MAKE_DIR"

# ---------------------------------------------------------------------------
# Phase 1: Determine status of every job.
# ---------------------------------------------------------------------------
declare -a JOB_STATUS=()
for i in "${!KNOWN_NAMES[@]}"; do
    name="${KNOWN_NAMES[$i]}"
    dim="${KNOWN_DIMS[$i]}"
    step="${KNOWN_STEPS[$i]}"
    log="$LOG_DIR/${name}.log"
    pid_file="$LOG_DIR/${name}.pid"

    status="MISSING"
    if [[ -f "$log" ]]; then
        last3=$(tail -3 "$log" 2>/dev/null || echo "")
        status="RUNNING"
        echo "$last3" | grep -qE "^All done\."                              && status="DONE"
        echo "$last3" | grep -qE "Segmentation fault|Runtime error|Fatal"   && status="ERROR"
    fi

    if [[ "$status" == "RUNNING" ]]; then
        if [[ -n "$dim" ]]; then
            if [[ -f "$pid_file" ]]; then
                pid=$(cat "$pid_file")
                if ! kill -0 "$pid" 2>/dev/null; then status="DEAD"; fi
            else
                status="DEAD"
            fi
        else
            if ! echo "$RUNNING_PROCS" | grep -q "$name"; then status="DEAD"; fi
        fi
    fi

    # When a dim-aware top-level job is DONE, scan per-order sub-bomb logs.
    # bomb.sh writes "All done." to the main log after `wait` drains all
    # workers — even workers that crashed. Two complementary checks catch
    # broken per-order logs: explicit crash keywords (covers processes that
    # print a traceback) and missing SUMMARY line (covers silent kills such
    # as OOM or SIGKILL that leave no traceback).  Either condition →
    # downgrade to PARTIAL so Phase 3 re-dispatches bomb.sh. Re-dispatch is
    # safe: make scripts have skip-if-exists guards, so completed orders emit
    # written=0 and are skipped quickly.
    if [[ "$status" == "DONE" && -n "$dim" && -n "$step" ]]; then
        bomb_step=$(step_to_bomb "$step")
        for per_log in "$LOG_DIR/make-${bomb_step}-${dim}-"*.log; do
            [[ -f "$per_log" ]] || continue
            if tail -3 "$per_log" 2>/dev/null | grep -qE "Segmentation fault|Runtime error|Fatal"; then
                status="PARTIAL"; break
            fi
            if ! grep -q "^SUMMARY " "$per_log" 2>/dev/null; then
                status="PARTIAL"; break
            fi
        done
        # Also check WORKER exit lines written by bomb.sh to the main log —
        # catches silent kills (e.g. OOM/SIGKILL, exit=137) that leave no
        # crash keyword in the per-order log.
        if [[ "$status" == "DONE" ]] && grep -qE "^WORKER .* exit=[^0]" "$log" 2>/dev/null; then
            status="PARTIAL"
        fi
    fi

    JOB_STATUS+=("$status")
done

# ---------------------------------------------------------------------------
# Phase 2: Compute per-slot worker budget.
# Count dim-aware jobs that need launching (MISSING / DEAD / ERROR).
# ---------------------------------------------------------------------------
K=0
for i in "${!KNOWN_NAMES[@]}"; do
    name="${KNOWN_NAMES[$i]}"
    dim="${KNOWN_DIMS[$i]}"
    status="${JOB_STATUS[$i]}"
    is_disabled "$name" && continue
    if [[ -n "$dim" && "$status" != "RUNNING" && "$status" != "DONE" ]]; then
        K=$((K + 1))
    fi
done

PER_SLOT=0
if [[ $PROCS -gt 0 && $K -gt 0 ]]; then
    PER_SLOT=$(( (PROCS + K - 1) / K ))   # ceiling division
fi

[[ $PROCS -gt 0 ]] && echo "  active_slots=$K  per_slot=$PER_SLOT"
echo ""

# ---------------------------------------------------------------------------
# Phase 3: Launch.
# ---------------------------------------------------------------------------
STARTED=0
SKIPPED=0

for i in "${!KNOWN_NAMES[@]}"; do
    name="${KNOWN_NAMES[$i]}"
    script="${KNOWN_FILES[$i]}"
    dim="${KNOWN_DIMS[$i]}"
    step="${KNOWN_STEPS[$i]}"
    log="$LOG_DIR/${name}.log"
    pid_file="$LOG_DIR/${name}.pid"
    status="${JOB_STATUS[$i]}"

    # --disable-step: print the status but do not (re)launch. Any currently
    # running bomb.sh tree drains naturally; no new spawn replaces it.
    if is_disabled "$name"; then
        printf "  %-48s %-8s [disabled — drain only]\n" "$name" "$status"
        SKIPPED=$((SKIPPED + 1))
        continue
    fi

    if [[ "$status" == "RUNNING" ]]; then
        printf "  %-48s %s\n" "$name" "RUNNING"
        SKIPPED=$((SKIPPED + 1))

    elif [[ "$status" == "DONE" ]]; then
        printf "  %-48s %s\n" "$name" "DONE"
        SKIPPED=$((SKIPPED + 1))

    elif [[ $DRY_RUN -eq 1 ]]; then
        if [[ -n "$dim" && $PER_SLOT -gt 0 ]]; then
            printf "  %-48s %-8s [would bomb: %s  (dim=%s per_slot=%s)]\n" \
                   "$name" "$status" "$script" "$dim" "$PER_SLOT"
        else
            printf "  %-48s %-8s [would start: %s]\n" "$name" "$status" "$script"
        fi

    else
        if [[ -n "$dim" ]]; then
            key=$(bound_key "$step" "$dim")
            if [[ -n "$key" ]]; then
                bound=$(conf_get "$key")
                bound=${bound:-$(bound_default "$step" "$dim")}
            else
                bound=""
            fi

            if [[ $PER_SLOT -gt 0 ]]; then
                # Worker pool via bomb.sh
                bomb_args=(
                    --step "$(step_to_bomb "$step")"
                    --dim  "$dim"
                    --procs "$PER_SLOT"
                    --make-dir "$MAKE_DIR"
                    --data-dir "$DATA_DIR"
                    --log-dir  "$LOG_DIR"
                    --main-log "$log"
                )
                [[ -n "$bound" ]] && bomb_args+=(--bound "$bound")
                printf "  %-48s %-8s → bomb.sh  (dim=%s per_slot=%s%s)\n" \
                       "$name" "$status" "$dim" "$PER_SLOT" \
                       "${bound:+  bound=$bound}"
                nohup bash "$BOMB_SH" "${bomb_args[@]}" </dev/null &
            else
                # Sequential: direct magma invocation (current behavior)
                if [[ -n "$bound" ]]; then
                    printf "  %-48s %-8s → %s  (dim=%s bound=%s)\n" \
                           "$name" "$status" "$script" "$dim" "$bound"
                    nohup env MAGMA_DIM="$dim" MAGMA_BOUND="$bound" \
                        magma "$script" >> "$log" 2>&1 </dev/null &
                else
                    printf "  %-48s %-8s → %s  (dim=%s)\n" \
                           "$name" "$status" "$script" "$dim"
                    nohup env MAGMA_DIM="$dim" \
                        magma "$script" >> "$log" 2>&1 </dev/null &
                fi
            fi
            echo "$!" > "$pid_file"
        else
            printf "  %-48s %-8s → %s\n" "$name" "$status" "$script"
            nohup magma "$script" >> "$log" 2>&1 </dev/null &
        fi
        printf "    PID=%s\n" "$!"
        STARTED=$((STARTED + 1))
    fi
done

echo ""
echo "started: $STARTED  ok/skipped: $SKIPPED"
