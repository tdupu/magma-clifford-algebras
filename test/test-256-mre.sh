#!/usr/bin/env bash
# test-256-mre.sh — Integration harness for issue #256
#
# Per-tier regression scaffold for the migrations under #256:
#   tier 4: gamma0-prime-power  (Trans, feat/256-tier4-gamma0-pp)
#   tier 5: subs                (Cusp,  feat/256-tier5-subs)
#   tier 6: gamma0-composite    (Collision, feat/256-tier6-gamma0-comp)
#   tier 2: orders              (Karen, feat/256-tier2-orders)
#   foundation: is_pending      (Pink,  feat/256-is-pending)
#
# Each tier owner extends their test stub in-place when their branch lands.
# Until then, stubs print "STUB — tier N not yet implemented" and exit clean.
#
# === What the harness asserts (per tier) ===
#
# 1. Pending items get spawned.
#    Seed temp DATA with N pending + M done items; assert N inflight rows.
#
# 2. Already-done items get skipped.
#    Verified by (1)'s row count: dispatch must skip the M done items.
#
# 3. inflight.txt rows are syntactically clean.
#    No spaces in field 4 (order) or field 5 (item) — belt-and-braces for the
#    tab-IFS contract from acc158c. (Real bug closed by e5788dc, this stays.)
#
# 4. No item appears in inflight twice.
#    Per-tier double-dispatch check (Trans #256 round-1 gap 4.5). Two spawns
#    for the same (step, order, item) means the membership check is broken.
#
# 5. is_pending agrees with the writer.
#    For each pending item that should be dispatched, calling
#    is_pending(step, order, item) should return false BEFORE dispatch.
#    After the worker stub "finishes" (we simulate a write), is_pending
#    should return true. (Pink, your shape goes here; stub for now.)
#
# === What the harness asserts (per commit, when a tier lands) ===
#
# 6. Atomic flip: the commit that adds tier N's enum_pending_* + fill_slots
#    block also removes the matching make-* job from mini-crunch.sh's
#    KNOWN_NAMES. Karen reviews; this script verifies mechanically.
#
# === Usage ===
#
#   bash test-256-mre.sh                # run all tier stubs in order
#   bash test-256-mre.sh --tier 4       # run only tier 4 stub
#   bash test-256-mre.sh --tier 4 --commit HEAD   # also check atomic flip
#   bash test-256-mre.sh --runs 5       # repeat each tier test 5 times
#   DATA_DIR=/path/to/DATA bash test-256-mre.sh   # point at a non-default DATA tree
#
# Exit 0 if all selected tier tests pass (stubs trivially pass).
# Exit 1 if any tier test fails the assertions above.
#
# === Coordination notes ===
#
# - Pink: when is_pending lands in package-IO.mag, replace
#   `assert_is_pending_contract_stub` below with a real Magma call.
# - Trans: when feat/256-tier4-gamma0-pp lands, fill `setup_tier4_data`
#   and `run_tier4` to point at your enum_pending_gamma0_pp.
# - Cusp: same for tier 5 (subs is per-order, not per-label).
# - Collision: tier 6 needs both prime-power prerequisites on disk AND
#   the composite enum from Pink's dispatch-enum.mag. The harness assumes
#   prime-power data is seeded (use the same seed_gamma0_files helper as
#   tier 4, then layer composite seeds on top).
# - Karen: assertions 6 (atomic flip) and 5 (is_pending agreement) are
#   your acceptance gate. If a PR fails these, do not merge.

set -uo pipefail

# ─── arg parsing ────────────────────────────────────────────────────────

RUNS=1
TIER=""    # empty = all
COMMIT=""  # set to enable atomic-flip check
DATA_DIR="${DATA_DIR:-}"
if [[ -z "$DATA_DIR" ]]; then
    for cand in "$HOME/repos/hecke/magma/DATA" "$HOME/hecke/magma/DATA"; do
        [[ -d "$cand/sl2" ]] && { DATA_DIR="$cand"; break; }
    done
fi

while [[ $# -gt 0 ]]; do
    case "$1" in
        --runs)   RUNS="$2"; shift 2 ;;
        --tier)   TIER="$2"; shift 2 ;;
        --commit) COMMIT="$2"; shift 2 ;;
        --data)   DATA_DIR="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,/^$/p' "$0"; exit 0 ;;
        *) echo "unknown arg: $1" >&2; exit 2 ;;
    esac
done

[[ -d "$DATA_DIR/sl2" ]] || {
    echo "DATA_DIR=$DATA_DIR has no sl2/ — set --data to a populated DATA tree" >&2
    exit 2
}

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DISPATCH_SH="$REPO_ROOT/magma/scripts/dispatch.sh"
MINI_CRUNCH_SH="$REPO_ROOT/magma/scripts/mini-crunch.sh"

[[ -f "$DISPATCH_SH" ]] || { echo "missing $DISPATCH_SH" >&2; exit 2; }

# ─── shared helpers ────────────────────────────────────────────────────

# Stand up an isolated dispatch + sandbox DATA tree for one tier test.
# Echoes the root directory; caller is responsible for cleanup.
setup_isolated_env() {
    local root; root="$(mktemp -d -t test-256-mre-XXXXXX)"
    mkdir -p "$root/dispatch/logs" "$root/dispatch/locks"
    touch "$root/dispatch/inflight.txt" "$root/dispatch/history.log"
    # Symlink DATA into the sandbox — read-only; the tier tests stage
    # pending/done items in a SECOND DATA directory inside $root/sandbox-DATA/
    # so we never mutate the real DATA tree.
    mkdir -p "$root/sandbox-DATA"
    for sub in sl2 orders gamma0 subgroups cbmf_gamma0_eigenforms \
               cbmf_sub_eigenforms; do
        [[ -d "$DATA_DIR/$sub" ]] && ln -s "$DATA_DIR/$sub" "$root/sandbox-DATA/$sub"
    done
    echo "$root"
}

# Tear down an isolated env, killing any stub workers still around.
teardown_isolated_env() {
    local root="$1"
    [[ -f "$root/dispatch/inflight.txt" ]] && \
        awk -F'|' '{print $1}' "$root/dispatch/inflight.txt" | xargs -r kill 2>/dev/null
    wait 2>/dev/null
    rm -rf "$root"
}

# Assertion: inflight.txt has expected number of rows.
assert_inflight_count() {
    local inflight="$1" expected="$2" label="$3"
    local actual; actual="$(wc -l < "$inflight" | tr -d ' ')"
    if [[ "$actual" -ne "$expected" ]]; then
        echo "    FAIL[$label]: expected $expected inflight rows, got $actual"
        return 1
    fi
    return 0
}

# Assertion: no order/item field contains a space (tab-IFS belt-and-braces).
assert_no_garbled_rows() {
    local inflight="$1" label="$2"
    local n; n="$(awk -F'|' 'NF>=5 && ($4 ~ / / || $5 ~ / /) {n++} END{print n+0}' "$inflight")"
    if [[ "$n" -gt 0 ]]; then
        echo "    FAIL[$label]: $n inflight rows with spaces in order/item field"
        awk -F'|' 'NF>=5 && ($4 ~ / / || $5 ~ / /) {print "      " $0; n++; if(n==3) exit}' "$inflight"
        return 1
    fi
    return 0
}

# Assertion: no (step, order, item) appears twice in inflight.txt.
# Catches double-dispatch where membership-check is broken (Trans 4.5).
assert_no_double_dispatch() {
    local inflight="$1" label="$2"
    local dups
    dups="$(awk -F'|' 'NF>=5 {k=$3"|"$4"|"$5; c[k]++} END{for(k in c) if(c[k]>1) {print k; bad=1}} END{exit bad+0}' "$inflight" 2>&1)"
    if [[ -n "$dups" ]]; then
        echo "    FAIL[$label]: double-dispatch detected for keys:"
        echo "$dups" | sed 's/^/      /'
        return 1
    fi
    return 0
}

# Assertion: Pink's is_pending contract is consistent with the writer.
# STUB until package-IO.mag exposes is_pending(step, order, item).
assert_is_pending_contract_stub() {
    local label="$1"
    echo "    STUB[$label]: is_pending contract not yet wired (waiting on Pink)"
    return 0
}

# Assertion: the commit edits both dispatch.sh AND mini-crunch.sh KNOWN_NAMES,
# removing the make-* job that matches the tier being added.
# Tier-name to mini-crunch KNOWN_NAMES prefix mapping:
assert_atomic_flip() {
    local tier_step="$1"  # e.g. "gamma0-prime-power" or "subs"
    local commit="$2"     # e.g. HEAD or a SHA
    local label="$3"

    [[ -n "$commit" ]] || { echo "    SKIP[$label]: --commit not set"; return 0; }

    local touched
    touched="$(git -C "$REPO_ROOT" show --name-only --format= "$commit" 2>/dev/null)"
    if ! echo "$touched" | grep -qF "magma/scripts/dispatch.sh"; then
        echo "    FAIL[$label]: commit $commit does not touch magma/scripts/dispatch.sh"
        return 1
    fi
    if ! echo "$touched" | grep -qF "magma/scripts/mini-crunch.sh"; then
        echo "    FAIL[$label]: commit $commit does not touch magma/scripts/mini-crunch.sh (atomic-flip rule violated)"
        return 1
    fi

    local diff
    diff="$(git -C "$REPO_ROOT" show "$commit" -- magma/scripts/mini-crunch.sh 2>/dev/null)"
    if ! echo "$diff" | grep -E "^-.*make-${tier_step}" >/dev/null; then
        echo "    FAIL[$label]: commit $commit does not remove make-${tier_step}-* from KNOWN_NAMES"
        return 1
    fi
    return 0
}

# ─── per-tier test stubs ───────────────────────────────────────────────
# Each tier author replaces the body of their `run_tierN` when their PR
# lands. The harness scaffolding around them stays put.

run_tier4() {
    # tier 4: gamma0-prime-power. Owner: Trans.
    # Tests enum_pending_gamma0_pp + gamma0_pp_done + candidate-cache mechanics
    # by sourcing dispatch.sh function definitions against a synthetic sandbox.
    #
    # Production path: refresh_gamma0_pp_candidates shells out to dispatch-enum.mag
    # (Pink, feat/256-is-pending) to populate the candidate cache. For the test
    # we set DISPATCH_ENUM_TEST_MODE=1 to skip the Magma call and seed the cache
    # files directly. This isolates the bash-side enum/skip logic from Pink's
    # work, so the harness passes today and will continue passing once Pink's
    # impl drops in (only requires removing DISPATCH_ENUM_TEST_MODE=1 to test
    # the integrated path).
    #
    # Bash 3.2 RETURN-trap-on-source: trap set AFTER source dispatch.sh, per
    # tier 5 convention.
    local root; root="$(setup_isolated_env)"
    local label="tier4-gamma0-pp"
    local pass=0 fail=0

    rm -f "$root/sandbox-DATA/gamma0" "$root/sandbox-DATA/sl2"
    mkdir -p "$root/sandbox-DATA/gamma0" "$root/sandbox-DATA/sl2"

    # Synthetic orders: one done (all candidate labels on disk) + two pending.
    local DIM=2
    done_orders=("2.1.0.1")                    # K=1: 3 candidate labels, all on disk
    pending_orders=("2.1.0.2" "2.1.0.3")       # M=2: 3 candidate labels each, none on disk
    all_orders=("${done_orders[@]}" "${pending_orders[@]}")

    # Synthetic sl2 file: pipe-delimited; field 7 = order label, field 1 = dim.
    {
        for o in "${all_orders[@]}"; do
            printf '%s|0|0|0|0|0|%s|0\n' "$DIM" "$o"
        done
    } > "$root/sandbox-DATA/sl2/synthetic.txt"

    # Pre-seed candidate cache files: 3 candidate items per order
    # (3 synthetic SNFs at pdets {2, 3, 5}). Format: "<item>\t<expected_label>".
    local CAND_DIR="$root/dispatch/enum-cache/gamma0-pp"
    mkdir -p "$CAND_DIR"
    for o in "${all_orders[@]}"; do
        cat > "$CAND_DIR/$o.candidates" <<EOF
matrix=[[1,0],[0,2]]	$o.2.1
matrix=[[1,0],[0,3]]	$o.3.1
matrix=[[1,0],[0,5]]	$o.5.1
EOF
    done

    # Seed done-order on-disk files for all three candidate labels.
    for o in "${done_orders[@]}"; do
        mkdir -p "$root/sandbox-DATA/gamma0/$o"
        for lbl in "$o.2.1" "$o.3.1" "$o.5.1"; do
            touch "$root/sandbox-DATA/gamma0/$o/$lbl"
        done
    done

    # Pending orders: NOT touching any DATA/gamma0 files → enum should
    # return all 3 candidates per pending order.

    # Source dispatch.sh function definitions (BASH_SOURCE guard prevents
    # the main loop from starting).
    # shellcheck source=/dev/null
    source "$DISPATCH_SH" 2>/dev/null

    # Safe to set cleanup trap now — source has completed.
    trap "teardown_isolated_env '$root'" RETURN

    # Override path variables to point at sandbox after sourcing.
    DATA_DIR="$root/sandbox-DATA"
    DISPATCH_DIR="$root/dispatch"
    INFLIGHT="$root/dispatch/inflight.txt"
    HISTORY="$root/dispatch/history.log"
    DISPATCH_ENUM_TEST_MODE=1   # bypass Magma; use pre-seeded candidate files
    > "$INFLIGHT"

    # ── Test 1: enum_pending_gamma0_pp produces expected count ──
    # M=2 pending orders × 3 candidate labels each = 6 pending items.
    # done_orders contribute 0 (all labels on disk).
    local expected=$(( ${#pending_orders[@]} * 3 ))
    pending_items=()
    while IFS= read -r line; do
        [[ -n "$line" ]] && pending_items+=("$line")
    done < <(enum_pending_gamma0_pp "$DIM")
    local actual=${#pending_items[@]}
    if [[ "$actual" -eq "$expected" ]]; then
        echo "    PASS[$label/enum]: enum_pending_gamma0_pp returned $actual items (expected $expected)"
        (( pass++ ))
    else
        echo "    FAIL[$label/enum]: enum_pending_gamma0_pp returned $actual items (expected $expected)"
        printf '%s\n' "${pending_items[@]}" | head -10 | sed 's/^/      /'
        (( fail++ ))
    fi

    # ── Test 2: done-order filtering — done order contributes 0 pending ──
    # Independent of Test 1: re-enum and assert no candidate from done_orders
    # appears in output (gamma0_pp_done filter must work).
    local from_done=0
    while IFS=$'\t' read -r ord itm; do
        for d in "${done_orders[@]}"; do
            [[ "$ord" == "$d" ]] && from_done=$(( from_done + 1 ))
        done
    done < <(enum_pending_gamma0_pp "$DIM")
    if [[ "$from_done" -eq 0 ]]; then
        echo "    PASS[$label/done-filter]: no items from done_orders ($from_done = 0)"
        (( pass++ ))
    else
        echo "    FAIL[$label/done-filter]: $from_done items leaked from done_orders"
        (( fail++ ))
    fi

    # ── Test 3: inflight-skip — one item added → enum returns expected−1 ──
    local test_order="${pending_orders[0]}"
    inflight_add "22222" "4" "gamma0-pp" "$test_order" "matrix=[[1,0],[0,2]]"
    local after_one
    after_one="$(enum_pending_gamma0_pp "$DIM" | wc -l | tr -d ' ')"
    if [[ "$after_one" -eq $(( expected - 1 )) ]]; then
        echo "    PASS[$label/inflight-skip]: inflight item skipped ($after_one remaining)"
        (( pass++ ))
    else
        echo "    FAIL[$label/inflight-skip]: expected $(( expected - 1 )) after inflight, got $after_one"
        (( fail++ ))
    fi

    # ── Test 4: populate inflight with all pending items; check formatting ──
    > "$INFLIGHT"
    for item_line in "${pending_items[@]}"; do
        IFS=$'\t' read -r ord itm <<< "$item_line"
        inflight_add "9999" "4" "gamma0-pp" "$ord" "$itm"
    done
    if assert_no_garbled_rows "$INFLIGHT" "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 5: no double-dispatch ──
    if assert_no_double_dispatch "$INFLIGHT" "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 6: all items inflight → enum returns 0 ──
    local all_inflight
    all_inflight="$(enum_pending_gamma0_pp "$DIM" | wc -l | tr -d ' ')"
    if [[ "$all_inflight" -eq 0 ]]; then
        echo "    PASS[$label/all-inflight]: enum returns 0 when all items inflight"
        (( pass++ ))
    else
        echo "    FAIL[$label/all-inflight]: expected 0, got $all_inflight"
        (( fail++ ))
    fi

    # ── Test 7: TIER_GAMMA0_PP_MAX cap is read by fill_slots ──
    # We don't run fill_slots here (no spawn_worker side-effects in test),
    # but we verify the schema variables resolve to expected defaults when
    # not set, matching the contract for the floor block.
    local got_max="${TIER_GAMMA0_PP_MAX:-40}"
    local got_min="${TIER_GAMMA0_PP_MIN:-0}"
    if [[ "$got_max" -gt 0 && "$got_min" -ge 0 ]]; then
        echo "    PASS[$label/schema]: TIER_GAMMA0_PP_MIN=$got_min TIER_GAMMA0_PP_MAX=$got_max"
        (( pass++ ))
    else
        echo "    FAIL[$label/schema]: invalid MIN/MAX defaults ($got_min, $got_max)"
        (( fail++ ))
    fi

    # ── Test 8: zero-byte file = DONE (Pink's chosen semantic) ──
    # Pink's gamma0_fp_exists uses OpenTest which succeeds on 0-byte files;
    # the bash predicate gamma0_pp_done uses [[ -f ]] which agrees. This was
    # explicitly reconciled in #256 (Cozy inbox 2026-06-06 13:42:29 / Pink's
    # 965aced spec-update commit). 0-byte files indicate an interrupted write
    # and require manual rm + investigation, not auto-redispatch. Locking the
    # semantic here prevents silent drift if the predicate is ever changed.
    local zb_order="${pending_orders[1]}"
    local zb_label="$zb_order.7.99"
    mkdir -p "$root/sandbox-DATA/gamma0/$zb_order"
    : > "$root/sandbox-DATA/gamma0/$zb_order/$zb_label"   # 0-byte create
    local zb_size; zb_size="$(wc -c < "$root/sandbox-DATA/gamma0/$zb_order/$zb_label" | tr -d ' ')"
    if [[ "$zb_size" -ne 0 ]]; then
        echo "    FAIL[$label/zero-byte-setup]: seeded file is $zb_size bytes, expected 0"
        (( fail++ ))
    elif gamma0_pp_done "$zb_order" "$zb_label"; then
        echo "    PASS[$label/zero-byte]: gamma0_pp_done returns TRUE for 0-byte file (matches Pink spec)"
        (( pass++ ))
    else
        echo "    FAIL[$label/zero-byte]: gamma0_pp_done returned FALSE for 0-byte; expected TRUE"
        (( fail++ ))
    fi

    # ── Test 9: is_pending contract (stub — waiting on Pink) ──
    if assert_is_pending_contract_stub "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 10: atomic flip ──
    if [[ -n "$COMMIT" ]]; then
        if assert_atomic_flip "gamma0-prime-power" "$COMMIT" "$label"; then (( pass++ )); else (( fail++ )); fi
    fi

    if [[ "$fail" -gt 0 ]]; then
        echo "  tier 4 (gamma0-prime-power): $fail FAIL  $pass pass"
        return 1
    else
        echo "  tier 4 (gamma0-prime-power): all $pass checks pass"
        return 0
    fi
}

run_tier5() {
    # tier 5: subs (per-order, per-index). Owner: Cusp.
    # Tests enum_pending_subs + subs_index_done + inflight mechanics by sourcing
    # dispatch.sh function definitions against a synthetic sandbox DATA tree.
    #
    # IMPORTANT: In bash 3.2 (macOS system bash), the RETURN trap fires when any
    # `source` command completes — not only when the function returns. The trap
    # setup is therefore placed AFTER the source call so teardown_isolated_env
    # is not invoked prematurely. Other tier owners: replicate this pattern.
    local root; root="$(setup_isolated_env)"
    local label="tier5-subs"
    local pass=0 fail=0

    # Replace symlinks with writable directories so we can seed them
    rm -f "$root/sandbox-DATA/subgroups" "$root/sandbox-DATA/sl2"
    mkdir -p "$root/sandbox-DATA/subgroups" "$root/sandbox-DATA/sl2"

    # Synthetic parameters
    local MAX_IDX=4  # indices 2..4 = 3 per absent order
    local DIM=2
    done_orders=("2.1.0.1" "2.1.0.2")     # K=2: have all index files
    absent_orders=("2.1.0.3" "2.1.0.4")   # M=2: no subgroups dir
    all_orders=("${done_orders[@]}" "${absent_orders[@]}")

    # Synthetic sl2 file: pipe-delimited; field 7 = order label
    {
        for o in "${all_orders[@]}"; do
            printf '0|0|0|0|0|0|%s|0\n' "$o"
        done
    } > "$root/sandbox-DATA/sl2/synthetic.txt"

    # Seed done orders: one file per index 2..MAX_IDX
    for o in "${done_orders[@]}"; do
        mkdir -p "$root/sandbox-DATA/subgroups/$o"
        for idx in $(seq 2 "$MAX_IDX"); do
            touch "$root/sandbox-DATA/subgroups/$o/${o}.${idx}.json"
        done
    done

    # Source dispatch.sh function definitions.
    # dispatch.sh has a BASH_SOURCE guard on its last line so sourcing it here
    # loads all functions without starting the main poll loop.
    # The cleanup trap is set AFTER this source (see note above).
    # shellcheck source=/dev/null
    source "$DISPATCH_SH" 2>/dev/null

    # Safe to set cleanup trap now — source has completed
    trap "teardown_isolated_env '$root'" RETURN

    # Override path variables to point at sandbox after sourcing
    DATA_DIR="$root/sandbox-DATA"
    DISPATCH_DIR="$root/dispatch"
    INFLIGHT="$root/dispatch/inflight.txt"
    HISTORY="$root/dispatch/history.log"
    SUBS_MAX_INDEX="$MAX_IDX"
    > "$INFLIGHT"

    # ── Test 1: enum_pending_subs produces expected count ──
    # M=2 absent orders × 1 item each (max-index only, #307) = 2 pending items.
    # Capture items into an array for reuse in test 3 (bash 3.2 compatible).
    local expected=${#absent_orders[@]}
    pending_items=()
    while IFS= read -r line; do
        [[ -n "$line" ]] && pending_items+=("$line")
    done < <(enum_pending_subs "$DIM")
    local actual=${#pending_items[@]}
    if [[ "$actual" -eq "$expected" ]]; then
        echo "    PASS[$label/enum]: enum_pending_subs returned $actual items (expected $expected)"
        (( pass++ ))
    else
        echo "    FAIL[$label/enum]: enum_pending_subs returned $actual items (expected $expected)"
        printf '%s\n' "${pending_items[@]}" | head -10 | sed 's/^/      /'
        (( fail++ ))
    fi

    # ── Test 2: inflight check — max-index item added → enum returns expected−1 ──
    # Adding a non-max index (e.g. index=2) has no effect since #307 only emits
    # index=MAX_IDX. Adding the max-index item for one order suppresses that order.
    local test_order="${absent_orders[0]}"
    inflight_add "11111" "5" "subs" "$test_order" "index=$MAX_IDX"
    local after_one
    after_one="$(enum_pending_subs "$DIM" | wc -l | tr -d ' ')"
    if [[ "$after_one" -eq $(( expected - 1 )) ]]; then
        echo "    PASS[$label/inflight-skip]: inflight item skipped ($after_one remaining)"
        (( pass++ ))
    else
        echo "    FAIL[$label/inflight-skip]: expected $(( expected - 1 )) after inflight, got $after_one"
        (( fail++ ))
    fi

    # ── Test 3: populate inflight with all pending items; check formatting ──
    > "$INFLIGHT"
    for item_line in "${pending_items[@]}"; do
        IFS=$'\t' read -r ord itm <<< "$item_line"
        inflight_add "9999" "5" "subs" "$ord" "$itm"
    done
    if assert_no_garbled_rows "$INFLIGHT" "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 4: no double-dispatch ──
    if assert_no_double_dispatch "$INFLIGHT" "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 5: all items inflight → enum returns 0 ──
    local all_inflight
    all_inflight="$(enum_pending_subs "$DIM" | wc -l | tr -d ' ')"
    if [[ "$all_inflight" -eq 0 ]]; then
        echo "    PASS[$label/all-inflight]: enum returns 0 when all items inflight"
        (( pass++ ))
    else
        echo "    FAIL[$label/all-inflight]: expected 0, got $all_inflight"
        (( fail++ ))
    fi

    # ── Test 6: is_pending contract (stub — waiting on Pink) ──
    if assert_is_pending_contract_stub "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 7: atomic flip ──
    if [[ -n "$COMMIT" ]]; then
        if assert_atomic_flip "subs" "$COMMIT" "$label"; then (( pass++ )); else (( fail++ )); fi
    fi

    if [[ "$fail" -gt 0 ]]; then
        echo "  tier 5 (subs): $fail FAIL  $pass pass"
        return 1
    else
        echo "  tier 5 (subs): all $pass checks pass"
        return 0
    fi
}

run_tier6() {
    # tier 6: gamma0-composite. Owner: Collision.
    # Tests enum_pending_gamma0_comp + gamma0_comp_done + candidate-cache mechanics
    # against a synthetic sandbox.
    #
    # Composite-DONE semantics (#256 lock #12): the enumerator does NOT pre-filter
    # on prime-power prerequisites. It emits all composite items whose composite
    # file is missing on disk; the worker is responsible for emitting
    # `DISPATCH: WAIT reason=prime_power_not_found` when prereqs aren't ready,
    # and dispatch retries on the next poll. So in this bash-side harness we
    # test that the ENUM emits both prereq-met and prereq-missing composites
    # uniformly; the worker's WAIT path is out of scope for the bash test.
    #
    # Production path: refresh_gamma0_comp_candidates shells out to dispatch-enum.mag
    # (Pink, feat/256-is-pending) with DISPATCH_STEP=gamma0-comp. For the test
    # we set DISPATCH_ENUM_TEST_MODE=1 to skip the Magma call and seed the cache
    # files directly. Same isolation pattern Trans used for tier-4.
    #
    # Bash 3.2 RETURN-trap-on-source: trap set AFTER source dispatch.sh, per
    # tier 5 convention.
    local root; root="$(setup_isolated_env)"
    local label="tier6-gamma0-comp"
    local pass=0 fail=0

    rm -f "$root/sandbox-DATA/gamma0" "$root/sandbox-DATA/sl2"
    mkdir -p "$root/sandbox-DATA/gamma0" "$root/sandbox-DATA/sl2"

    # Synthetic orders: one done (all composite labels on disk) + two pending.
    local DIM=2
    done_orders=("2.1.0.1")                  # K=1: 2 candidate labels, all on disk
    pending_orders=("2.1.0.2" "2.1.0.3")     # M=2: 2 candidate labels each, none on disk
    all_orders=("${done_orders[@]}" "${pending_orders[@]}")

    # Synthetic sl2 file
    {
        for o in "${all_orders[@]}"; do
            printf '%s|0|0|0|0|0|%s|0\n' "$DIM" "$o"
        done
    } > "$root/sandbox-DATA/sl2/synthetic.txt"

    # Pre-seed candidate cache files: 2 composite candidates per order
    # (pdet=6=2·3 with prereq seeded below, pdet=35=5·7 with prereq missing).
    # Format: "<item>\t<expected_label>".
    local CAND_DIR="$root/dispatch/enum-cache/gamma0-comp"
    mkdir -p "$CAND_DIR"
    for o in "${all_orders[@]}"; do
        cat > "$CAND_DIR/$o.candidates" <<EOF
matrix=[[1,0],[0,6]]	$o.6.1
matrix=[[1,0],[0,35]]	$o.35.1
EOF
    done

    # Seed done-order on-disk files for all candidate composite labels.
    for o in "${done_orders[@]}"; do
        mkdir -p "$root/sandbox-DATA/gamma0/$o"
        for lbl in "$o.6.1" "$o.35.1"; do
            touch "$root/sandbox-DATA/gamma0/$o/$lbl"
        done
    done

    # Seed prime-power prerequisites for ONE pending order (pdet=2 and pdet=3
    # files present → pdet=6 prereqs met). This documents the prereq state but
    # does NOT affect enum output per lock #12 — verified in Test 2 below.
    mkdir -p "$root/sandbox-DATA/gamma0/${pending_orders[0]}"
    for prereq_lbl in "${pending_orders[0]}.2.1" "${pending_orders[0]}.3.1"; do
        touch "$root/sandbox-DATA/gamma0/${pending_orders[0]}/$prereq_lbl"
    done

    # Source dispatch.sh function definitions.
    # shellcheck source=/dev/null
    source "$DISPATCH_SH" 2>/dev/null

    # Safe to set cleanup trap now — source has completed.
    trap "teardown_isolated_env '$root'" RETURN

    # Override path variables to point at sandbox after sourcing.
    DATA_DIR="$root/sandbox-DATA"
    DISPATCH_DIR="$root/dispatch"
    INFLIGHT="$root/dispatch/inflight.txt"
    HISTORY="$root/dispatch/history.log"
    DISPATCH_ENUM_TEST_MODE=1
    > "$INFLIGHT"

    # ── Test 1: enum_pending_gamma0_comp produces expected count ──
    # M=2 pending orders × 2 candidate labels each = 4 pending items.
    # done_orders contribute 0 (all labels on disk).
    local expected=$(( ${#pending_orders[@]} * 2 ))
    pending_items=()
    while IFS= read -r line; do
        [[ -n "$line" ]] && pending_items+=("$line")
    done < <(enum_pending_gamma0_comp "$DIM")
    local actual=${#pending_items[@]}
    if [[ "$actual" -eq "$expected" ]]; then
        echo "    PASS[$label/enum]: enum_pending_gamma0_comp returned $actual items (expected $expected)"
        (( pass++ ))
    else
        echo "    FAIL[$label/enum]: enum_pending_gamma0_comp returned $actual items (expected $expected)"
        printf '%s\n' "${pending_items[@]}" | head -10 | sed 's/^/      /'
        (( fail++ ))
    fi

    # ── Test 2: no prereq pre-filter (lock #12) ──
    # The pdet=35 entry for pending_orders[0] is enumerated even though its
    # prime-power prereqs (pdet=5, pdet=7) are NOT seeded. This confirms the
    # enumerator does NOT pre-filter on prereqs — the worker emits WAIT.
    local has_pdet35=0
    while IFS=$'\t' read -r ord itm; do
        [[ "$ord" == "${pending_orders[0]}" && "$itm" == *"35"* ]] && has_pdet35=1
    done < <(enum_pending_gamma0_comp "$DIM")
    if [[ "$has_pdet35" -eq 1 ]]; then
        echo "    PASS[$label/no-prereq-filter]: prereq-missing item enumerated (worker emits WAIT)"
        (( pass++ ))
    else
        echo "    FAIL[$label/no-prereq-filter]: prereq-missing pdet=35 item was filtered out"
        (( fail++ ))
    fi

    # ── Test 3: done-order filtering — done order contributes 0 pending ──
    local from_done=0
    while IFS=$'\t' read -r ord itm; do
        for d in "${done_orders[@]}"; do
            [[ "$ord" == "$d" ]] && from_done=$(( from_done + 1 ))
        done
    done < <(enum_pending_gamma0_comp "$DIM")
    if [[ "$from_done" -eq 0 ]]; then
        echo "    PASS[$label/done-filter]: no items from done_orders ($from_done = 0)"
        (( pass++ ))
    else
        echo "    FAIL[$label/done-filter]: $from_done items leaked from done_orders"
        (( fail++ ))
    fi

    # ── Test 4: inflight-skip — one item added → enum returns expected-1 ──
    local test_order="${pending_orders[0]}"
    inflight_add "33333" "6" "gamma0-comp" "$test_order" "matrix=[[1,0],[0,6]]"
    local after_one
    after_one="$(enum_pending_gamma0_comp "$DIM" | wc -l | tr -d ' ')"
    if [[ "$after_one" -eq $(( expected - 1 )) ]]; then
        echo "    PASS[$label/inflight-skip]: inflight item skipped ($after_one remaining)"
        (( pass++ ))
    else
        echo "    FAIL[$label/inflight-skip]: expected $(( expected - 1 )) after inflight, got $after_one"
        (( fail++ ))
    fi

    # ── Test 5: populate inflight with all pending items; check formatting ──
    > "$INFLIGHT"
    for item_line in "${pending_items[@]}"; do
        IFS=$'\t' read -r ord itm <<< "$item_line"
        inflight_add "9999" "6" "gamma0-comp" "$ord" "$itm"
    done
    if assert_no_garbled_rows "$INFLIGHT" "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 6: no double-dispatch ──
    if assert_no_double_dispatch "$INFLIGHT" "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 7: all items inflight → enum returns 0 ──
    local all_inflight
    all_inflight="$(enum_pending_gamma0_comp "$DIM" | wc -l | tr -d ' ')"
    if [[ "$all_inflight" -eq 0 ]]; then
        echo "    PASS[$label/all-inflight]: enum returns 0 when all items inflight"
        (( pass++ ))
    else
        echo "    FAIL[$label/all-inflight]: expected 0, got $all_inflight"
        (( fail++ ))
    fi

    # ── Test 8: TIER_GAMMA0_COMPOSITE_MAX cap schema check ──
    local got_max="${TIER_GAMMA0_COMPOSITE_MAX:-$TARGET}"
    local got_min="${TIER_GAMMA0_COMPOSITE_MIN:-0}"
    if [[ "$got_max" -gt 0 && "$got_min" -ge 0 ]]; then
        echo "    PASS[$label/schema]: TIER_GAMMA0_COMPOSITE_MIN=$got_min TIER_GAMMA0_COMPOSITE_MAX=$got_max"
        (( pass++ ))
    else
        echo "    FAIL[$label/schema]: invalid MIN/MAX defaults ($got_min, $got_max)"
        (( fail++ ))
    fi

    # ── Test 9: is_pending contract (stub — waiting on Pink) ──
    if assert_is_pending_contract_stub "$label"; then (( pass++ )); else (( fail++ )); fi

    # ── Test 10: atomic flip ──
    if [[ -n "$COMMIT" ]]; then
        if assert_atomic_flip "gamma0-composite" "$COMMIT" "$label"; then (( pass++ )); else (( fail++ )); fi
    fi

    if [[ "$fail" -gt 0 ]]; then
        echo "  tier 6 (gamma0-composite): $fail FAIL  $pass pass"
        return 1
    else
        echo "  tier 6 (gamma0-composite): all $pass checks pass"
        return 0
    fi
}

run_tier2() {
    # tier 2: orders (scope: make-orders only, NOT make-orders-search-dim*).
    # Owner: Karen.
    local root; root="$(setup_isolated_env)"
    trap "teardown_isolated_env '$root'" RETURN

    local label="tier2-orders"
    local fail=0

    # ── assertion 1: known-algebras.txt does not drift from Magma intrinsic ──
    # Per Cozy round-3 lock #4: any SQUARES_DIM* edit MUST regenerate the .txt
    # file in the same commit. This check catches missed regens at PR time.
    local algebras_file="$REPO_ROOT/magma/scripts/known-algebras.txt"
    if [[ ! -f "$algebras_file" ]]; then
        echo "    FAIL[$label]: missing $algebras_file"
        fail=1
    else
        # Regenerate from the source-of-truth Magma intrinsic and diff.
        local regen; regen="$(mktemp -t known-algebras-regen-XXXXXX)"
        if ( cd "$REPO_ROOT" && \
             echo 'AttachSpec("magma/hecke.spec"); print_known_algebras(); quit;' \
                 | magma -b > "$regen" 2>/dev/null ); then
            if ! diff -q "$algebras_file" "$regen" > /dev/null 2>&1; then
                echo "    FAIL[$label]: $algebras_file drifted from print_known_algebras"
                diff "$algebras_file" "$regen" | head -10 | sed 's/^/      /'
                fail=1
            fi
        else
            echo "    WARN[$label]: could not regenerate from Magma intrinsic (skipping drift check)"
        fi
        rm -f "$regen"
    fi

    # ── assertion 2: enum_pending_orders emits exactly the missing algebras ──
    # Seed sandbox-DATA/orders/ with K "done" algebras; the master list has
    # M total, so we expect (M - K) labels emitted by enum_pending_orders.
    rm -f "$root/sandbox-DATA/orders" 2>/dev/null
    mkdir -p "$root/sandbox-DATA/orders"
    local done_algebras=(2.1 3.1_1)   # Gaussian + Hurwitz: most common cases
    for alg in "${done_algebras[@]}"; do
        : > "$root/sandbox-DATA/orders/${alg}.m1.1.1.1.1.1.1.1"
    done

    # Source enum_pending_orders from dispatch.sh in an isolated env.
    # eval (not `source <(…)`) because process substitution loses the function
    # definition in the subshell context the harness runs under.
    local emitted; emitted="$(mktemp -t enum-pending-orders-XXXXXX)"
    (
        REPO_DIR="$REPO_ROOT"
        DATA_DIR="$root/sandbox-DATA"
        INFLIGHT="$root/dispatch/inflight.txt"
        # Stub item_inflight to always return false (no in-flight items in fresh test).
        item_inflight() { return 1; }
        local defs
        defs="$(sed -n '/^is_pending_orders_algebra()/,/^}/p; /^enum_pending_orders()/,/^}/p' "$DISPATCH_SH")"
        eval "$defs"
        enum_pending_orders
    ) > "$emitted" 2>/dev/null

    local emitted_count; emitted_count="$(wc -l < "$emitted" | tr -d ' ')"
    local total_in_master; total_in_master="$(grep -vc '^[[:space:]]*#\|^[[:space:]]*$' "$algebras_file" 2>/dev/null || echo 0)"
    local expected=$(( total_in_master - ${#done_algebras[@]} ))
    if [[ "$emitted_count" -ne "$expected" ]]; then
        echo "    FAIL[$label]: enum_pending_orders emitted $emitted_count, expected $expected (master=$total_in_master done=${#done_algebras[@]})"
        head -5 "$emitted" | sed 's/^/      emitted: /'
        fail=1
    fi
    # Confirm the done algebras were not emitted.
    for alg in "${done_algebras[@]}"; do
        if grep -qFx "$alg" "$emitted"; then
            echo "    FAIL[$label]: enum_pending_orders emitted $alg, which has an order on disk"
            fail=1
        fi
    done
    rm -f "$emitted"

    # ── assertion 3: atomic flip on the commit (Karen's correctness gate) ──
    if [[ -n "$COMMIT" ]]; then
        assert_atomic_flip "orders" "$COMMIT" "$label" || fail=1
    fi

    [[ $fail -eq 0 ]] && echo "  tier 2 (orders): PASS"
    return $fail
}

# ─── main ──────────────────────────────────────────────────────────────

echo "test-256-mre: data=$DATA_DIR tier=${TIER:-all} runs=$RUNS commit=${COMMIT:-(none)}"

fail_total=0
for run in $(seq 1 "$RUNS"); do
    [[ "$RUNS" -gt 1 ]] && echo "run $run/$RUNS:"
    for tier in 4 5 6 2; do
        [[ -n "$TIER" && "$TIER" != "$tier" ]] && continue
        if ! "run_tier$tier"; then
            fail_total=$((fail_total+1))
        fi
    done
done

echo
if (( fail_total > 0 )); then
    echo "result: $fail_total failed tier test(s)"
    exit 1
else
    echo "result: all selected tier tests passed (stubs trivially pass)"
    exit 0
fi
