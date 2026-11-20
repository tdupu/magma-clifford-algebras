#!/usr/bin/env bash
# test-296-stuck-tier-warns.sh
#
# Unit-tests the #296 tiered stuck-worker WARN logic in dispatch.sh.
#
# Pre-#296: detect_orphans_and_stuck() emits log_warn EVERY poll cycle for any
# worker past the 6h threshold — up to ~288 identical WARNs / 24h.
#
# Post-#296: WARN only when the worker first crosses a tier boundary.
# Tiers (hours since start): 6, 12, 16, 20, 24, 28, 32, … (first jump 6h, then
# every 4h). Per-PID sidecar at $DISPATCH_DIR/stuck-tiers/<pid> stores the
# last-WARN'd tier. reap_workers removes the sidecar on worker exit.
#
# We test the stuck_tier_for_age helper directly (no daemon needed) and
# verify the sidecar-based "don't repeat" behavior by sourcing dispatch.sh
# functions into a synthetic environment.
#
# Run from magma/test/:  bash test-296-stuck-tier-warns.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

pass=0
fail=0

if [[ ! -f "$DISPATCH_SH" ]]; then
    echo "SKIP: $DISPATCH_SH not found"
    exit 0
fi

# Bash syntax sanity check
if bash -n "$DISPATCH_SH" 2>/dev/null; then
    echo "0. dispatch.sh bash syntax OK ✓"
    (( pass++ ))
else
    echo "0. FAIL: bash -n reports syntax errors"
    bash -n "$DISPATCH_SH" 2>&1 | sed 's/^/    /'
    (( fail++ ))
    exit 1
fi

# Extract just the stuck_tier_for_age function definition to test it in
# isolation. We avoid sourcing the full dispatch.sh because it does heavy
# init (mkdir, settings load, etc.) — we just want the pure function.
TIER_FN=$(awk '
    /^stuck_tier_for_age\(\)/ {capture=1}
    capture {print}
    capture && /^}/ {capture=0; exit}
' "$DISPATCH_SH")

if [[ -z "$TIER_FN" ]]; then
    echo "FAIL: stuck_tier_for_age not found in dispatch.sh"
    exit 1
fi

# Evaluate the extracted function in this shell
eval "$TIER_FN"

# ─────────────────────────────────────────────────────────────────────────────
# (A) stuck_tier_for_age unit cases
# ─────────────────────────────────────────────────────────────────────────────
check_tier() {
    local age_sec=$1 expected=$2 label=$3
    local got
    got="$(stuck_tier_for_age "$age_sec")"
    if [[ "$got" == "$expected" ]]; then
        echo "A. $label: age=${age_sec}s → tier=${got} (expected ${expected}) ✓"
        (( pass++ ))
    else
        echo "A. FAIL $label: age=${age_sec}s → tier=${got} (expected ${expected})"
        (( fail++ ))
    fi
}

# Under threshold → tier 0 (no WARN)
check_tier 0                              0  "0s"
check_tier 3600                           0  "1h"
check_tier $(( 6 * 3600 - 1 ))            0  "just-under-6h"

# First tier: 6h
check_tier $(( 6 * 3600 ))                6  "exactly-6h"
check_tier $(( 8 * 3600 ))                6  "8h (between 6 and 12)"
check_tier $(( 12 * 3600 - 1 ))           6  "just-under-12h"

# Second tier: 12h
check_tier $(( 12 * 3600 ))               12 "exactly-12h"
check_tier $(( 14 * 3600 ))               12 "14h"

# 4-hour-spaced thereafter: 16, 20, 24, 28, 32
check_tier $(( 16 * 3600 ))               16 "16h"
check_tier $(( 18 * 3600 ))               16 "18h"
check_tier $(( 20 * 3600 ))               20 "20h"
check_tier $(( 24 * 3600 ))               24 "24h"
check_tier $(( 28 * 3600 ))               28 "28h"
check_tier $(( 32 * 3600 ))               32 "32h"
check_tier $(( 100 * 3600 ))              100 "100h (4h grid: 12 + 4*22 = 100)"

# ─────────────────────────────────────────────────────────────────────────────
# (B) Sidecar dedupe: simulate detect loop's "WARN only if current > last"
# ─────────────────────────────────────────────────────────────────────────────
TMP=$(mktemp -d -t stuck-tiers-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

PID=99999
SIDECAR="$TMP/$PID"

# Inline the dedupe core (matches detect_orphans_and_stuck logic)
should_warn() {
    local age_sec=$1 sidecar=$2
    local current last=0
    current="$(stuck_tier_for_age "$age_sec")"
    (( current == 0 )) && return 1
    if [[ -f "$sidecar" ]]; then
        last="$(cat "$sidecar" 2>/dev/null || echo 0)"
        [[ -z "$last" ]] && last=0
    fi
    if (( current > last )); then
        printf '%s\n' "$current" > "$sidecar"
        return 0
    fi
    return 1
}

# B1: first crossing 6h → WARN
if should_warn $(( 6 * 3600 + 60 )) "$SIDECAR"; then
    echo "B1. first 6h crossing → WARN (sidecar=$(cat "$SIDECAR")) ✓"
    (( pass++ ))
else
    echo "B1. FAIL: first 6h crossing did not WARN"
    (( fail++ ))
fi

# B2: still in 6h tier (age=8h) → no WARN
if should_warn $(( 8 * 3600 )) "$SIDECAR"; then
    echo "B2. FAIL: 8h re-emitted WARN despite same tier=6"
    (( fail++ ))
else
    echo "B2. 8h (same tier=6) → no WARN ✓"
    (( pass++ ))
fi

# B3: crossing into 12h tier → WARN
if should_warn $(( 12 * 3600 + 30 )) "$SIDECAR"; then
    echo "B3. 12h crossing → WARN (sidecar=$(cat "$SIDECAR")) ✓"
    (( pass++ ))
else
    echo "B3. FAIL: 12h crossing did not WARN"
    (( fail++ ))
fi

# B4: still in 12h tier (age=14h) → no WARN
if should_warn $(( 14 * 3600 )) "$SIDECAR"; then
    echo "B4. FAIL: 14h re-emitted WARN despite same tier=12"
    (( fail++ ))
else
    echo "B4. 14h (same tier=12) → no WARN ✓"
    (( pass++ ))
fi

# B5: 16h tier crossing → WARN
if should_warn $(( 16 * 3600 + 10 )) "$SIDECAR"; then
    echo "B5. 16h crossing → WARN (sidecar=$(cat "$SIDECAR")) ✓"
    (( pass++ ))
else
    echo "B5. FAIL: 16h crossing did not WARN"
    (( fail++ ))
fi

# B6: simulate 24h jump (e.g. detect loop didn't run for hours; we skip 20)
# Expected behavior: warns once at 24, sidecar updated to 24.
if should_warn $(( 24 * 3600 )) "$SIDECAR"; then
    if [[ "$(cat "$SIDECAR")" == "24" ]]; then
        echo "B6. 24h jump (skipping 20) → WARN, sidecar=24 ✓"
        (( pass++ ))
    else
        echo "B6. FAIL: WARN'd but sidecar=$(cat "$SIDECAR") (expected 24)"
        (( fail++ ))
    fi
else
    echo "B6. FAIL: 24h jump did not WARN"
    (( fail++ ))
fi

# B7: missing sidecar (e.g. cleaned up) but worker still stuck at 16h → WARN
# again — this is the "PID recycled" / "reaper purged it" case.
SIDECAR2="$TMP/77777"
if should_warn $(( 16 * 3600 )) "$SIDECAR2"; then
    if [[ "$(cat "$SIDECAR2")" == "16" ]]; then
        echo "B7. fresh sidecar (no prior tier) at 16h → WARN, sidecar=16 ✓"
        (( pass++ ))
    else
        echo "B7. FAIL: WARN'd but sidecar=$(cat "$SIDECAR2") (expected 16)"
        (( fail++ ))
    fi
else
    echo "B7. FAIL: fresh sidecar at 16h did not WARN"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (C) Sidecar cleanup line is present in reap_workers
# ─────────────────────────────────────────────────────────────────────────────
if grep -q 'rm -f "\$STUCK_TIERS_DIR/\$pid"' "$DISPATCH_SH"; then
    echo "C. reap_workers removes per-PID sidecar on worker exit ✓"
    (( pass++ ))
else
    echo "C. FAIL: reap_workers does not clean up sidecar"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (D) STUCK_TIERS_DIR constant defined near top of file
# ─────────────────────────────────────────────────────────────────────────────
if grep -q '^STUCK_TIERS_DIR=' "$DISPATCH_SH"; then
    echo "D. STUCK_TIERS_DIR constant defined ✓"
    (( pass++ ))
else
    echo "D. FAIL: STUCK_TIERS_DIR constant missing"
    (( fail++ ))
fi

echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
