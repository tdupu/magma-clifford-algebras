#!/bin/bash
# dispatch-fp-rate.sh — silent-exit fingerprint daily-rate aggregator
# (#275 / he-h7q9 Step B)
#
# Two modes:
#   live (default): reads sidecar JSONs at
#                   $DISPATCH_DIR/fingerprints/<YYYY-MM-DD>/worker-<pid>.fp.json
#                   written by dispatch.sh's fingerprint_silent_exit().
#                   Requires that the patched dispatch.sh has been running for
#                   the window of interest.
#   --retro:        scans $DISPATCH_DIR/logs/worker-*.err using mtime as the
#                   day partition, applies the same classifier inline. Use
#                   this to bootstrap a daily rate from historical evidence
#                   (the .err files that already exist on aia-s27 from the
#                   Phase 0 stderr-capture work, a74d208) without waiting
#                   ≥24h for the new sidecar layout to fill in.
#
# Usage:
#   bash dispatch-fp-rate.sh                       # today, live mode
#   bash dispatch-fp-rate.sh 2026-06-25            # specific day, live mode
#   bash dispatch-fp-rate.sh --since 2026-06-23    # daily rates since day
#   bash dispatch-fp-rate.sh --retro --since 2026-06-23
#   bash dispatch-fp-rate.sh --retro --all         # all days with .err logs
#
# Output: one row per day,
#   <YYYY-MM-DD>  total=N  eval_1_escape=N  oom_kill=N  sigkill_other=N  silent_other=N
#
# Linux-targeted (GNU date for --since arithmetic, GNU find for -newermt).
# The retro classifier mirrors dispatch.sh's fingerprint_silent_exit logic
# but cannot reproduce the dmesg-based oom_kill check (dmesg state is
# ephemeral, not stored alongside the worker logs). Retro OOMs therefore
# fall through to sigkill_other; live mode catches them correctly going
# forward.

set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SELF_DIR/../.." && pwd)"
DISPATCH_DIR="${DISPATCH_DIR:-$REPO_DIR/dispatch}"
FINGERPRINT_DIR="${FINGERPRINT_DIR:-$DISPATCH_DIR/fingerprints}"
LOGS_DIR="${LOGS_DIR:-$DISPATCH_DIR/logs}"

MODE="live"
DAY=""
SINCE=""
ALL=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --retro) MODE="retro"; shift ;;
        --since) SINCE="$2"; shift 2 ;;
        --all)   ALL=1; shift ;;
        -h|--help)
            sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) DAY="$1"; shift ;;
    esac
done

[[ -z "$DAY" && -z "$SINCE" && $ALL -eq 0 ]] && DAY="$(date +%Y-%m-%d)"

# Retro classifier — mirrors dispatch.sh's fingerprint_silent_exit but
# operates on an on-disk (.err, .out) pair without writing a sidecar.
classify_pair() {
    local err_log="$1" out_log="$2"
    if [[ -f "$err_log" ]] && grep -q "(eval):1" "$err_log" 2>/dev/null; then
        echo "eval_1_escape"; return
    fi
    if [[ ! -s "$err_log" ]] \
        && { [[ ! -f "$out_log" ]] \
             || ! grep -qE "Runtime error|Traceback" "$out_log" 2>/dev/null; }; then
        echo "sigkill_other"; return
    fi
    echo "silent_other"
}

emit_counts_for_day() {
    local day="$1"
    local n_eval=0 n_oom=0 n_sigkill=0 n_silent=0

    if [[ "$MODE" == "live" ]]; then
        local fp_dir="$FINGERPRINT_DIR/$day"
        if [[ ! -d "$fp_dir" ]]; then
            printf '%s  (no fingerprint dir; live mode)\n' "$day"
            return
        fi
        while IFS= read -r f; do
            local class
            class="$(grep -o '"class":"[^"]*"' "$f" 2>/dev/null \
                | head -1 | cut -d'"' -f4)"
            case "$class" in
                eval_1_escape) n_eval=$(( n_eval + 1 )) ;;
                oom_kill)      n_oom=$(( n_oom + 1 )) ;;
                sigkill_other) n_sigkill=$(( n_sigkill + 1 )) ;;
                silent_other)  n_silent=$(( n_silent + 1 )) ;;
            esac
        done < <(find "$fp_dir" -name "*.fp.json" -type f 2>/dev/null)
    else
        if [[ ! -d "$LOGS_DIR" ]]; then
            printf '%s  (no logs dir; retro mode)\n' "$day"
            return
        fi
        local next_day
        next_day="$(date -d "${day} + 1 day" +%Y-%m-%d 2>/dev/null \
                    || gdate -d "${day} + 1 day" +%Y-%m-%d 2>/dev/null \
                    || echo "")"
        [[ -z "$next_day" ]] && { echo "$day  (date arithmetic failed)"; return; }
        local err
        while IFS= read -r err; do
            local pid out class
            pid="$(basename "$err" | sed 's/^worker-//; s/\.err$//')"
            out="$LOGS_DIR/worker-${pid}.out"
            # Skip workers that did emit a DISPATCH line — they weren't silent.
            grep -q '^DISPATCH:' "$out" 2>/dev/null && continue
            class="$(classify_pair "$err" "$out")"
            case "$class" in
                eval_1_escape) n_eval=$(( n_eval + 1 )) ;;
                sigkill_other) n_sigkill=$(( n_sigkill + 1 )) ;;
                silent_other)  n_silent=$(( n_silent + 1 )) ;;
            esac
        done < <(find "$LOGS_DIR" -name "worker-*.err" -type f \
                  -newermt "${day} 00:00:00" \
                  ! -newermt "${next_day} 00:00:00" 2>/dev/null)
    fi

    local total=$(( n_eval + n_oom + n_sigkill + n_silent ))
    printf '%s  total=%d  eval_1_escape=%d  oom_kill=%d  sigkill_other=%d  silent_other=%d\n' \
        "$day" "$total" "$n_eval" "$n_oom" "$n_sigkill" "$n_silent"
}

next_day_str() {
    date -d "$1 + 1 day" +%Y-%m-%d 2>/dev/null \
        || gdate -d "$1 + 1 day" +%Y-%m-%d 2>/dev/null
}

if [[ $ALL -eq 1 ]]; then
    days=""
    if [[ "$MODE" == "live" ]]; then
        if [[ -d "$FINGERPRINT_DIR" ]]; then
            days="$(find "$FINGERPRINT_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null \
                | while read -r d; do basename "$d"; done | sort -u)"
        fi
    else
        if [[ -d "$LOGS_DIR" ]]; then
            days="$(find "$LOGS_DIR" -name "worker-*.err" -type f \
                -printf '%TY-%Tm-%Td\n' 2>/dev/null \
                | sort -u)"
        fi
    fi
    if [[ -z "$days" ]]; then
        echo "(no fingerprint or .err days found in $DISPATCH_DIR)"
        exit 0
    fi
    printf '%s\n' "$days" | while IFS= read -r day; do
        [[ -n "$day" ]] && emit_counts_for_day "$day"
    done
elif [[ -n "$SINCE" ]]; then
    d="$SINCE"
    today="$(date +%Y-%m-%d)"
    while [[ "$d" < "$today" || "$d" == "$today" ]]; do
        emit_counts_for_day "$d"
        nd="$(next_day_str "$d")"
        [[ -z "$nd" || "$nd" == "$d" ]] && break
        d="$nd"
    done
else
    emit_counts_for_day "$DAY"
fi
