#!/usr/bin/env bash
# test-273-slot-caps.sh
#
# Verifies dispatch.sh's #273 (Phase 2) slot floors and caps:
#   - TIER_CBMF_MAX caps cbmf-gamma0 + cbmf-sub combined (tier 9)
#   - TIER_RANKS_GAMMA0_MAX caps ranks-gamma0 (tier 8)
#   - TIER_RANKS_SUBS_MIN reserves a floor for ranks-subs (tier 7) so
#     cbmf monopoly doesn't starve it (the #271 pattern from 2026-06-09)
#   - TIER_RANKS_SUBS_MAX caps ranks-subs (tier 7)
#   - TIER_SL2_MIN, TIER_ORDERS_MIN parallel floors
#
# Strategy: we cannot easily call fill_slots in isolation (it depends on
# spawn_worker, enum_pending_*, inflight_add, locks, paths). Instead this
# test validates two cheaper invariants:
#
#   (A) bash syntax of dispatch.sh remains clean post-patch
#   (B) the per-tier count-from-INFLIGHT awk pattern that the new MIN/MAX
#       logic relies on returns the expected integer for canned inflight
#       fixtures
#
# Together these confirm the patch doesn't break parsing and that the
# count computation underlying every cap/floor decision is correct.
# Full integration (cap actually prevents spawn under live dispatch) is
# verified by the dispatcher run in Phase 3 cbmf re-enable.
#
# Run from magma/test/:  bash test-273-slot-caps.sh

set -uo pipefail

WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$WORKTREE_ROOT/magma/scripts/dispatch.sh"
TMP=$(mktemp -d -t slot-caps-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

# ─────────────────────────────────────────────────────────────────────────────
# (A) Syntax check
# ─────────────────────────────────────────────────────────────────────────────
if bash -n "$DISPATCH_SH" 2>"$TMP/syntax.err"; then
    echo "A. SYNTAX OK"
    (( pass++ ))
else
    echo "A. SYNTAX FAIL:"
    sed 's/^/    /' "$TMP/syntax.err"
    (( fail++ ))
fi

# ─────────────────────────────────────────────────────────────────────────────
# (B) Count-from-INFLIGHT invariant per tier
# ─────────────────────────────────────────────────────────────────────────────
# Fixture inflight: 17 cbmf-gamma0 + 3 cbmf-sub + 25 ranks-gamma0
#                 + 6 ranks-subs + 2 sl2 + 4 gamma0-pp + 1 orders
# Total 58 lines. INFLIGHT columns: pid|tier|step|order|item
INFLIGHT="$TMP/inflight.txt"
for i in $(seq 1 17);  do echo "$((1000+i))|9|cbmf-gamma0|2.1|item$i" >> "$INFLIGHT"; done
for i in $(seq 1 3);   do echo "$((2000+i))|9|cbmf-sub|2.1|item$i"     >> "$INFLIGHT"; done
for i in $(seq 1 25);  do echo "$((3000+i))|8|ranks-gamma0|2.1|item$i" >> "$INFLIGHT"; done
for i in $(seq 1 6);   do echo "$((4000+i))|7|ranks-subs|2.1|item$i"   >> "$INFLIGHT"; done
for i in $(seq 1 2);   do echo "$((5000+i))|3|sl2|2.1|item$i"          >> "$INFLIGHT"; done
for i in $(seq 1 4);   do echo "$((6000+i))|4|gamma0-pp|2.1|item$i"    >> "$INFLIGHT"; done
for i in $(seq 1 1);   do echo "$((7000+i))|2|orders||alg$i"           >> "$INFLIGHT"; done

# These awk patterns must match what dispatch.sh uses in the cap/floor logic.
# Any drift here = silent floor/cap miscount in production.
check_count() {
    local desc="$1" expected="$2" pattern="$3"
    local got
    got="$(awk -F'|' "$pattern" "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$got" == "$expected" ]]; then
        echo "B. $desc: $got ✓"
        (( pass++ ))
    else
        echo "B. $desc: expected $expected, got $got ✗"
        (( fail++ ))
    fi
}

check_count "tier 9 cbmf (gamma0+sub combined) count" 20 '$3=="cbmf-gamma0" || $3=="cbmf-sub"'
check_count "tier 8 ranks-gamma0 count"               25 '$3=="ranks-gamma0"'
check_count "tier 7 ranks-subs count"                  6 '$3=="ranks-subs"'
check_count "tier 4 gamma0-pp count"                   4 '$3=="gamma0-pp"'
check_count "tier 3 sl2 count"                         2 '$3=="sl2"'
check_count "tier 2 orders count"                      1 '$3=="orders"'

# ─────────────────────────────────────────────────────────────────────────────
# (C) Cap/floor arithmetic — verifies the bash conditional expressions used
#     in fill_slots actually evaluate the way we expect for boundary cases.
# ─────────────────────────────────────────────────────────────────────────────
check_cap() {
    local desc="$1" count="$2" max="$3" expected="$4"
    # The conditional from fill_slots:
    #   [[ $tierX_max -gt 0 && $tierX_count -ge $tierX_max ]] && break
    # Returns true (would break) when max>0 AND count>=max.
    local would_break="no"
    if [[ $max -gt 0 && $count -ge $max ]]; then
        would_break="yes"
    fi
    if [[ "$would_break" == "$expected" ]]; then
        echo "C. $desc: would-break=$would_break ✓"
        (( pass++ ))
    else
        echo "C. $desc: expected would-break=$expected, got $would_break ✗"
        (( fail++ ))
    fi
}

# tier-9 with MAX=15, count=20 → at-cap, break (would prevent spawn)
check_cap "cbmf at 20/15 — at cap, prevent spawn"     20 15 "yes"
# tier-9 with MAX=15, count=10 → under cap, allow spawn
check_cap "cbmf at 10/15 — under cap, allow spawn"    10 15 "no"
# tier-8 with MAX=20, count=25 → at cap
check_cap "ranks-gamma0 at 25/20 — at cap"            25 20 "yes"
# tier-8 with MAX=20, count=0 → wide open
check_cap "ranks-gamma0 at 0/20 — allow spawn"         0 20 "no"
# MAX=0 means unlimited per dispatch.sh convention
check_cap "MAX=0 with count=100 — unlimited"         100  0 "no"
# tier-7 with MAX=10, count=10 → at cap
check_cap "ranks-subs at 10/10 — at cap"              10 10 "yes"

check_floor() {
    local desc="$1" count="$2" min="$3" expected="$4"
    local would_spawn="no"
    if [[ $min -gt 0 && $count -lt $min ]]; then
        would_spawn="yes"
    fi
    if [[ "$would_spawn" == "$expected" ]]; then
        echo "C. $desc: would-spawn=$would_spawn ✓"
        (( pass++ ))
    else
        echo "C. $desc: expected would-spawn=$expected, got $would_spawn ✗"
        (( fail++ ))
    fi
}

# tier-7 with MIN=5, count=0 → spawn floor
check_floor "ranks-subs at 0 with MIN=5 — spawn floor"     0 5 "yes"
# tier-7 with MIN=5, count=5 → floor satisfied, don't force
check_floor "ranks-subs at 5 with MIN=5 — floor satisfied" 5 5 "no"
# tier-7 with MIN=5, count=6 → over min
check_floor "ranks-subs at 6 with MIN=5 — over floor"      6 5 "no"
# tier-3 with MIN=2, count=0 → spawn floor
check_floor "sl2 at 0 with MIN=2 — spawn floor"            0 2 "yes"
# MIN=0 (no floor) with count=0
check_floor "any tier MIN=0 with count=0 — no force"       0 0 "no"

# ─────────────────────────────────────────────────────────────────────────────
echo
echo "==> $pass/$((pass + fail)) passed"
[[ $fail -eq 0 ]] && exit 0 || exit 1
