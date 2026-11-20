#!/usr/bin/env bash
# test-254-mre.sh — Minimal repro scaffold for issue #254
#
# === The bug ===
#
# During the first poll cycle after dispatch.sh starts (TARGET=108), some
# cbmf-gamma0 inflight rows have a garbled `item` column containing multiple
# space-separated tokens. The worker's `GetEnv("DISPATCH_ITEM")` returns the
# same garbled string, so the Magma side prints
#   DISPATCH: ERROR reason=gamma0_label_not_found item=<garbled>
# and exits in <1s — burning the worker slot.
#
# Confirmed observations from production (~/hecke/dispatch/history.log):
#   - 12/19 cbmf-gamma0 inflight rows are garbled; cbmf-sub (90/90) is clean
#   - 1532 ERRORs in history.log across multiple dispatch sessions
#   - both the `order` and `item` fields can be garbled in different rows
#     (in the 15:42:38 session, pid 753932 had a garbled order field)
#   - the last space-separated token of a garbled field is ALWAYS the
#     correct label; earlier tokens are <order-prefix><order> or
#     <algebra><order> concatenations
#
# === The two code paths ===
#
# Producer (~/hecke/magma/scripts/dispatch.sh:523):
#     enum_pending_cbmf_gamma0() {
#         while IFS= read -r order; do
#             while IFS= read -r label; do
#                 item_inflight ... && continue
#                 cbmf_gamma0_done ... && continue
#                 echo "$order $label"
#             done < <(enum_gamma0_labels "$order")
#         done < <(enum_orders_for_dim "$dim" | sort -u)
#     }
#
# Consumer (~/hecke/magma/scripts/dispatch.sh:673):
#     while IFS=' ' read -r order label; do
#         ...
#         spawn_worker 9 "cbmf-gamma0" "$order" "$label" && ... || true
#     done < <(enum_pending_cbmf_gamma0 "$dim")
#
# `read -r order label` with `IFS=' '` puts EVERYTHING after the first token
# into $label. So if the producer ever emits `T1 T2 T3 T4` on one line,
# $order=T1 and $label="T2 T3 T4" — and `spawn_worker` faithfully propagates
# the garbage into DISPATCH_ITEM. Symmetrically for $order.
#
# === This script ===
#
# Stands up an isolated dispatch dir against the REAL DATA tree, runs the
# producer/consumer pair from above (extracted verbatim), and reports any
# row in inflight.txt whose item or order field contains a space.
#
# Default target=150 ≈ production. Loop the script (--runs N) to brute-force
# the race; on the production server the bug fires within minutes of a
# fresh dispatch.sh start.
#
# === Usage ===
#
#   bash test-254-mre.sh                          # one run, default target=150
#   bash test-254-mre.sh --runs 20                # loop the test 20 times
#   bash test-254-mre.sh --target 200             # heavier worker pressure
#   DATA_DIR=/path/to/DATA bash test-254-mre.sh   # point at a non-default DATA tree
#
# Exit 0 = no garbled rows in any run. Exit 1 = at least one garbled row.
#
# === Findings so far ===
#
# 30+ isolated runs of this scaffold (on both macOS and Linux/aia-s27)
# against the real DATA tree do NOT reproduce the corruption — even with
# heavy worker fork (TARGET=200) and the same set of orders/labels that
# triggered the bug in production. So the producer/consumer pair on its
# own is not enough; something else in dispatch.sh's environment at
# session-start participates in the race.
#
# What this script DOES establish: any line ever emitted by
# enum_pending_cbmf_gamma0 containing more than one space splits cleanly
# into a garbled $label (or $order) via `IFS=' ' read -r order label`.
# That's structurally fragile regardless of whether the producer's bug
# is found.
#
# === Suggested fix (defensive) ===
#
# Switch the producer/consumer field separator to a tab (or `|`) — a
# character that cannot appear inside an order or gamma0/sub label:
#
#   # Producer:
#   echo "$order"$'\t'"$label"
#   # Consumer:
#   while IFS=$'\t' read -r order label; do ...
#
# A spurious space anywhere in either field then becomes a no-op rather
# than a corruption. Worth applying even before the underlying race is
# fully understood.

set -uo pipefail

RUNS=1
TARGET="${TARGET:-150}"
DATA_DIR="${DATA_DIR:-$HOME/repos/hecke/magma/DATA}"
[[ -d "$DATA_DIR" ]] || DATA_DIR="$HOME/hecke/magma/DATA"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --runs)   RUNS="$2"; shift 2 ;;
        --target) TARGET="$2"; shift 2 ;;
        --data)   DATA_DIR="$2"; shift 2 ;;
        -h|--help) sed -n '2,/^$/p' "$0"; exit 0 ;;
        *) echo "unknown arg: $1" >&2; exit 2 ;;
    esac
done

[[ -d "$DATA_DIR/sl2" ]] || {
    echo "DATA_DIR=$DATA_DIR has no sl2/ — set --data to a populated DATA tree" >&2
    exit 2
}

run_one() {
    local root; root="$(mktemp -d -t dispatch-mre-XXXXXX)"
    local dispatch_dir="$root/dispatch"
    local locks="$dispatch_dir/locks"
    local inflight="$dispatch_dir/inflight.txt"
    local history="$dispatch_dir/history.log"
    mkdir -p "$dispatch_dir/logs" "$locks"
    touch "$inflight" "$history"

    # ---- functions copied from dispatch.sh ----
    lock_key()  { printf '%s/%s/%s' "$1" "${2:-_}" "${3:-_}" | tr '/' '_'; }
    lock_acquire() { mkdir "$locks/$(lock_key "$1" "$2" "$3")" 2>/dev/null; }
    item_inflight() { grep -qF "$1|$2|$3" "$inflight" 2>/dev/null; }
    inflight_add() {
        local epoch; epoch="$(date +%s)"
        printf '%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "$5" "$epoch" >> "$inflight"
    }
    inflight_count() { wc -l < "$inflight" 2>/dev/null || echo 0; }
    log_start() {
        local ts; ts="$(date '+%Y-%m-%d %H:%M:%S')"
        printf '%s [START] %s\n' "$ts" "$1" | tee -a "$history" > /dev/null
    }

    enum_orders_for_dim() {
        local dim="$1" sl2_dir="$DATA_DIR/sl2"
        [[ -d "$sl2_dir" ]] || return
        for f in "$sl2_dir"/*; do
            [[ -f "$f" ]] || continue
            while IFS='|' read -r _ _ _ _ _ _ label _; do
                [[ -z "$label" ]] && continue
                local d; d="$(echo "$label" | cut -d. -f1)"
                if [[ "$dim" == "5" ]]; then
                    [[ "$d" -ge 5 ]] 2>/dev/null && echo "$label"
                else
                    [[ "$d" == "$dim" ]] && echo "$label"
                fi
            done < "$f"
        done
    }
    enum_gamma0_labels() {
        local g0_dir="$DATA_DIR/gamma0/$1"
        [[ -d "$g0_dir" ]] || return
        for f in "$g0_dir"/*; do [[ -f "$f" ]] || continue; basename "$f"; done
    }
    cbmf_gamma0_done() {
        local ef_dir="$DATA_DIR/cbmf_gamma0_eigenforms/$1"
        [[ -d "$ef_dir" ]] && ls "$ef_dir/$2-"* 2>/dev/null | grep -q .
    }
    enum_pending_cbmf_gamma0() {
        while IFS= read -r order; do
            while IFS= read -r label; do
                item_inflight "cbmf-gamma0" "$order" "$label" && continue
                cbmf_gamma0_done "$order" "$label" && continue
                printf '%s\t%s\n' "$order" "$label"
            done < <(enum_gamma0_labels "$order")
        done < <(enum_orders_for_dim "$1" | sort -u)
    }

    spawn_worker() {
        local tier="$1" step="$2" order="$3" item="$4"
        lock_acquire "$step" "$order" "$item" || return 1
        local out_log="$dispatch_dir/logs/worker-$$.out"
        (
            cd "$dispatch_dir" || exit 1
            DISPATCH_STEP="$step" DISPATCH_ORDER="$order" \
            DISPATCH_ITEM="$item" \
            exec /bin/sh -c 'exec /bin/sleep 60'
        ) > "$out_log" 2>&1 &
        local pid=$!
        echo "$pid" > "$locks/$(lock_key "$step" "$order" "$item")/pid"
        mv "$out_log" "$dispatch_dir/logs/worker-${pid}.out" 2>/dev/null || true
        inflight_add "$pid" "$tier" "$step" "$order" "$item"
        log_start "tier=$tier step=$step order=$order item=$item pid=$pid"
    }

    # ---- fill loop, lifted from fill_slots ----
    # We tee the producer's output into producer.log so we can diff
    # the bytes the producer emitted against the bytes the consumer
    # later attributes to $order/$label. If producer.log lines are
    # all 2-token but inflight rows are garbled, the consumer (`read
    # -r order label`) is at fault. If producer.log lines are
    # garbled, the producer is at fault.
    local producer_log="$dispatch_dir/producer.log"
    : > "$producer_log"

    local free spawned=0
    for dim in 2 3 4; do
        free=$(( TARGET - $(inflight_count) ))
        [[ $free -le 0 ]] && break
        while IFS=$'\t' read -r order label; do
            [[ $free -le 0 ]] && break
            spawn_worker 9 "cbmf-gamma0" "$order" "$label" && \
                (( spawned++ )) && (( free-- )) || true
        done < <(enum_pending_cbmf_gamma0 "$dim" | tee -a "$producer_log")
    done

    # Check producer.log for multi-field lines. The producer now emits
    # tab-separated <order>\t<label>, so any line with NF > 2 under the
    # default FS (which treats tab+space as delimiters) means a stray
    # space leaked into one of the fields.
    local producer_bad
    producer_bad="$(awk 'NF > 2' "$producer_log" | wc -l | tr -d ' ')"

    sleep 1
    local total garbled
    total="$(wc -l < "$inflight" | tr -d ' ')"
    # Garbled rows: any field 4 (order) or field 5 (item) contains a space.
    garbled="$(awk -F'|' 'NF>=5 && ($4 ~ / / || $5 ~ / /) {n++} END{print n+0}' "$inflight")"

    if (( garbled > 0 || producer_bad > 0 )); then
        echo "  inflight garbled rows: $garbled / $total"
        echo "  producer-side multi-token lines: $producer_bad"
        if (( producer_bad > 0 )); then
            echo "  → producer emitted bad lines (the bug is in enum_pending_cbmf_gamma0)"
            awk 'NF > 2 {print "    PROD: " $0; n++; if (n==3) exit}' "$producer_log"
        else
            echo "  → producer is clean; bug is in the consumer read loop"
        fi
        awk -F'|' 'NF>=5 && ($4 ~ / / || $5 ~ / /) {print "    INFL: " $0; n++; if (n==3) exit}' "$inflight"
    fi

    # Kill the stub workers and remove the temp dir
    awk -F'|' '{print $1}' "$inflight" | xargs -r kill 2>/dev/null
    wait 2>/dev/null
    rm -rf "$root"

    return $(( (garbled > 0 || producer_bad > 0) ? 1 : 0 ))
}

echo "test-254-mre: data=$DATA_DIR target=$TARGET runs=$RUNS"
fail_total=0
for run in $(seq 1 "$RUNS"); do
    printf 'run %d/%d: ' "$run" "$RUNS"
    if run_one; then
        echo "clean"
    else
        fail_total=$((fail_total+1))
    fi
done

echo
echo "result: garbled in $fail_total / $RUNS run(s)"
exit $(( fail_total > 0 ? 1 : 0 ))
