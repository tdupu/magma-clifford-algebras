#!/usr/bin/env bash
set -u

# Bounded local-only hecke#335 repair trial.
# Run from magma/make/one-offs:
#   bash run-repair-gamma0-generators-sample.sh

TARGETS="${TARGETS:-logs/gamma0-repair-sample-100.txt}"
TIME_CAP_SECONDS="${TIME_CAP_SECONDS:-120}"
STAMP="$(date +%Y%m%d-%H%M%S)"
RESULT_LOG="${RESULT_LOG:-logs/make-repair-gamma0-generators-sample-results-${STAMP}.log}"
STDOUT_DIR="${STDOUT_DIR:-logs/make-repair-gamma0-generators-sample-stdout-${STAMP}}"
WORKER="${WORKER:-make-repair-gamma0-generators-sample-one.mag}"

mkdir -p logs "$STDOUT_DIR"
: > "$RESULT_LOG"

orders=()
labels=()
while IFS= read -r line; do
    [[ -z "${line//[[:space:]]/}" ]] && continue
    set -- $line
    [[ "${1:0:1}" == "#" ]] && continue
    if [[ $# -ne 2 ]]; then
        echo "Malformed target line: $line" >&2
        exit 1
    fi
    orders+=("$1")
    labels+=("$2")
done < "$TARGETS"

total="${#labels[@]}"
if [[ "$total" -ne 100 ]]; then
    echo "Expected exactly 100 targets; got $total" >&2
    exit 1
fi

{
    echo "RUN_START stamp=${STAMP} targets=${TARGETS} total=${total} time_cap_seconds=${TIME_CAP_SECONDS}"
    echo "RESULT_LOG ${RESULT_LOG}"
    echo "STDOUT_DIR ${STDOUT_DIR}"
} | tee -a "$RESULT_LOG"

for ((idx = 1; idx <= total; idx++)); do
    order="${orders[$((idx - 1))]}"
    label="${labels[$((idx - 1))]}"
    stdout_path="${STDOUT_DIR}/target-${idx}.out"

    echo "WRAPPER_START index=${idx} order=${order} label=${label}" | tee -a "$RESULT_LOG"

    TARGETS="$TARGETS" RESULT_LOG="$RESULT_LOG" TARGET_INDEX="$idx" \
        magma "$WORKER" > "$stdout_path" 2>&1 &
    pid=$!

    elapsed=0
    timed_out=0
    while kill -0 "$pid" 2>/dev/null; do
        if [[ "$elapsed" -ge "$TIME_CAP_SECONDS" ]]; then
            timed_out=1
            kill "$pid" 2>/dev/null || true
            sleep 2
            if kill -0 "$pid" 2>/dev/null; then
                kill -9 "$pid" 2>/dev/null || true
            fi
            break
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done

    wait "$pid" 2>/dev/null || true

    if [[ "$timed_out" -eq 1 ]]; then
        echo "TIMEOUT index=${idx} order=${order} label=${label} seconds=${TIME_CAP_SECONDS}" | tee -a "$RESULT_LOG"
    fi
done

echo "RUN_DONE stamp=${STAMP}" | tee -a "$RESULT_LOG"
awk '
    /^(REPAIRED|ALREADY_CLEAN|POSTCHECK_FAILED|EXCEPTION|TIMEOUT) / { c[$1]++ }
    END {
        printf("SUMMARY repaired=%d already_clean=%d postcheck_failed=%d exceptions=%d timeout=%d\n",
               c["REPAIRED"], c["ALREADY_CLEAN"], c["POSTCHECK_FAILED"], c["EXCEPTION"], c["TIMEOUT"])
    }
' "$RESULT_LOG" | tee -a "$RESULT_LOG"
