#!/usr/bin/env bash
set -u
#
# run-disposition.sh -- READ-ONLY hecke#335 cleaning-disposition sweep.
#
# Runs diag-disposition-one.mag once per target (SERIAL: one Magma process at a
# time -- respects the one-heavy-Magma-job-at-a-time rule). Each target gets an
# external wall-clock cap; a target still running at the cap is killed and
# routed by dimension (dim 2 -> RECOMPUTE_IQ, dim >=3 -> DEFER_QUATERNIONIC),
# mirroring what the solver-timeout route would have produced.
#
# NO DATA MUTATION: the worker calls only certify + repair_gamma0_generators(detect_only).
#
# Run from magma/make/one-offs/:
#   TARGETS=logs/gamma0-recover-diag-targets-27.txt SOLVER_TIMEB=660 CAP=780 \
#     bash run-disposition.sh
#
# Env:
#   TARGETS       targets file (2-token "order item" or 4-token "idx prior order item")
#   SOLVER_TIMEB  Phase-B CPU cap passed to the solver (default 660)
#   CAP           external wall-clock cap seconds per target (default SOLVER_TIMEB+120)
#   LABEL_TAG     short tag for output filenames (default basename of TARGETS)

TARGETS="${TARGETS:?set TARGETS to a targets file}"
SOLVER_TIMEB="${SOLVER_TIMEB:-660}"
CAP="${CAP:-$((SOLVER_TIMEB + 120))}"
STAMP="$(date +%Y%m%d-%H%M%S)"
TAG="${LABEL_TAG:-$(basename "$TARGETS" .txt)}"
RESULT_LOG="logs/disposition-${TAG}-${STAMP}.log"
STDOUT_DIR="logs/disposition-${TAG}-stdout-${STAMP}"
WORKER="diag-disposition-one.mag"

mkdir -p logs "$STDOUT_DIR"
: > "$RESULT_LOG"

# Build the (order,label,dim) arrays, skipping # and blank lines, accepting
# both 2-token and 4-token formats.
orders=(); labels=(); dims=()
while IFS= read -r line; do
    [[ -z "${line//[[:space:]]/}" ]] && continue
    set -- $line
    [[ "${1:0:1}" == "#" ]] && continue
    if [[ $# -eq 2 ]]; then order="$1"; label="$2"
    elif [[ $# -eq 4 ]]; then order="$3"; label="$4"
    else echo "Malformed target line: $line" >&2; exit 1; fi
    orders+=("$order"); labels+=("$label")
    dims+=("${order%%.*}")
done < "$TARGETS"

total="${#labels[@]}"
{
    echo "RUN_START stamp=${STAMP} targets=${TARGETS} total=${total} solver_timeb=${SOLVER_TIMEB} cap=${CAP}"
    echo "RESULT_LOG ${RESULT_LOG}"
    echo "STDOUT_DIR ${STDOUT_DIR}"
} | tee -a "$RESULT_LOG"

for ((idx = 1; idx <= total; idx++)); do
    order="${orders[$((idx - 1))]}"
    label="${labels[$((idx - 1))]}"
    dim="${dims[$((idx - 1))]}"
    stdout_path="${STDOUT_DIR}/target-${idx}.out"

    echo "WRAPPER_START index=${idx} dim=${dim} order=${order} label=${label}" | tee -a "$RESULT_LOG"

    TARGETS="$TARGETS" RESULT_LOG="$RESULT_LOG" TARGET_INDEX="$idx" \
        SOLVER_TIMEB="$SOLVER_TIMEB" \
        magma "$WORKER" > "$stdout_path" 2>&1 &
    pid=$!

    elapsed=0; timed_out=0
    while kill -0 "$pid" 2>/dev/null; do
        if [[ "$elapsed" -ge "$CAP" ]]; then
            timed_out=1
            kill "$pid" 2>/dev/null || true
            sleep 2
            kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null || true
            break
        fi
        sleep 2
        elapsed=$((elapsed + 2))
    done
    wait "$pid" 2>/dev/null || true

    if [[ "$timed_out" -eq 1 ]]; then
        if [[ "$dim" -eq 2 ]]; then route="RECOMPUTE_IQ"; else route="DEFER_QUATERNIONIC"; fi
        line="DISPO|${idx}|${dim}|${order}|${label}|false|killed|na|na|${CAP}|${route}"
        echo "$line" | tee -a "$RESULT_LOG"
        echo "  KILLED after ${CAP}s -> routed ${route}" | tee -a "$RESULT_LOG"
    fi
done

echo "RUN_DONE stamp=${STAMP}" | tee -a "$RESULT_LOG"

# ---- summary: one count per route ----
echo "" | tee -a "$RESULT_LOG"
echo "=== DISPOSITION SUMMARY (${TAG}) ===" | tee -a "$RESULT_LOG"
awk -F'|' '
    /^DISPO\|/ { r=$NF; c[r]++; tot++ }
    END {
        printf("total=%d\n", tot)
        for (k in c) printf("  %-22s %d\n", k, c[k])
    }
' "$RESULT_LOG" | tee -a "$RESULT_LOG"
echo "DISPOSITION_COMPLETE ${TAG} ${RESULT_LOG}" | tee -a "$RESULT_LOG"
