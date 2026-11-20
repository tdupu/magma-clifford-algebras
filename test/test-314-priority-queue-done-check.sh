#!/usr/bin/env bash
# test-314-priority-queue-done-check.sh
#
# Regression suite for #314: drain_priority_queue now calls the appropriate
# done-predicate per step before spawning a worker. Before #314, manual
# priority-queue items with already-completed targets spawned a worker that
# spent ~4 min in Magma startup just to emit DISPATCH: SKIP reason=exists.
#
# Done-predicate coverage (all return 0 when "done"; we use `&& continue`):
#   subs           — subs_index_done
#   sl2            — [[ -f $DATA_DIR/sl2/<order> ]]
#   orders         — !is_pending_orders_algebra (returns 0 when pending; we
#                    continue if NOT pending, i.e. already done)
#   ranks-gamma0   — gamma0_has_ranks
#   ranks-subs     — sub_has_ranks
#   cbmf-gamma0    — cbmf_gamma0_done
#   cbmf-sub       — cbmf_sub_done
#   gamma0-pp/comp — FAIL OPEN (TODO; matrix-string items need SMC label
#                    derivation which is expensive in shell; tracked as a
#                    follow-up)
#
# Structural + behavioral tests; no Magma invocation.
# Run from magma/test/:  bash test-314-priority-queue-done-check.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

pass=0
fail=0

check_pass() { echo "  PASS: $1"; (( pass++ )) || true; }
check_fail() { echo "  FAIL: $1${2:+ — $2}"; (( fail++ )) || true; }

# Bash syntax sanity
if ! bash -n "$DISPATCH_SH" 2>/dev/null; then
    echo "FAIL: dispatch.sh syntax error"
    bash -n "$DISPATCH_SH" 2>&1 | sed 's/^/  /'
    exit 1
fi

# ── T1-T8: drain_priority_queue body contains the done-check for each step ───
drain_body=$(awk '/^drain_priority_queue\(\)/,/^}/' "$DISPATCH_SH")

# T1 — subs case calls subs_index_done
if echo "$drain_body" | grep -q 'subs_index_done "$order" "$idx" && continue'; then
    check_pass "T1: subs case calls subs_index_done"
else
    check_fail "T1: subs case calls subs_index_done"
fi

# T2 — sl2 case checks DATA_DIR/sl2/<order>
if echo "$drain_body" | grep -q '\[\[ -f "$DATA_DIR/sl2/$order" \]\] && continue'; then
    check_pass "T2: sl2 case checks DATA_DIR/sl2/<order>"
else
    check_fail "T2: sl2 case checks DATA_DIR/sl2/<order>"
fi

# T3 — orders case calls is_pending_orders_algebra (NEGATED)
if echo "$drain_body" | grep -q 'is_pending_orders_algebra "$order" || continue'; then
    check_pass "T3: orders case calls is_pending_orders_algebra (negated for skip-if-done)"
else
    check_fail "T3: orders case calls is_pending_orders_algebra (negated for skip-if-done)"
fi

# T4 — ranks-gamma0 case calls gamma0_has_ranks
if echo "$drain_body" | grep -q 'gamma0_has_ranks "$order" "$item" && continue'; then
    check_pass "T4: ranks-gamma0 case calls gamma0_has_ranks"
else
    check_fail "T4: ranks-gamma0 case calls gamma0_has_ranks"
fi

# T5 — ranks-subs case calls sub_has_ranks
if echo "$drain_body" | grep -q 'sub_has_ranks "$order" "$item" && continue'; then
    check_pass "T5: ranks-subs case calls sub_has_ranks"
else
    check_fail "T5: ranks-subs case calls sub_has_ranks"
fi

# T6 — cbmf-gamma0 case calls cbmf_gamma0_done
if echo "$drain_body" | grep -q 'cbmf_gamma0_done "$order" "$item" && continue'; then
    check_pass "T6: cbmf-gamma0 case calls cbmf_gamma0_done"
else
    check_fail "T6: cbmf-gamma0 case calls cbmf_gamma0_done"
fi

# T7 — cbmf-sub case calls cbmf_sub_done
if echo "$drain_body" | grep -q 'cbmf_sub_done "$order" "$item" && continue'; then
    check_pass "T7: cbmf-sub case calls cbmf_sub_done"
else
    check_fail "T7: cbmf-sub case calls cbmf_sub_done"
fi

# T8 — gamma0-pp|gamma0-comp falls open with a TODO marker
if echo "$drain_body" | grep -q 'gamma0-pp|gamma0-comp)' \
   && echo "$drain_body" | grep -qE 'TODO|FAIL OPEN|fail open'; then
    check_pass "T8: gamma0-pp/gamma0-comp fall open with TODO marker"
else
    check_fail "T8: gamma0-pp/gamma0-comp fall open with TODO marker"
fi

# ── T9: behavioral — done-predicate is invoked before spawn_worker ───────────
# Synthetic priority.conf with a subs item whose subs_index_done returns true;
# stub spawn_worker to record whether it was called.
ROOT="$(mktemp -d)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

mkdir -p "$ROOT/DATA/subgroups/2.1.test/" "$ROOT/dispatch" "$ROOT/dispatch/locks"
# Seed: subs_index_done returns true for index=12
touch "$ROOT/DATA/subgroups/2.1.test/2.1.test.12.aBcD1z"

# Synthetic priority.conf — both DONE and NOT-DONE items
PRIORITY_FILE="$ROOT/dispatch/priority.conf"
{
    printf 'step=subs order=2.1.test item=index=12\n'   # done; should be skipped
    printf 'step=subs order=2.1.test item=index=20\n'   # not done; should spawn
} > "$PRIORITY_FILE"

INFLIGHT_FILE="$ROOT/dispatch/inflight.txt"
> "$INFLIGHT_FILE"

# Source dispatch.sh function defs (last-line guard prevents main loop).
# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

# Override env to point at synthetic root
DATA_DIR="$ROOT/DATA"
DISPATCH_DIR="$ROOT/dispatch"
PRIORITY="$ROOT/dispatch/priority.conf"
INFLIGHT="$ROOT/dispatch/inflight.txt"
HISTORY="$ROOT/dispatch/history.log"
LOCKS_DIR="$ROOT/dispatch/locks"

# Track spawn invocations
SPAWN_LOG="$ROOT/spawn.log"
> "$SPAWN_LOG"
spawn_worker() {
    local tier="$1" step="$2" order="$3" item="$4"
    printf '%s|%s|%s|%s\n' "$tier" "$step" "$order" "$item" >> "$SPAWN_LOG"
    return 0
}
# Override item_inflight (we don't want it interfering with the test)
item_inflight() { return 1; }

# Drain
drain_priority_queue 10 >/dev/null

# Validate: exactly one spawn, and it's for index=20 (the not-done item).
spawn_count=$(wc -l < "$SPAWN_LOG" | tr -d ' ')
if [[ "$spawn_count" -eq 1 ]]; then
    if grep -q '^0|subs|2.1.test|index=20$' "$SPAWN_LOG"; then
        check_pass "T9: drain skipped done item (index=12), spawned not-done item (index=20)"
    else
        check_fail "T9: drain spawned exactly 1 item but it was the wrong one" \
                   "got: $(cat "$SPAWN_LOG")"
    fi
else
    check_fail "T9: drain spawned exactly 1 item (the not-done one)" \
               "spawn_count=$spawn_count log:$(cat "$SPAWN_LOG" | tr '\n' ' ')"
fi

echo ""
echo "test-314-priority-queue-done-check.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
