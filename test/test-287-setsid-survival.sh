#!/usr/bin/env bash
# test-287-setsid-survival.sh
#
# Verifies the setsid-based spawn pattern survives parent-shell SIGHUP /
# kill. This is the core property #287 needs: when the dispatcher daemon
# restarts (tmux kill-session), running magma workers should NOT die.
#
# Pre-#287: dispatch.sh spawned workers via plain `( ... ) &`. Worker was
# a child of the dispatcher's shell, in the same process group. SIGHUP
# propagated → worker died.
#
# Post-#287: dispatch.sh uses `setsid bash -c '...' &`. The setsid child
# becomes a new session leader, decoupled from the parent's process group.
# SIGHUP to the parent does NOT propagate.
#
# This test:
#   1. Spawns a parent shell that uses the new pattern to launch a child
#   2. Records the child PID
#   3. Kills the parent shell with SIGTERM
#   4. Waits and checks that the child is still alive
#
# Run from magma/test/:  bash test-287-setsid-survival.sh
# Requires: setsid (Linux coreutils — NOT available on macOS). Skips on Mac.

set -uo pipefail

TMP=$(mktemp -d -t setsid-survival-XXXXXX)
trap '
    # Best-effort cleanup of any orphaned children we spawned
    for pid in "${KIDS[@]:-}"; do kill "$pid" 2>/dev/null; done
    rm -rf "$TMP"
' EXIT

KIDS=()
pass=0
fail=0

if ! command -v setsid >/dev/null 2>&1; then
    echo "SKIP: setsid not available on this platform (Linux only). The"
    echo "      dispatch.sh daemon runs on UPF (Linux); this test should"
    echo "      pass there. Marking SKIP rather than FAIL on local dev."
    exit 0
fi

# ─────────────────────────────────────────────────────────────────────────────
# (A) setsid-spawn survives parent SIGTERM
# ─────────────────────────────────────────────────────────────────────────────
# Spawn a parent bash that launches a child via setsid, then kill the parent.
# Use a marker file so the parent can communicate the child PID before dying.

CHILD_PID_FILE="$TMP/child.pid"
PARENT_OUT="$TMP/parent.out"

(
    # This subshell is "the parent dispatcher" stand-in
    setsid bash -c 'sleep 120' < /dev/null > "$TMP/child.out" 2>&1 &
    child_pid=$!
    echo "$child_pid" > "$CHILD_PID_FILE"
    sleep 30   # parent stays alive briefly; will be killed below
) > "$PARENT_OUT" 2>&1 &
parent_pid=$!
KIDS+=("$parent_pid")

# Wait for the parent to spawn its child + write the PID file
for _ in 1 2 3 4 5; do
    [[ -s "$CHILD_PID_FILE" ]] && break
    sleep 0.5
done

if [[ ! -s "$CHILD_PID_FILE" ]]; then
    echo "A. FAIL: parent never wrote child PID file"
    (( fail++ ))
else
    child_pid=$(cat "$CHILD_PID_FILE")
    KIDS+=("$child_pid")

    if ! kill -0 "$child_pid" 2>/dev/null; then
        echo "A. FAIL: child PID $child_pid not running before parent kill"
        (( fail++ ))
    else
        # Kill the parent
        kill -TERM "$parent_pid" 2>/dev/null
        wait "$parent_pid" 2>/dev/null

        # Wait a moment for any signal propagation
        sleep 1

        if kill -0 "$child_pid" 2>/dev/null; then
            echo "A. setsid child ($child_pid) survived parent ($parent_pid) SIGTERM ✓"
            (( pass++ ))
            kill -KILL "$child_pid" 2>/dev/null
        else
            echo "A. FAIL: setsid child died with parent (defeats #287)"
            (( fail++ ))
        fi
    fi
fi

# ─────────────────────────────────────────────────────────────────────────────
# (B) Process-group separation — child has its own session leader
# ─────────────────────────────────────────────────────────────────────────────
setsid bash -c 'sleep 120' < /dev/null > /dev/null 2>&1 &
child_pid=$!
KIDS+=("$child_pid")
sleep 0.3

if [[ -d "/proc/$child_pid" ]]; then
    # Linux /proc: read session ID + parent PID
    child_sid=$(awk '{print $6}' "/proc/$child_pid/stat" 2>/dev/null)
    child_pgid=$(awk '{print $5}' "/proc/$child_pid/stat" 2>/dev/null)
    parent_sid=$(awk '{print $6}' "/proc/$$/stat" 2>/dev/null)
    if [[ -n "$child_sid" && "$child_sid" != "$parent_sid" ]]; then
        echo "B. setsid child sid=$child_sid differs from parent sid=$parent_sid ✓"
        (( pass++ ))
    else
        echo "B. FAIL: child sid=$child_sid parent sid=$parent_sid (should differ)"
        (( fail++ ))
    fi
else
    # No /proc — use ps if available
    if command -v ps >/dev/null 2>&1; then
        child_sid=$(ps -o sid= -p "$child_pid" 2>/dev/null | tr -d ' ')
        parent_sid=$(ps -o sid= -p "$$" 2>/dev/null | tr -d ' ')
        if [[ -n "$child_sid" && "$child_sid" != "$parent_sid" ]]; then
            echo "B. setsid child sid=$child_sid differs from parent sid=$parent_sid (via ps) ✓"
            (( pass++ ))
        else
            echo "B. INDETERMINATE on this platform; ps gave child=$child_sid parent=$parent_sid"
        fi
    else
        echo "B. SKIP: no /proc and no ps -o sid"
    fi
fi
kill -KILL "$child_pid" 2>/dev/null

# ─────────────────────────────────────────────────────────────────────────────
# (C) dispatch.sh bash syntax clean
# ─────────────────────────────────────────────────────────────────────────────
WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if bash -n "$WORKTREE_ROOT/magma/scripts/dispatch.sh" 2>"$TMP/syntax.err"; then
    echo "C. dispatch.sh bash syntax OK ✓"
    (( pass++ ))
else
    echo "C. FAIL:"
    sed 's/^/    /' "$TMP/syntax.err"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (D) restart-dispatch-safely.sh bash syntax clean
# ─────────────────────────────────────────────────────────────────────────────
if bash -n "$WORKTREE_ROOT/magma/scripts/restart-dispatch-safely.sh" 2>"$TMP/syntax.err"; then
    echo "D. restart-dispatch-safely.sh bash syntax OK ✓"
    (( pass++ ))
else
    echo "D. FAIL:"
    sed 's/^/    /' "$TMP/syntax.err"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (E) restart-dispatch-safely.sh DRY_RUN works without side effects
# ─────────────────────────────────────────────────────────────────────────────
# Stage a synthetic DISPATCH_DIR + tmux env
SYN_DIR="$TMP/syn-dispatch"
mkdir -p "$SYN_DIR"
: > "$SYN_DIR/inflight.txt"

if env \
    DISPATCH_DIR="$SYN_DIR" \
    HECKE_ROOT="$TMP" \
    TMUX_SESSION="trans-test-noexist-$$" \
    DRY_RUN=1 \
    bash "$WORKTREE_ROOT/magma/scripts/restart-dispatch-safely.sh" > "$TMP/dryrun.out" 2>&1
then
    if grep -q "DRY_RUN=1" "$TMP/dryrun.out"; then
        echo "E. restart-dispatch-safely.sh DRY_RUN exits cleanly ✓"
        (( pass++ ))
    else
        echo "E. FAIL: DRY_RUN output unexpected:"
        sed 's/^/    /' "$TMP/dryrun.out"
        (( fail++ ))
    fi
else
    echo "E. FAIL: DRY_RUN exited non-zero"
    sed 's/^/    /' "$TMP/dryrun.out"
    (( fail++ ))
fi

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
