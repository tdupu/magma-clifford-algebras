#!/usr/bin/env bash
# test-stderr-capture.sh
#
# Verifies the dispatch.sh worker-spawn pattern (Phase 0 of the
# post-Phase-0 cbmf cluster fix plan) splits stderr from stdout
# into worker-<pid>.err vs worker-<pid>.out.
#
# Pre-change: `> "$out_log" 2>&1 < /dev/null &` merged streams into
# worker-<pid>.out. Runtime errors were captured but mixed with info.
#
# Post-change: `> "$out_log" 2> "$err_log" < /dev/null &` separates
# streams; .out has info only, .err has errors only.
#
# This test exercises the redirect *pattern* in isolation (no Magma,
# no dispatcher loop). The actual integration is verified by future
# dispatch runs producing populated .err files on workers that error.
#
# Run from magma/test/:  bash test-stderr-capture.sh

set -uo pipefail

TMP=$(mktemp -d -t stderr-capture-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

# ─────────────────────────────────────────────────────────────────────────────
# Case 1: stdout-only output lands in .out, .err is empty
# ─────────────────────────────────────────────────────────────────────────────
out_log="$TMP/case1.out"
err_log="$TMP/case1.err"
(
    bash -c 'echo "stdout-message"'
) > "$out_log" 2> "$err_log" < /dev/null

if grep -q "stdout-message" "$out_log" && [[ ! -s "$err_log" ]]; then
    echo "Case 1 OK: stdout-only output → .out has content, .err is empty"
    (( pass++ ))
else
    echo "Case 1 FAIL: out_log=$(cat "$out_log"), err_log=$(cat "$err_log")"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Case 2: stderr-only output lands in .err, .out is empty
# ─────────────────────────────────────────────────────────────────────────────
out_log="$TMP/case2.out"
err_log="$TMP/case2.err"
(
    bash -c 'echo "stderr-message" >&2'
) > "$out_log" 2> "$err_log" < /dev/null

if grep -q "stderr-message" "$err_log" && [[ ! -s "$out_log" ]]; then
    echo "Case 2 OK: stderr-only output → .err has content, .out is empty"
    (( pass++ ))
else
    echo "Case 2 FAIL: out_log=$(cat "$out_log"), err_log=$(cat "$err_log")"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Case 3: mixed output is correctly split between streams
# ─────────────────────────────────────────────────────────────────────────────
out_log="$TMP/case3.out"
err_log="$TMP/case3.err"
(
    bash -c 'echo "info-line"; echo "error-line" >&2; echo "second-info"'
) > "$out_log" 2> "$err_log" < /dev/null

if   grep -q "info-line"     "$out_log" \
  && grep -q "second-info"   "$out_log" \
  && ! grep -q "error-line"  "$out_log" \
  && grep -q "error-line"    "$err_log" \
  && ! grep -q "info-line"   "$err_log"; then
    echo "Case 3 OK: mixed output split correctly between .out and .err"
    (( pass++ ))
else
    echo "Case 3 FAIL"
    echo "  out_log:"; cat "$out_log" | sed 's/^/    /'
    echo "  err_log:"; cat "$err_log" | sed 's/^/    /'
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Case 4: empty stderr (no error output) leaves .err file existing but empty
# ─────────────────────────────────────────────────────────────────────────────
# This is important: the dispatcher's reaper/cleanup code may need to handle
# .err files that always exist (created by the redirect) even when empty.
out_log="$TMP/case4.out"
err_log="$TMP/case4.err"
(
    true   # no output at all
) > "$out_log" 2> "$err_log" < /dev/null

if [[ -f "$err_log" ]] && [[ ! -s "$err_log" ]] && [[ -f "$out_log" ]] && [[ ! -s "$out_log" ]]; then
    echo "Case 4 OK: empty-output worker leaves both .out and .err present but empty"
    (( pass++ ))
else
    echo "Case 4 FAIL: out_log exists=$([[ -f "$out_log" ]] && echo y || echo n), out_log size=$(wc -c < "$out_log" 2>/dev/null), err_log exists=$([[ -f "$err_log" ]] && echo y || echo n), err_log size=$(wc -c < "$err_log" 2>/dev/null)"
    (( fail++ ))
fi

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
