#!/bin/bash
# run-he-8d8-commutativity-sweep.sh
#
# Driver for the he-8d8 T_p commutativity sweep.
# Runs all 5 items sequentially, logging each to a timestamped file.
#
# Baseline (he-9x3): test-T7-disc-prime-commutativity.mag (Q(sqrt(-7)), level=12, p=7)
# Item 1: Q(i),        level=11, disc-prime=2   [different field, different p]
# Item 2: Q(sqrt(-3)), level=10, disc-prime=3   [different field, different p]
# Item 3: Q(sqrt(-7)), level=13, disc-prime=7   [same field, different level]
# Item 4: Q(sqrt(-11)),level=10, disc-prime=11  [different field, different p]
# Item 5: Hurwitz d=3, level=11, disc-prime=2   [non-Bianchi Clifford order]
#
# Run from magma/test/:
#   bash run-he-8d8-commutativity-sweep.sh
# Or individual items:
#   magma test-tp-commutativity-qi-level11.mag
#   magma test-tp-commutativity-q3-level10.mag
#   magma test-tp-commutativity-q7-level13.mag
#   magma test-tp-commutativity-q11-level10.mag
#   magma test-tp-commutativity-hurwitz-level11.mag

set -euo pipefail

TIMESTAMP=$(date +%Y%m%d-%H%M%S)
LOGDIR="logs"
mkdir -p "$LOGDIR"

SCRIPTS=(
    "../test/test-tp-commutativity-qi-level11.mag"
    "../test/test-tp-commutativity-q3-level10.mag"
    "test-tp-commutativity-q7-level13.mag"
    "test-tp-commutativity-q11-level10.mag"
    "test-tp-commutativity-hurwitz-level11.mag"
)

LABELS=(
    "qi-level11      (Q(i), p=2)"
    "q3-level10      (Q(sqrt(-3)), p=3)"
    "q7-level13      (Q(sqrt(-7)), p=7)"
    "q11-level10     (Q(sqrt(-11)), p=11)"
    "hurwitz-level11 (Hurwitz d=3, p=2)"
)

SUMMARY="$LOGDIR/he-8d8-sweep-summary-${TIMESTAMP}.txt"
printf "he-8d8 T_p commutativity sweep — %s\n\n" "$(date)" > "$SUMMARY"

for i in "${!SCRIPTS[@]}"; do
    script="${SCRIPTS[$i]}"
    label="${LABELS[$i]}"
    logfile="$LOGDIR/he-8d8-item$((i+1))-${TIMESTAMP}.log"

    printf "=== Item %d: %s ===\n" "$((i+1))" "$label"
    printf "    log: %s\n" "$logfile"

    start_wall=$(date +%s)
    if magma "$script" > "$logfile" 2>&1; then
        status=OK
    else
        status=FAIL
    fi
    end_wall=$(date +%s)
    elapsed=$((end_wall - start_wall))

    # Extract RESULT line from log
    result_line=$(grep "^RESULT:" "$logfile" 2>/dev/null | head -1 || echo "(no RESULT line)")
    verdict=$(grep -E "NEW criterion confirmed|OLD criterion|SKIP|counter-example" "$logfile" 2>/dev/null | head -1 || echo "(no verdict)")

    printf "    status=%s  wall=%ds\n" "$status" "$elapsed"
    printf "    %s\n\n" "$result_line"

    {
        printf "Item %d: %s\n" "$((i+1))" "$label"
        printf "  Script:  %s\n" "$script"
        printf "  Status:  %s  (wall=%ds)\n" "$status" "$elapsed"
        printf "  Result:  %s\n" "$result_line"
        printf "  Verdict: %s\n\n" "$verdict"
    } >> "$SUMMARY"
done

printf "Summary written to: %s\n" "$SUMMARY"
cat "$SUMMARY"
