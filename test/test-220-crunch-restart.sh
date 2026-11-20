#!/usr/bin/env bash
# test-220-crunch-restart.sh — Reproducer for issue #220
#
# Root cause: bomb.sh exits with "All done." in the main log even when
# per-order magma workers crash mid-run (it does `wait` to drain, not
# `wait && check-exit-codes`). mini-crunch.sh Phase 1 then sees the
# top-level log as DONE and skips it in Phase 3 — crashed per-order
# workers are never re-dispatched.
#
# This test captures the exact Phase 1 detection logic from mini-crunch.sh
# (unfixed: returns DONE; fixed: returns PARTIAL) and asserts the fixed
# behavior against a fake log tree that reproduces the bug scenario.
#
# Run from the repo root:
#   bash magma/test/test-220-crunch-restart.sh

set -euo pipefail
PASS=0; FAIL=0

# ---------------------------------------------------------------------------
# Fake log directory: DONE top-level + one clean + one crashed per-order log.
# ---------------------------------------------------------------------------
FAKE_LOG=$(mktemp -d)
trap 'rm -rf "$FAKE_LOG"' EXIT

# Top-level log: bomb.sh exited normally (All done.) after per-order workers.
cat > "$FAKE_LOG/make-gamma0-composite-2.log" <<'EOF'
=== bomb.sh — 2026-05-29 12:00:00 ===
    step=composite  dim=2  bound=840  procs=5
    orders(2): 2.1.m4.1.2.1.1.2.1.1 2.2.m8.2.4.1.2.4.1.1
SUMMARY dim=2 written=1 skipped=0
All done.
EOF

# Per-order log: order that completed successfully.
cat > "$FAKE_LOG/make-composite-2-2.1.m4.1.2.1.1.2.1.1.log" <<'EOF'
make_gamma0_composite: 2.1.m4.1.2.1.1.2.1.1 processed
SUMMARY dim=2 written=1 skipped=0
All done.
EOF

# Per-order log: order that crashed — this is the bug trigger.
cat > "$FAKE_LOG/make-composite-2-2.2.m8.2.4.1.2.4.1.1.log" <<'EOF'
make_gamma0_composite: 2.2.m8.2.4.1.2.4.1.1 processing...
Segmentation fault
EOF

# ---------------------------------------------------------------------------
# Phase 1 logic — UNFIXED: verbatim from mini-crunch.sh (pre-fix).
# Returns "DONE" even when a per-order log has crashed.
# ---------------------------------------------------------------------------
phase1_unfixed() {
    local log="$FAKE_LOG/make-gamma0-composite-2.log"
    local pid_file="$FAKE_LOG/make-gamma0-composite-2.pid"
    local dim="2"

    local status="MISSING"
    if [[ -f "$log" ]]; then
        local last3; last3=$(tail -3 "$log" 2>/dev/null || echo "")
        status="RUNNING"
        echo "$last3" | grep -qE "^All done\."                            && status="DONE"
        echo "$last3" | grep -qE "Segmentation fault|Runtime error|Fatal" && status="ERROR"
    fi
    if [[ "$status" == "RUNNING" && -n "$dim" ]]; then
        if [[ -f "$pid_file" ]]; then
            local pid; pid=$(cat "$pid_file")
            kill -0 "$pid" 2>/dev/null || status="DEAD"
        else
            status="DEAD"
        fi
    fi
    # (no per-order scan here — this is the bug)
    echo "$status"
}

# ---------------------------------------------------------------------------
# Phase 1 logic — FIXED: adds per-order error scan when top-level is DONE.
# Two complementary checks: explicit crash keywords (covers processes that
# print a traceback) and missing SUMMARY line (covers silent kills such as
# OOM or SIGKILL). Either → PARTIAL, making the job restart-eligible in
# Phase 3.
# ---------------------------------------------------------------------------
phase1_fixed() {
    local log="$FAKE_LOG/make-gamma0-composite-2.log"
    local pid_file="$FAKE_LOG/make-gamma0-composite-2.pid"
    local dim="2"
    local bomb_step="composite"  # step_to_bomb("COMPOSITE")

    local status="MISSING"
    if [[ -f "$log" ]]; then
        local last3; last3=$(tail -3 "$log" 2>/dev/null || echo "")
        status="RUNNING"
        echo "$last3" | grep -qE "^All done\."                            && status="DONE"
        echo "$last3" | grep -qE "Segmentation fault|Runtime error|Fatal" && status="ERROR"
    fi
    if [[ "$status" == "RUNNING" && -n "$dim" ]]; then
        if [[ -f "$pid_file" ]]; then
            local pid; pid=$(cat "$pid_file")
            kill -0 "$pid" 2>/dev/null || status="DEAD"
        else
            status="DEAD"
        fi
    fi
    # FIX: scan per-order logs when top-level is DONE.
    # Crash keyword OR missing SUMMARY → PARTIAL.
    if [[ "$status" == "DONE" && -n "$dim" ]]; then
        local per_log
        for per_log in "$FAKE_LOG/make-${bomb_step}-${dim}-"*.log; do
            [[ -f "$per_log" ]] || continue
            if tail -3 "$per_log" 2>/dev/null | grep -qE "Segmentation fault|Runtime error|Fatal"; then
                status="PARTIAL"; break
            fi
            if ! grep -q "^SUMMARY " "$per_log" 2>/dev/null; then
                status="PARTIAL"; break
            fi
        done
    fi
    echo "$status"
}

# ---------------------------------------------------------------------------
assert_eq() {
    local desc="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        printf "  PASS: %s\n" "$desc"
        PASS=$((PASS+1))
    else
        printf "  FAIL: %s  (expected=%s  got=%s)\n" "$desc" "$expected" "$actual"
        FAIL=$((FAIL+1))
    fi
}

echo "=== test-220-crunch-restart.sh ==="
echo ""

# --- Bug: unfixed Phase 1 returns DONE despite per-order crash ---
UNFIXED=$(phase1_unfixed)
assert_eq "unfixed Phase 1 returns DONE (masks per-order Segmentation fault)" \
    "DONE" "$UNFIXED"

# --- Fix: Phase 1 with per-order scan returns PARTIAL → restart-eligible ---
FIXED=$(phase1_fixed)
assert_eq "fixed Phase 1 returns PARTIAL when per-order log has Segmentation fault" \
    "PARTIAL" "$FIXED"

# --- Fix: no false positives when all per-order logs are clean ---
cat > "$FAKE_LOG/make-composite-2-2.2.m8.2.4.1.2.4.1.1.log" <<'EOF'
make_gamma0_composite: 2.2.m8.2.4.1.2.4.1.1 processed
SUMMARY dim=2 written=1 skipped=0
All done.
EOF
FIXED_CLEAN=$(phase1_fixed)
assert_eq "fixed Phase 1 stays DONE when all per-order logs are clean" \
    "DONE" "$FIXED_CLEAN"

# --- Fix: Runtime error and Fatal are also detected ---
cat > "$FAKE_LOG/make-composite-2-2.2.m8.2.4.1.2.4.1.1.log" <<'EOF'
make_gamma0_composite: 2.2.m8...
Runtime error in 'foo': bar
EOF
FIXED_RUNTIME=$(phase1_fixed)
assert_eq "fixed Phase 1 returns PARTIAL for Runtime error in per-order log" \
    "PARTIAL" "$FIXED_RUNTIME"

# --- Fix: missing SUMMARY line (silent kill / OOM) detected ---
# Reset per-order logs: one clean, one silently killed (no crash keyword, no SUMMARY)
cat > "$FAKE_LOG/make-composite-2-2.1.m4.1.2.1.1.2.1.1.log" <<'EOF'
make_gamma0_composite: 2.1.m4.1.2.1.1.2.1.1 processed
SUMMARY dim=2 written=1 skipped=0
All done.
EOF
cat > "$FAKE_LOG/make-composite-2-2.2.m8.2.4.1.2.4.1.1.log" <<'EOF'
make_gamma0_composite: 2.2.m8.2.4.1.2.4.1.1 processing...
Killed
EOF
# No SUMMARY and no recognized crash keyword (OOM killer just prints "Killed")
FIXED_SILENT=$(phase1_fixed)
assert_eq "fixed Phase 1 returns PARTIAL when per-order log has no SUMMARY (silent kill)" \
    "PARTIAL" "$FIXED_SILENT"

echo ""
echo "PASS=$PASS  FAIL=$FAIL"
[[ $FAIL -eq 0 ]] || exit 1
