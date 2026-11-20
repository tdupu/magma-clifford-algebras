#!/bin/bash

# run-recompute-iq-timing.sh
#
# Wrapper to run IN-MEMORY recompute timing for 9 imaginary-quadratic Gamma0 records.
# Per-label wall budget: 1800s
# Safety: verifies DATA file mtimes unchanged before and after

set -e

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
HECKE_ROOT="/Users/tdupuy/repos/hecke"
LOG_DIR="$SCRIPT_DIR/logs"
SCRATCHPAD="/private/tmp/claude-501/-Users-tdupuy-repos-hecke/364e3d57-6b5e-41ed-ba98-0671d93634ee/scratchpad"

mkdir -p "$LOG_DIR"
mkdir -p "$SCRATCHPAD"

# Timestamp for log files
TIMESTAMP=$(date +%Y%m%d)
LOG_FILE="$LOG_DIR/recompute-iq-timing-$TIMESTAMP.log"
SUMMARY_FILE="$LOG_DIR/recompute-iq-timing-$TIMESTAMP.md"

# Record mtimes BEFORE
MTIMES_BEFORE="$SCRATCHPAD/mtimes-before.txt"
MTIMES_AFTER="$SCRATCHPAD/mtimes-after.txt"

# 9 test cases: order_label | gamma0_label
declare -a TESTS=(
  "2.1.m4.1.2.1.1.2.1.1|2.1.m4.1.2.1.1.2.1.1.36.1"
  "2.1.m4.1.2.1.1.2.1.1|2.1.m4.1.2.1.1.2.1.1.39.1"
  "2.2.m8.2.4.1.2.4.1.1|2.2.m8.2.4.1.2.4.1.1.12.1"
  "2.2.m8.2.4.1.2.4.1.1|2.2.m8.2.4.1.2.4.1.1.30.2"
  "2.3.m3.12.6.1.3.3.1.1|2.3.m3.12.6.1.3.3.1.1.44.1"
  "2.7.m7.28.14.1.7.7.1.1|2.7.m7.28.14.1.7.7.1.1.15.1"
  "2.7.m7.28.14.1.7.7.1.1|2.7.m7.28.14.1.7.7.1.1.24.3"
  "2.7.m7.28.14.1.7.7.1.1|2.7.m7.28.14.1.7.7.1.1.8.3"
  "2.7.m7.28.14.1.7.7.1.1|2.7.m7.28.14.1.7.7.1.1.16.10"
)

# Target DATA files to monitor
declare -a TARGET_FILES=(
  "$HECKE_ROOT/magma/DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.36.1"
  "$HECKE_ROOT/magma/DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.39.1"
  "$HECKE_ROOT/magma/DATA/gamma0/2.2.m8.2.4.1.2.4.1.1/2.2.m8.2.4.1.2.4.1.1.12.1"
  "$HECKE_ROOT/magma/DATA/gamma0/2.2.m8.2.4.1.2.4.1.1/2.2.m8.2.4.1.2.4.1.1.30.2"
  "$HECKE_ROOT/magma/DATA/gamma0/2.3.m3.12.6.1.3.3.1.1/2.3.m3.12.6.1.3.3.1.1.44.1"
  "$HECKE_ROOT/magma/DATA/gamma0/2.7.m7.28.14.1.7.7.1.1/2.7.m7.28.14.1.7.7.1.1.15.1"
  "$HECKE_ROOT/magma/DATA/gamma0/2.7.m7.28.14.1.7.7.1.1/2.7.m7.28.14.1.7.7.1.1.24.3"
  "$HECKE_ROOT/magma/DATA/gamma0/2.7.m7.28.14.1.7.7.1.1/2.7.m7.28.14.1.7.7.1.1.8.3"
  "$HECKE_ROOT/magma/DATA/gamma0/2.7.m7.28.14.1.7.7.1.1/2.7.m7.28.14.1.7.7.1.1.16.10"
)

echo "=== IN-MEMORY RECOMPUTE TIMING EXPERIMENT ===" | tee "$LOG_FILE"
echo "Timestamp: $(date)" | tee -a "$LOG_FILE"
echo "Per-label wall budget: 1800s" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

# Record mtimes BEFORE
echo "Recording DATA file mtimes BEFORE experiment..." | tee -a "$LOG_FILE"
> "$MTIMES_BEFORE"
for f in "${TARGET_FILES[@]}"; do
  if [ -f "$f" ]; then
    stat -f "%m" "$f" >> "$MTIMES_BEFORE"
    echo "  $f" | tee -a "$LOG_FILE"
  fi
done

# Run tests with background job timeout
echo "" | tee -a "$LOG_FILE"
echo "Running recompute timing tests..." | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

declare -a RESULTS

for test in "${TESTS[@]}"; do
  IFS='|' read -r label gamma0_label <<< "$test"

  echo "Testing: $label | $gamma0_label" | tee -a "$LOG_FILE"

  # Run in background with manual timeout handling
  export LABEL="$label"
  export GAMMA0_LABEL="$gamma0_label"
  export HECKE_ROOT="$HECKE_ROOT"

  resfile="$SCRATCHPAD/result-$label-$gamma0_label.txt"

  # Start Magma in background
  magma "$SCRIPT_DIR/recompute-iq-timing-one-label.mag" > "$resfile" 2>&1 &
  magma_pid=$!

  # Wait with timeout
  timeout_sec=1800
  elapsed=0
  poll_interval=5

  while kill -0 "$magma_pid" 2>/dev/null && [ "$elapsed" -lt "$timeout_sec" ]; do
    sleep $poll_interval
    elapsed=$((elapsed + poll_interval))
  done

  if kill -0 "$magma_pid" 2>/dev/null; then
    # Still running after timeout — kill it
    kill -9 "$magma_pid" 2>/dev/null || true
    # Check if the recompute itself finished (TIMING line present) before we killed
    timing_line=$(grep "^TIMING|" "$resfile" 2>/dev/null | head -1)
    if [ -n "$timing_line" ]; then
      IFS='|' read -r _ tlabel tgamma twall tng tnrels <<< "$timing_line"
      RESULTS+=("$tlabel|$tgamma|$twall|$tng|$tnrels|unknown|TIMEOUT_DURING_CLEANCHECK")
      echo "  Recompute done in ${twall}s (ng=$tng nrels=$tnrels) but clean-check exceeded budget" | tee -a "$LOG_FILE"
    else
      RESULTS+=("$label|$gamma0_label|TIMEOUT||||TIMEOUT")
      echo "  TIMEOUT after ${timeout_sec}s (recompute did not finish)" | tee -a "$LOG_FILE"
    fi
  else
    # Completed within timeout - extract the RESULT line (7 fields)
    result=$(grep -E "RECOMPUTED_CLEAN|RECOMPUTED_DIRTY|CLEAN_CHECK_FAILED|EXCEPTION" "$resfile" 2>/dev/null | grep -v "^TIMING" | head -1)
    if [ -z "$result" ]; then
      timing_line=$(grep "^TIMING|" "$resfile" 2>/dev/null | head -1)
      if [ -n "$timing_line" ]; then
        IFS='|' read -r _ tlabel tgamma twall tng tnrels <<< "$timing_line"
        result="$tlabel|$tgamma|$twall|$tng|$tnrels|unknown|NO_RESULT_LINE"
      else
        result="$label|$gamma0_label|ERROR|||||$(tail -3 "$resfile" | tr '\n' ' ')"
      fi
    fi
    RESULTS+=("$result")
    echo "  Result: $result" | tee -a "$LOG_FILE"
  fi

  # Keep raw output in the log, then remove temp file
  echo "  --- raw output ---" >> "$LOG_FILE"
  cat "$resfile" >> "$LOG_FILE" 2>/dev/null || true
  rm -f "$resfile"
  echo "" | tee -a "$LOG_FILE"
done

# Record mtimes AFTER
echo "Recording DATA file mtimes AFTER experiment..." | tee -a "$LOG_FILE"
> "$MTIMES_AFTER"
for f in "${TARGET_FILES[@]}"; do
  if [ -f "$f" ]; then
    stat -f "%m" "$f" >> "$MTIMES_AFTER"
  fi
done

# Verify mtimes unchanged
echo "" | tee -a "$LOG_FILE"
echo "Verifying DATA file safety (mtimes unchanged)..." | tee -a "$LOG_FILE"

MTIME_CHANGED=false
paste "$MTIMES_BEFORE" "$MTIMES_AFTER" | while read before after; do
  if [ "$before" != "$after" ]; then
    echo "ERROR: mtime changed! Before: $before, After: $after" | tee -a "$LOG_FILE"
    MTIME_CHANGED=true
  fi
done

if [ "$MTIME_CHANGED" == true ]; then
  echo "CRITICAL: DATA files were modified during experiment!" | tee -a "$LOG_FILE"
  exit 1
fi

echo "OK: All DATA file mtimes unchanged" | tee -a "$LOG_FILE"

# Generate summary markdown
echo "" | tee -a "$LOG_FILE"
echo "=== GENERATING SUMMARY ===" | tee -a "$LOG_FILE"

cat > "$SUMMARY_FILE" << 'MARKDOWN_EOF'
# Imaginary-Quadratic Gamma0 Recompute Timing Experiment

## Summary

In-memory recompute timing for 9 imaginary-quadratic (dimension-2 Clifford) Gamma0 records.
Per-label wall budget: 1800s.

**KEY QUESTIONS:**
1. Which of the 9 recompute CLEAN within 1800s?
2. Are timing mostly sub-minute (sub-300s)?
3. **CRITICAL:** Do the 2 broken records (2.7…8.3, 2.7…16.10) recompute cleanly?

## Results

| Order Label | Gamma0 Label | Wall(s) | Ng | Nrels | Clean | Result |
|---|---|---|---|---|---|---|
MARKDOWN_EOF

for result in "${RESULTS[@]}"; do
  # Extract fields
  IFS='|' read -r order gamma0 wall ng nrels clean resultstr <<< "$result"
  echo "| $order | $gamma0 | $wall | $ng | $nrels | $clean | $resultstr |" >> "$SUMMARY_FILE"
done

cat >> "$SUMMARY_FILE" << 'MARKDOWN_EOF'

## Analysis

### Recompute Completion Status
MARKDOWN_EOF

# Count completions
clean_count=0
timeout_count=0
exception_count=0

for result in "${RESULTS[@]}"; do
  IFS='|' read -r label gamma0_label wall_s ng nrels clean result_str <<< "$result"

  if [ "$result_str" == "TIMEOUT" ]; then
    ((timeout_count++))
  elif [[ "$result_str" == *"EXCEPTION"* ]]; then
    ((exception_count++))
  elif [ "$clean" == "true" ]; then
    ((clean_count++))
  fi
done

cat >> "$SUMMARY_FILE" << EOF

- **Completed CLEAN:** $clean_count / 9
- **Timeouts:** $timeout_count / 9
- **Exceptions:** $exception_count / 9

EOF

echo "Summary written to: $SUMMARY_FILE" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"
echo "=== EXPERIMENT COMPLETE ===" | tee -a "$LOG_FILE"

# Print summary to stdout as well
echo ""
echo "=== SUMMARY OUTPUT ==="
cat "$SUMMARY_FILE"
