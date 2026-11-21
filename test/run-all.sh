#!/usr/bin/env bash
# run-all.sh — run the test suite and print a summary.
#
# Usage (from anywhere):
#   bash test/run-all.sh [-j JOBS] [-t SECONDS] [-o OUTDIR] [-l]
#
#   -j JOBS     Magma tests to run in parallel (default 4)
#   -t SECONDS  per-test time limit (default 900)
#   -o OUTDIR   where to write one .out file per test and status.tsv
#               (default: a new temporary directory)
#   -l          also run tests marked "LONG-TEST" in their first lines
#               (give them a larger -t, e.g. -t 3600)
#
# Runs, each from its own directory:
#   test/README-tests/test-*.mag   one test per README section
#   test/test-*.mag                regression tests
#   test/test-*.sh                 dispatcher and script checks (no Magma)
#   test/test-*.py                 table and archive script checks (no Magma)
#
# A Magma test fails if Magma exits non-zero or prints a runtime error, a user
# error or a FAIL line. Most tests read DATA/ (not in git; see README.md).
# Exit status is 0 only if no test fails or times out.

set -u
JOBS=4; TO=900; OUT=""; LONG=0
while getopts "j:t:o:l" opt; do
  case $opt in
    j) JOBS=$OPTARG ;;
    t) TO=$OPTARG ;;
    o) OUT=$OPTARG ;;
    l) LONG=1 ;;
    *) sed -n '2,22p' "$0"; exit 2 ;;
  esac
done
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -n "$OUT" ]] || OUT="$(mktemp -d)"
mkdir -p "$OUT/out"
OUT="$(cd "$OUT" && pwd)"
: > "$OUT/status.tsv"; : > "$OUT/skipped"

# Portable time limit (macOS has no `timeout`); exit 142 means SIGALRM.
limit() { perl -e 'alarm shift; exec @ARGV' "$TO" "$@"; }

run_one() {
  local dir=$1 f=$2 kind=$3 name o rc s
  name="${dir#"$TEST_DIR"}"; name="${name#/}"; name="${name:+$name/}$f"
  o="$OUT/out/${name//\//__}.out"
  case $kind in
    mag) (cd "$dir" && limit magma -b "$f" </dev/null >"$o" 2>&1) ;;
    sh)  (cd "$dir" && limit bash "$f" </dev/null >"$o" 2>&1) ;;
    py)  if grep -q '^def test_' "$dir/$f"; then
           (cd "$dir" && limit python3 -m pytest -q "$f" </dev/null >"$o" 2>&1)
         else
           (cd "$dir" && limit python3 "$f" </dev/null >"$o" 2>&1)
         fi ;;
  esac
  rc=$?
  if [[ $rc -eq 142 ]]; then s=TIMEOUT
  elif [[ $rc -ne 0 ]]; then s=FAIL
  elif [[ $kind == mag ]] && grep -q -E 'Runtime error|User error|Internal error|^(\*\*\* )?FAIL' "$o"; then s=FAIL
  else s=PASS; fi
  printf '%s\t%s\n' "$s" "$name"
}
export -f run_one limit
export OUT TO TEST_DIR

{
  for d in "$TEST_DIR/README-tests" "$TEST_DIR"; do
    for f in $(cd "$d" && ls test-*.mag 2>/dev/null); do
      if [[ $LONG -eq 0 ]] && head -5 "$d/$f" | grep -q LONG-TEST; then
        n="${d#"$TEST_DIR"}"; n="${n#/}"; printf 'SKIP-LONG\t%s\n' "${n:+$n/}$f" >> "$OUT/skipped"; continue
      fi
      printf '%s\t%s\n' "$d" "$f"
    done
  done | xargs -P "$JOBS" -L 1 bash -c 'run_one "$0" "$1" mag'
  for f in $(cd "$TEST_DIR" && ls test-*.sh 2>/dev/null); do run_one "$TEST_DIR" "$f" sh; done
  for f in $(cd "$TEST_DIR" && ls test-*.py 2>/dev/null); do run_one "$TEST_DIR" "$f" py; done
  cat "$OUT/skipped"
} | sort -k2 > "$OUT/status.tsv"

echo "Results: $OUT/status.tsv (outputs in $OUT/out/)"
cut -f1 "$OUT/status.tsv" | sort | uniq -c
grep -v -E '^(PASS|SKIP-LONG)' "$OUT/status.tsv" || true
! grep -q -E '^(FAIL|TIMEOUT)' "$OUT/status.tsv"
