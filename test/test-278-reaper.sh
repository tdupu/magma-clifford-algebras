#!/usr/bin/env bash
# test-278-reaper.sh
#
# Verifies the #278 preventive reaper logic in dispatch.sh
# (`detect_orphans_and_stuck`):
#
#   ORPHAN — a magma worker NOT in inflight.txt
#   STUCK  — a magma worker IN inflight, elapsed > threshold, no DISPATCH line
#
# We cannot run the actual function in isolation easily (it depends on
# `log_warn`, `INFLIGHT`, `DISPATCH_DIR`, `pgrep`). Instead the test
# exercises the same comparison logic in a self-contained shell rig:
#
#   - Build a fixture INFLIGHT
#   - Build a fixture logs dir
#   - Spawn long-sleep stand-ins for "magma worker" processes (sleep is what
#     we use as a tracked-but-no-output proxy; pgrep pattern matches on
#     the sleep cmdline label set by `--`)
#   - Run the same awk + pgrep diff logic
#   - Assert orphans + stuck candidates surface correctly
#
# Run from magma/test/:  bash test-278-reaper.sh

set -uo pipefail

TMP=$(mktemp -d -t reaper-XXXXXX)
trap '
    # kill any test processes we spawned
    for pid in "${TEST_PIDS[@]:-}"; do
        kill "$pid" 2>/dev/null
    done
    rm -rf "$TMP"
' EXIT

TEST_PIDS=()

# ─────────────────────────────────────────────────────────────────────────────
# Fixture
# ─────────────────────────────────────────────────────────────────────────────
INFLIGHT="$TMP/inflight.txt"
LOGS="$TMP/logs"
mkdir -p "$LOGS"

now=$(date +%s)
threshold=10              # 10s for testing
old=$(( now - 30 ))       # 30s ago (over threshold)
young=$(( now - 2 ))      # 2s ago (under threshold)

# Spawn 3 stand-in workers (long sleeps) — we use them as PID sources
# for the comparison logic, not as actual magma processes.
sleep 60 &
TRACKED_FRESH=$!
TEST_PIDS+=("$TRACKED_FRESH")

sleep 60 &
TRACKED_STALE=$!
TEST_PIDS+=("$TRACKED_STALE")

sleep 60 &
ORPHAN_PID=$!
TEST_PIDS+=("$ORPHAN_PID")

# Build inflight.txt with 2 tracked PIDs (one fresh, one stale-no-DISPATCH).
# ORPHAN_PID is intentionally NOT in inflight.
{
    echo "${TRACKED_FRESH}|8|ranks-gamma0|2.1|item-fresh|${young}"
    echo "${TRACKED_STALE}|9|cbmf-gamma0|2.1|item-stale|${old}"
} > "$INFLIGHT"

# Stale worker has NO output yet → STUCK candidate
: > "$LOGS/worker-${TRACKED_STALE}.out"

# Fresh worker has a DISPATCH line already → NOT stuck
echo "DISPATCH: WAIT reason=test_in_progress" > "$LOGS/worker-${TRACKED_FRESH}.out"

# ─────────────────────────────────────────────────────────────────────────────
# Test (A) — ORPHAN detection: PIDs in `ps` but not in inflight surface
# ─────────────────────────────────────────────────────────────────────────────
pass=0
fail=0

# Tracked PIDs from inflight
tracked="$(awk -F'|' '{print $1}' "$INFLIGHT" | sort -u)"

# Build a list of "candidate magma PIDs" — for the test we just use the three
# PIDs we spawned (rather than calling pgrep, which would match the test's
# own sleeps under any pattern). The detection logic is the comparison itself.
candidates="$TRACKED_FRESH"$'\n'"$TRACKED_STALE"$'\n'"$ORPHAN_PID"

orphans=""
while IFS= read -r pid; do
    [[ -z "$pid" ]] && continue
    if printf '%s\n' "$tracked" | grep -q "^${pid}$"; then continue; fi
    orphans+="$pid"$'\n'
done <<< "$candidates"

orphans_count=$(printf '%s' "$orphans" | grep -c '.' || true)

# Expect: 1 orphan (the ORPHAN_PID).
if [[ "$orphans_count" -eq 1 ]] && printf '%s' "$orphans" | grep -q "^${ORPHAN_PID}$"; then
    echo "A. ORPHAN detection: 1 orphan, PID ${ORPHAN_PID} ✓"
    (( pass++ ))
else
    echo "A. ORPHAN detection: expected 1 orphan PID=${ORPHAN_PID}, got count=${orphans_count}"
    printf '   orphans seen:\n%s\n' "$orphans" | sed 's/^/    /'
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Test (B) — STUCK detection: tracked PIDs alive, elapsed > threshold,
#             no DISPATCH line, are flagged
# ─────────────────────────────────────────────────────────────────────────────
stuck=""
while IFS='|' read -r pid tier step order item epoch; do
    [[ -z "$pid" ]] && continue
    kill -0 "$pid" 2>/dev/null || continue
    now_check=$(date +%s)
    age=$(( now_check - epoch ))
    (( age > threshold )) || continue
    out_log="$LOGS/worker-${pid}.out"
    if [[ -f "$out_log" ]] && grep -q '^DISPATCH:' "$out_log" 2>/dev/null; then
        continue
    fi
    stuck+="$pid"$'\n'
done < "$INFLIGHT"

stuck_count=$(printf '%s' "$stuck" | grep -c '.' || true)

# Expect: 1 stuck (TRACKED_STALE; TRACKED_FRESH has a DISPATCH line).
if [[ "$stuck_count" -eq 1 ]] && printf '%s' "$stuck" | grep -q "^${TRACKED_STALE}$"; then
    echo "B. STUCK detection: 1 stuck, PID ${TRACKED_STALE} ✓"
    (( pass++ ))
else
    echo "B. STUCK detection: expected 1 stuck PID=${TRACKED_STALE}, got count=${stuck_count}"
    printf '   stuck seen:\n%s\n' "$stuck" | sed 's/^/    /'
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Test (C) — fresh tracked worker is NOT flagged as stuck
# ─────────────────────────────────────────────────────────────────────────────
if ! printf '%s' "$stuck" | grep -q "^${TRACKED_FRESH}$"; then
    echo "C. Fresh worker NOT flagged as stuck (correctly under threshold + has DISPATCH line) ✓"
    (( pass++ ))
else
    echo "C. Fresh worker erroneously flagged as stuck"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Test (D) — DISPATCH-line-already-emitted worker is NOT flagged as stuck
#             even if elapsed > threshold (covers the case where a worker
#             has been WAITING legitimately for a long time)
# ─────────────────────────────────────────────────────────────────────────────
# Mutate: make TRACKED_FRESH elapsed > threshold, but keep DISPATCH line.
{
    echo "${TRACKED_FRESH}|8|ranks-gamma0|2.1|item-fresh|${old}"
    echo "${TRACKED_STALE}|9|cbmf-gamma0|2.1|item-stale|${old}"
} > "$INFLIGHT"

stuck2=""
while IFS='|' read -r pid tier step order item epoch; do
    [[ -z "$pid" ]] && continue
    kill -0 "$pid" 2>/dev/null || continue
    now_check=$(date +%s)
    age=$(( now_check - epoch ))
    (( age > threshold )) || continue
    out_log="$LOGS/worker-${pid}.out"
    if [[ -f "$out_log" ]] && grep -q '^DISPATCH:' "$out_log" 2>/dev/null; then
        continue
    fi
    stuck2+="$pid"$'\n'
done < "$INFLIGHT"

if ! printf '%s' "$stuck2" | grep -q "^${TRACKED_FRESH}$"; then
    echo "D. Old worker WITH DISPATCH line NOT flagged as stuck (over threshold but has DISPATCH) ✓"
    (( pass++ ))
else
    echo "D. Old worker WITH DISPATCH line erroneously flagged as stuck"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Test (E) — dead PID in inflight is NOT flagged as stuck (reap_workers handles those)
# ─────────────────────────────────────────────────────────────────────────────
# Kill TRACKED_STALE, retry detection
kill "$TRACKED_STALE" 2>/dev/null
wait "$TRACKED_STALE" 2>/dev/null

stuck3=""
while IFS='|' read -r pid tier step order item epoch; do
    [[ -z "$pid" ]] && continue
    kill -0 "$pid" 2>/dev/null || continue
    now_check=$(date +%s)
    age=$(( now_check - epoch ))
    (( age > threshold )) || continue
    out_log="$LOGS/worker-${pid}.out"
    if [[ -f "$out_log" ]] && grep -q '^DISPATCH:' "$out_log" 2>/dev/null; then
        continue
    fi
    stuck3+="$pid"$'\n'
done < "$INFLIGHT"

if ! printf '%s' "$stuck3" | grep -q "^${TRACKED_STALE}$"; then
    echo "E. Dead PID NOT flagged as stuck (reap_workers handles dead PIDs separately) ✓"
    (( pass++ ))
else
    echo "E. Dead PID erroneously flagged as stuck"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# Syntax check
# ─────────────────────────────────────────────────────────────────────────────
WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if bash -n "$WORKTREE_ROOT/magma/scripts/dispatch.sh" 2>"$TMP/syntax.err"; then
    echo "F. dispatch.sh bash syntax OK ✓"
    (( pass++ ))
else
    echo "F. dispatch.sh bash syntax FAIL:"
    sed 's/^/    /' "$TMP/syntax.err"
    (( fail++ ))
fi

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
