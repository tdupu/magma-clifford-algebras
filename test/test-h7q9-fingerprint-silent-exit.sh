#!/usr/bin/env bash
# test-h7q9-fingerprint-silent-exit.sh — regression for he-h7q9 (#275 Step B)
#
# dispatch.sh's reap_workers() used to log every silent worker exit (no
# DISPATCH: line) under the single `no_dispatch_line` bucket, hiding distinct
# failure modes. fingerprint_silent_exit() classifies each silent exit into
# eval_1_escape / oom_kill / sigkill_other / silent_other and writes a JSON
# sidecar at $FINGERPRINT_DIR_BASE/<YYYY-MM-DD>/worker-<pid>.fp.json.
#
# This test seeds synthetic worker-<pid>.{out,err} pairs in a sandbox,
# invokes fingerprint_silent_exit, and verifies (a) the returned class
# string and (b) the sidecar JSON content for each of the four classes:
#
#   T1 — (eval):1 in stderr           → eval_1_escape
#   T2 — empty stderr, empty stdout   → sigkill_other
#   T3 — non-empty stderr, no pattern → silent_other (detail = last line)
#   T4 — sidecar JSON structural check
#
# T(OOM) is intentionally omitted from the assertions — dmesg state cannot
# be seeded deterministically across hosts/sandboxes; oom_kill detection is
# covered live by dispatch-fp-rate.sh's retro classifier and exercised in
# the documented manual aia-s27 deployment workflow.
#
# Exit 0 on pass, 1 on any assertion failure.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$REPO_ROOT/magma/scripts/dispatch.sh"

[[ -f "$DISPATCH_SH" ]] || { echo "SKIP: dispatch.sh not found at $DISPATCH_SH" >&2; exit 0; }

# ── isolated sandbox ──────────────────────────────────────────────────────────

root="$(mktemp -d -t test-h7q9-XXXXXX)"
cleanup() { rm -rf "$root"; }
trap cleanup EXIT

mkdir -p "$root/dispatch/logs" "$root/dispatch/locks"
touch "$root/dispatch/history.log"

# ── override dispatch.sh globals before sourcing ──────────────────────────────
export DISPATCH_DIR="$root/dispatch"
export INFLIGHT="$root/dispatch/inflight.txt"
export HISTORY="$root/dispatch/history.log"
export LOCKS_DIR="$root/dispatch/locks"
export FINGERPRINT_DIR_BASE="$root/dispatch/fingerprints"

# Source dispatch.sh — BASH_SOURCE guard prevents main() from running.
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

# After sourcing, reassign so the sourced functions see our overrides.
DISPATCH_DIR="$root/dispatch"
INFLIGHT="$root/dispatch/inflight.txt"
HISTORY="$root/dispatch/history.log"
LOCKS_DIR="$root/dispatch/locks"
FINGERPRINT_DIR_BASE="$root/dispatch/fingerprints"

today="$(date +%Y-%m-%d)"
fp_dir="$FINGERPRINT_DIR_BASE/$today"

pass=0
fail=0

# ── helper: seed a synthetic worker pair ──────────────────────────────────────
seed_worker() {
    local pid="$1" out_content="$2" err_content="$3"
    printf '%s' "$out_content" > "$DISPATCH_DIR/logs/worker-${pid}.out"
    printf '%s' "$err_content" > "$DISPATCH_DIR/logs/worker-${pid}.err"
}

# ── T1: (eval):1 → eval_1_escape ──────────────────────────────────────────────
PID1=10001
seed_worker "$PID1" "Magma V2.28-9     Wed Jun 25 2026 14:00:00 on aia-s27\n" \
    $'>> compute_something();\n         ^\nUser error: Runtime error in evaluator\n(eval):1: Bad something\n'

class1="$(fingerprint_silent_exit "$PID1" "cbmf-gamma0" "2.1.m4" "label-12.3" 42)"

if [[ "$class1" == "eval_1_escape" ]]; then
    echo "PASS[T1-class]: (eval):1 → eval_1_escape"
    (( pass++ ))
else
    echo "FAIL[T1-class]: expected eval_1_escape, got '$class1'"
    (( fail++ ))
fi

fp1="$fp_dir/worker-${PID1}.fp.json"
if [[ -f "$fp1" ]] && grep -q '"class":"eval_1_escape"' "$fp1"; then
    echo "PASS[T1-sidecar]: fp.json written with class=eval_1_escape"
    (( pass++ ))
else
    echo "FAIL[T1-sidecar]: sidecar missing or wrong class — $fp1"
    [[ -f "$fp1" ]] && sed 's/^/  /' "$fp1"
    (( fail++ ))
fi

# ── T2: empty stderr + non-Magma-error stdout → sigkill_other ─────────────────
PID2=10002
# Empty .err. .out has only the banner — no Runtime error / Traceback.
seed_worker "$PID2" "Magma V2.28-9     Wed Jun 25 2026 14:00:00 on aia-s27" ""

class2="$(fingerprint_silent_exit "$PID2" "ranks-gamma0" "3.1_1" "label-7.5" 90)"

if [[ "$class2" == "sigkill_other" ]]; then
    echo "PASS[T2-class]: empty .err + no Magma error → sigkill_other"
    (( pass++ ))
else
    echo "FAIL[T2-class]: expected sigkill_other, got '$class2'"
    (( fail++ ))
fi

# ── T3: non-empty stderr without (eval):1 → silent_other with detail ──────────
PID3=10003
seed_worker "$PID3" "Magma V2.28-9     Wed Jun 25 2026 14:00:00 on aia-s27" \
    $'segfault somewhere\nlast informative line: GC alloc failed\n'

class3="$(fingerprint_silent_exit "$PID3" "cbmf-sub" "2.1.m4" "idx-3.abc" 7)"

if [[ "$class3" == "silent_other" ]]; then
    echo "PASS[T3-class]: non-empty .err w/o (eval):1 → silent_other"
    (( pass++ ))
else
    echo "FAIL[T3-class]: expected silent_other, got '$class3'"
    (( fail++ ))
fi

fp3="$fp_dir/worker-${PID3}.fp.json"
if [[ -f "$fp3" ]] && grep -q 'GC alloc failed' "$fp3"; then
    echo "PASS[T3-detail]: detail preserves last non-empty .err line"
    (( pass++ ))
else
    echo "FAIL[T3-detail]: expected last-line detail in sidecar — $fp3"
    [[ -f "$fp3" ]] && sed 's/^/  /' "$fp3"
    (( fail++ ))
fi

# ── T4: sidecar JSON structural check ─────────────────────────────────────────
# Verify the canonical fields exist with the right values for T1.
required_fields=(
    '"pid":"'"$PID1"'"'
    '"step":"cbmf-gamma0"'
    '"order":"2.1.m4"'
    '"item":"label-12.3"'
    '"elapsed_sec":42'
)
ok=1
for f in "${required_fields[@]}"; do
    if ! grep -q "$f" "$fp1" 2>/dev/null; then
        echo "FAIL[T4-field]: missing field $f in $fp1"
        ok=0
    fi
done
if [[ $ok -eq 1 ]]; then
    echo "PASS[T4-fields]: sidecar has all required canonical fields"
    (( pass++ ))
else
    sed 's/^/  /' "$fp1"
    (( fail++ ))
fi

# ── summary ───────────────────────────────────────────────────────────────────

echo ""
echo "test-h7q9-fingerprint-silent-exit.sh: $pass passed, $fail failed"

[[ "$fail" -eq 0 ]]
