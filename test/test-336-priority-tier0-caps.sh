#!/usr/bin/env bash
# test-336-priority-tier0-caps.sh
#
# Regression test: tier-0 priority entries must not bypass
# TIER_RANKS_GAMMA0_MAX or TIER_CBMF_MAX.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH_SH="$SCRIPT_DIR/../scripts/dispatch.sh"

if [[ ! -f "$DISPATCH_SH" ]]; then
  echo "SKIP: dispatch.sh not found at $DISPATCH_SH"
  exit 0
fi

root="$(mktemp -d -t test-336-priority-caps-XXXXXX)"
cleanup() { rm -rf "$root"; }
trap cleanup EXIT

order="3.1_2.m64.32.16.1.4.2.1.1"
sl2_alg="3.1_2"
g0_a="$order.12.5"
g0_b="$order.13.1"
g0_pp_missing="$order.5.1"
g0_comp="$order.10.1"

mkdir -p "$root/DATA/sl2" "$root/DATA/gamma0/$order" "$root/DATA/cbmf_gamma0_eigenforms/$order"
mkdir -p "$root/dispatch/locks" "$root/dispatch/logs" "$root/dispatch/error-counts"
touch "$root/DATA/sl2/$sl2_alg"
touch "$root/dispatch/history.log" "$root/dispatch/inflight.txt"

# Gamma0 schema: field 6 is homological_rank. Positive rank keeps cbmf pending.
printf '[]|[]|g0a|[]|[]|1|12|%s|12|12|[]|[]|12|%s|0|[]|0.0\n' "$g0_a" "$order" > "$root/DATA/gamma0/$order/$g0_a"
printf '[]|[]|g0b|[]|[]|1|13|%s|13|13|[]|[]|13|%s|0|[]|0.0\n' "$g0_b" "$order" > "$root/DATA/gamma0/$order/$g0_b"

export DISPATCH_DIR="$root/dispatch"
export DATA_DIR="$root/DATA"
export INFLIGHT="$root/dispatch/inflight.txt"
export HISTORY="$root/dispatch/history.log"
export LOCKS_DIR="$root/dispatch/locks"
export PRIORITY="$root/dispatch/priority.conf"

# shellcheck source=/dev/null
source "$DISPATCH_SH" 2>/dev/null

DISPATCH_DIR="$root/dispatch"
DATA_DIR="$root/DATA"
INFLIGHT="$root/dispatch/inflight.txt"
HISTORY="$root/dispatch/history.log"
LOCKS_DIR="$root/dispatch/locks"
PRIORITY="$root/dispatch/priority.conf"
DISPATCH_EXCLUDE_ORDERS=""
MAX_ITEM_ERRORS=3

SPAWN_LOG="$root/spawn.log"
spawn_worker() {
  local _tier="$1" _step="$2" _order="$3" _item="$4" _do_over="$5"
  printf '%s|%s|%s|%s\n' "$_step" "$_order" "$_item" "$_do_over" >> "$SPAWN_LOG"
  return 0
}

pass=0
fail=0
check_pass() { echo "  PASS: $1"; pass=$((pass + 1)); }
check_fail() { echo "  FAIL: $1${2:+ - $2}"; fail=$((fail + 1)); }

if bash -n "$DISPATCH_SH" 2>/dev/null; then
  check_pass "dispatch.sh parses cleanly"
else
  check_fail "dispatch.sh parses cleanly"
fi

TIER_RANKS_GAMMA0_MAX=1
TIER_CBMF_MAX=1

printf '999|8|ranks-gamma0|%s|existing|0\n' "$order" > "$INFLIGHT"
printf 'step=ranks-gamma0 order=%s item=%s do_over=true\n' "$order" "$g0_a" > "$PRIORITY"
: > "$SPAWN_LOG"
drain_priority_queue 10 >/dev/null 2>/dev/null
if [[ ! -s "$SPAWN_LOG" ]] && grep -q "$g0_a" "$PRIORITY"; then
  check_pass "ranks-gamma0 at cap is kept and not spawned"
else
  check_fail "ranks-gamma0 at cap is kept and not spawned" \
             "spawn=$(cat "$SPAWN_LOG" 2>/dev/null) priority=$(cat "$PRIORITY" 2>/dev/null)"
fi

: > "$INFLIGHT"
printf 'step=ranks-gamma0 order=%s item=%s do_over=true\n' "$order" "$g0_a" > "$PRIORITY"
: > "$SPAWN_LOG"
drain_priority_queue 10 >/dev/null 2>/dev/null
if grep -q "ranks-gamma0|$order|$g0_a|true" "$SPAWN_LOG" && ! grep -q "$g0_a" "$PRIORITY" 2>/dev/null; then
  check_pass "ranks-gamma0 under cap is spawned and popped"
else
  check_fail "ranks-gamma0 under cap is spawned and popped" \
             "spawn=$(cat "$SPAWN_LOG" 2>/dev/null) priority=$(cat "$PRIORITY" 2>/dev/null)"
fi

: > "$INFLIGHT"
{
  printf 'step=ranks-gamma0 order=%s item=%s do_over=true\n' "$order" "$g0_a"
  printf 'step=ranks-gamma0 order=%s item=%s do_over=true\n' "$order" "$g0_b"
} > "$PRIORITY"
: > "$SPAWN_LOG"
drain_priority_queue 10 >/dev/null 2>/dev/null
if [[ "$(wc -l < "$SPAWN_LOG" | tr -d ' ')" == "1" ]] && grep -q "$g0_b" "$PRIORITY"; then
  check_pass "ranks-gamma0 per-pass spawns respect cap"
else
  check_fail "ranks-gamma0 per-pass spawns respect cap" \
             "spawn=$(cat "$SPAWN_LOG" 2>/dev/null) priority=$(cat "$PRIORITY" 2>/dev/null)"
fi

printf '888|9|cbmf-gamma0|%s|existing|0\n' "$order" > "$INFLIGHT"
printf 'step=cbmf-gamma0 order=%s item=%s do_over=true\n' "$order" "$g0_a" > "$PRIORITY"
: > "$SPAWN_LOG"
drain_priority_queue 10 >/dev/null 2>/dev/null
if [[ ! -s "$SPAWN_LOG" ]] && grep -q "$g0_a" "$PRIORITY"; then
  check_pass "cbmf at cap is kept and not spawned"
else
  check_fail "cbmf at cap is kept and not spawned" \
             "spawn=$(cat "$SPAWN_LOG" 2>/dev/null) priority=$(cat "$PRIORITY" 2>/dev/null)"
fi

: > "$INFLIGHT"
printf 'step=cbmf-gamma0 order=%s item=%s do_over=true\n' "$order" "$g0_a" > "$PRIORITY"
: > "$SPAWN_LOG"
drain_priority_queue 10 >/dev/null 2>/dev/null
if grep -q "cbmf-gamma0|$order|$g0_a|true" "$SPAWN_LOG" && ! grep -q "$g0_a" "$PRIORITY" 2>/dev/null; then
  check_pass "cbmf under cap is spawned and popped"
else
  check_fail "cbmf under cap is spawned and popped" \
             "spawn=$(cat "$SPAWN_LOG" 2>/dev/null) priority=$(cat "$PRIORITY" 2>/dev/null)"
fi

: > "$INFLIGHT"
printf 'step=gamma0-comp order=%s item=matrix=[[10,0],[0,1]] pp_a=%s pp_b=%s\n' \
       "$order" "$g0_pp_missing" "$g0_a" > "$PRIORITY"
: > "$SPAWN_LOG"
drain_priority_queue 10 >/dev/null 2>/dev/null
if [[ ! -s "$SPAWN_LOG" ]] && grep -q "pp_a=$g0_pp_missing" "$PRIORITY"; then
  check_pass "gamma0-comp priority with missing pp prereq is kept and not spawned"
else
  check_fail "gamma0-comp priority with missing pp prereq is kept and not spawned" \
             "spawn=$(cat "$SPAWN_LOG" 2>/dev/null) priority=$(cat "$PRIORITY" 2>/dev/null)"
fi

touch "$root/DATA/gamma0/$order/$g0_pp_missing"
: > "$SPAWN_LOG"
drain_priority_queue 10 >/dev/null 2>/dev/null
if grep -q "gamma0-comp|$order|matrix=\\[\\[10,0\\],\\[0,1\\]\\]|false" "$SPAWN_LOG" \
   && ! grep -q "pp_a=$g0_pp_missing" "$PRIORITY" 2>/dev/null; then
  check_pass "gamma0-comp priority spawns after pp prereq exists"
else
  check_fail "gamma0-comp priority spawns after pp prereq exists" \
             "spawn=$(cat "$SPAWN_LOG" 2>/dev/null) priority=$(cat "$PRIORITY" 2>/dev/null)"
fi

echo
echo "test-336-priority-tier0-caps.sh: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
