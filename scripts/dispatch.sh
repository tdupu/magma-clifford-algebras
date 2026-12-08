#!/bin/bash
# dispatch.sh — priority-tiered single-item Magma job dispatcher
#
# Launch on aia-s27 as a transient user systemd unit:
#   bash ~/hecke/magma/scripts/start-dispatch-systemd.sh
# Status:
#   systemctl --user status hecke-dispatch
# Tmux is a fallback launcher only; see restart-dispatch-safely.sh.
#
# Priority tiers (highest = dispatched first, spills down):
#   Tier 9: cbmf (gamma0 + sub eigenforms)
#   Tier 8: ranks-gamma0
#   Tier 7: ranks-subs
#   Tier 6: gamma0-composite
#   Tier 5: subs
#   Tier 4: gamma0-prime-power  [min 5 workers]
#   Tier 3: sl2
#   Tier 2: orders
#   Tier 0: priority queue (injected via dispatch-add.sh; jumps all tiers;
#           includes hecke-gamma0-ab packet jobs)
#
# Control files (not in git):
#   $DISPATCH_DIR/dispatch.conf   — hot-reloaded every 30s
#   $DISPATCH_DIR/inflight.txt    — PID|tier|step|order|item|start_epoch
#   $DISPATCH_DIR/history.log     — append-only event log
#   $DISPATCH_DIR/priority.conf   — priority requests (dispatch-add.sh writes here)
#   $DISPATCH_DIR/session-ef.log  — eigenforms found this session
#   $DISPATCH_DIR/locks/          — per-item lock directories
#   $DISPATCH_DIR/PAUSE           — sentinel: if exists, stop spawning
#   ~/.dispatch-settings          — saved startup defaults

set -uo pipefail

# ─────────────────────────────────────────────────────────────────────────────
# Paths
# ─────────────────────────────────────────────────────────────────────────────
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SELF_DIR/.." && pwd)"
MAKE_DIR="$REPO_DIR/make"
DISPATCH_MAG_DIR="$MAKE_DIR/dispatch"
DATA_DIR="$REPO_DIR/DATA"
DISPATCH_DIR="$REPO_DIR/dispatch"
SETTINGS="$HOME/.dispatch-settings"

CONF="$DISPATCH_DIR/dispatch.conf"
INFLIGHT="$DISPATCH_DIR/inflight.txt"
HISTORY="$DISPATCH_DIR/history.log"
PRIORITY="$DISPATCH_DIR/priority.conf"
SESSION_EF="$DISPATCH_DIR/session-ef.log"
LOCKS_DIR="$DISPATCH_DIR/locks"
PID_FILE="$DISPATCH_DIR/dispatch.pid"
STUCK_TIERS_DIR="$DISPATCH_DIR/stuck-tiers"  # #296: per-PID sidecar files holding last-WARN'd tier (in hours)
FINGERPRINT_DIR_BASE="$DISPATCH_DIR/fingerprints"  # #275 / he-h7q9: silent-exit fingerprint sidecars, daily-partitioned
MEMORY_LOG="$DISPATCH_DIR/memory.log"             # he-6g3f.5: per-worker RSS instrumentation (epoch|pid|item|rss_kb)
REAP_COUNTS_DIR="$DISPATCH_DIR/reap-counts"       # he-6g3f.5: per-item memory-reap counters (mirrors error-counts)

POLL_INTERVAL=300        # seconds between poll cycles
DIGEST_INTERVAL=21600    # 6 hours between digest emails
CONF_RELOAD_INTERVAL=30  # seconds between config reloads

# ─────────────────────────────────────────────────────────────────────────────
# Runtime state
# ─────────────────────────────────────────────────────────────────────────────
TARGET=100
RESERVE=20
DIMS="2,3"
PAUSED=false
EMAIL=""
EMAIL_TRANSPORT="disabled"
# Per-tier slot model (#256 lock #4: TIER_*_MIN / TIER_*_MAX schema).
# MIN reserves a floor so the tier isn't starved by higher-priority tiers;
# MAX caps total concurrent workers in that tier.
TIER_GAMMA0_PP_MIN=5      # floor against cbmf-tier starvation (was GAMMA0_PP_MIN)
TIER_GAMMA0_PP_MAX=40     # cap concurrent gamma0-prime-power workers
# Per-dim PDET bounds are sourced from dispatch.conf (PP_PDET_MAX_D{2,3,4,5})
# at reload time via reload_conf; not declared here so they fall back to
# the conf's defaults rather than a single runtime number (Pink schema).
# #273 (Phase 2): per-tier floors+caps for tiers 9 (cbmf), 8 (ranks-gamma0),
# 7 (ranks-subs), 3 (sl2), 2 (orders). All MAX defaults large enough to
# match pre-#273 behavior when conf not yet updated; MIN defaults to 0
# (no floor). Production values land in dispatch.conf via write_default_conf.
TIER_CBMF_MAX=0           # 0 = unlimited (pre-#273 behavior); prod sets 15
TIER_RANKS_GAMMA0_MAX=0   # 0 = unlimited; prod sets 20
TIER_RANKS_SUBS_MIN=0     # prod sets 5 (#271 starvation fix)
TIER_RANKS_SUBS_MAX=0     # 0 = unlimited; prod sets 10
TIER_SL2_MIN=0            # prod sets 2
TIER_ORDERS_MIN=0         # prod sets 2
# #285: max ERRORs per (step,order,item) before the dispatcher gives up
# and writes a skip-sentinel. 0 = disabled (pre-#285 behavior); prod sets 3.
MAX_ITEM_ERRORS=0
REPAIR_MAX=1
LAST_DIGEST=0
LAST_CONF_MTIME=0
LAST_EF_SCAN=0   # epoch of last eigenform scan
# he-6g3f.5: memory governor hot-reloaded vars (production values from dispatch.conf)
MEM_SPAWN_FLOOR_GIB=100  # skip spawning below this available RAM (GiB)
MEM_REAP_FLOOR_GIB=25    # SIGKILL newest worker below this available RAM (GiB)
MEM_LOG_POLL_COUNTER=0   # counts 5-s main-loop ticks; memory.log written every 12th

# ─────────────────────────────────────────────────────────────────────────────
# Startup wizard
# ─────────────────────────────────────────────────────────────────────────────
load_settings() {
    [[ -f "$SETTINGS" ]] || return
    # shellcheck source=/dev/null
    source "$SETTINGS"
    # Back-compat with pre-#256 settings files that used GAMMA0_PP_MIN.
    [[ -n "${GAMMA0_PP_MIN:-}" ]] && TIER_GAMMA0_PP_MIN="$GAMMA0_PP_MIN"
}

save_settings() {
    cat > "$SETTINGS" <<EOF
TARGET=$TARGET
RESERVE=$RESERVE
DIMS="$DIMS"
EMAIL="$EMAIL"
TIER_GAMMA0_PP_MIN=$TIER_GAMMA0_PP_MIN
TIER_GAMMA0_PP_MAX=$TIER_GAMMA0_PP_MAX
EOF
}

startup_wizard() {
    local nproc_val
    nproc_val="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 128)"
    echo ""
    echo "╔══════════════════════════════════════════════════════════╗"
    echo "║                   dispatch.sh startup                   ║"
    echo "╚══════════════════════════════════════════════════════════╝"
    echo "  Detected $nproc_val cores."
    echo ""

    load_settings

    local default_reserve="${RESERVE:-20}"
    local default_email="${EMAIL:-taylor.dupuy@gmail.com}"
    local default_dims="${DIMS:-2,3}"
    local default_pp_min="${TIER_GAMMA0_PP_MIN:-5}"

    read -r -p "  Cores to reserve for other users? [last: $default_reserve] " ans
    RESERVE="${ans:-$default_reserve}"
    TARGET=$(( nproc_val - RESERVE ))
    echo "  → Target workers: $TARGET"
    echo ""

    read -r -p "  Active dims (comma-separated) [last: $default_dims] " ans
    DIMS="${ans:-$default_dims}"
    echo ""

    read -r -p "  Gamma0-prime-power minimum workers (TIER_GAMMA0_PP_MIN) [last: $default_pp_min] " ans
    TIER_GAMMA0_PP_MIN="${ans:-$default_pp_min}"
    echo ""

    read -r -p "  Email address [last: $default_email] " ans
    EMAIL="${ans:-$default_email}"
    echo ""

    save_settings
}

# ─────────────────────────────────────────────────────────────────────────────
# Config (hot-reloaded)
# ─────────────────────────────────────────────────────────────────────────────
# Operational note (#283): `write_default_conf` only writes `dispatch.conf`
# when the file does NOT exist. On aia-s27 the running conf is operator-
# managed; merging a new dispatch.sh that adds variables to this template
# does NOT update the running conf.
#
# After every merge that touches tier vars (e.g. #273 Phase 2 caps,
# #278 reaper threshold), the post-merge workflow is:
#
#   1. `push-to-upf` — pull the new dispatch.sh on aia-s27
#   2. SSH and inspect `~/hecke/dispatch/dispatch.conf`
#   3. For each new variable in the template below not yet in the running
#      conf, append it with the prod value from the template
#   4. dispatch.sh hot-reloads `dispatch.conf` every CONF_RELOAD_INTERVAL
#      seconds; no restart required
#
# Falling back to top-of-file defaults (line ~59) is usually NOT what you
# want — `TIER_*_MAX=0` means UNLIMITED and `TIER_*_MIN=0` means NO FLOOR.
# Phase 2 vars left at 0 by accident would let cbmf monopoly recur.
#
# Issue #283 tracks a future `dispatch-control apply-prod-values` skill
# operation for idempotent automation. Until that ships, hand-patch.
write_default_conf() {
    cat > "$CONF" <<EOF
# dispatch.conf — hot-reloaded every ${CONF_RELOAD_INTERVAL}s
# Edit while dispatch.sh is running; changes take effect on next reload.

TARGET=$TARGET
RESERVE=$RESERVE
DIMS=$DIMS

# Set PAUSED=true or touch $DISPATCH_DIR/PAUSE to stop spawning
PAUSED=false

# Tier enables (true/false)
TIER_CBMF=true
TIER_RANKS_GAMMA0=true
TIER_RANKS_SUBS=true
TIER_GAMMA0_COMPOSITE=false  # flip to true after dry-run (see #256)
TIER_SUBS=false             # flip to true after dry-run (see #256)
TIER_GAMMA0_PP=false        # flip to true after dry-run (see #256)
TIER_SL2=true
TIER_ORDERS=false           # flip to true after dry-run (see #256)

# Per-tier slot model (#256 lock #4: TIER_*_MIN / TIER_*_MAX schema).
# MIN = floor reserved against starvation by higher-priority tiers
# MAX = cap on total concurrent workers in that tier
# Default MIN=0 → no enforcement; MAX defaults match production sizing.

# Tier 5 (subs) — Cusp / #258 / #259
SUBS_MAX_INDEX=20           # match make-config.conf MAX_INDEX
TIER_SUBS_MIN=0             # subs has no floor (cbmf doesn't depend on it for new orders)
TIER_SUBS_MAX=20            # cap concurrent subs workers (RAM: LowIndexSubgroups at high index)

# Tier 2 (orders) — Karen
TIER_ORDERS_MIN=2           # #273: floor against tier-9 starvation
TIER_ORDERS_MAX=$TARGET

# Tier 3 (sl2) — #273 (Phase 2)
TIER_SL2_MIN=2              # floor against tier-9 starvation
# (TIER_SL2_MAX unused — sl2 has small finite queue; effectively self-capped)

# Tier 7 (ranks-subs) — #273 (Phase 2)
# Without these, tier-9 (cbmf) monopoly starves tier-7 indefinitely (#271 — 295
# pending items, zero spawned in a session). MIN=5 guarantees forward motion;
# MAX=10 prevents tier-7 from itself becoming a monopoly when cbmf is disabled.
TIER_RANKS_SUBS_MIN=5
TIER_RANKS_SUBS_MAX=10

# Tier 8 (ranks-gamma0) — #273 (Phase 2)
# Without the cap, ranks-gamma0 saturated TARGET=60 during yesterday's all-tiers
# diagnostic (60/60 inflight, no other tiers ran). Cap at 20 leaves headroom
# for other tiers; the queue still drains over time.
TIER_RANKS_GAMMA0_MAX=20

# Max retries per (step, order, item) — #285
# After this many DISPATCH:ERROR exits, the dispatcher writes a skip-sentinel
# at dispatch/error-counts/<step>/<order>/<item>.skip and refuses to re-spawn
# the item. Operator clears the sentinel manually to allow retries. 0 disables
# the guard entirely. Suggested production value: 3 (catches the
# ces_multi_dim_unhandled cycling from Phase 6.5 gap).
MAX_ITEM_ERRORS=3

# Orphan + stuck-worker detection (#278) — log-only, no auto-kill
# Threshold above which a worker without a DISPATCH line is logged as STUCK.
# Default 21600 (6 hr) — some ranks-gamma0 cross 8 hr legitimately, so any
# value < ~6 hr will fire false positives. Bump higher if you see noise.
ORPHAN_STUCK_THRESHOLD_SEC=21600

# Tier 9 (cbmf — gamma0 + sub combined) — #273 (Phase 2)
# Without the cap, cbmf monopolized 14 of 16 slots in the all-tiers diagnostic
# and held them for hours (per-item runtimes 30 min – 6 hr). Cap at 15 of
# TARGET=60 leaves 45 slots for everything else.
TIER_CBMF_MAX=15

# Tier 0 (repair) — #335 generator-order repair
# Cap concurrent repair workers (RECOMPUTE_IQ is heavy; serializes writeback).
# Hot-reloadable. Set higher for faster repair if server has headroom.
REPAIR_MAX=1

# Tier 4 (gamma0-prime-power) — Trans
# Per-dim PDET bounds (Pink's foundation schema; PP_PDET_MAX_D{n} match
# make-config.conf PRIME_POWER_D_n). dispatch-enum.mag receives the right
# value for the order's dim via DISPATCH_PDET_MAX.
PP_PDET_MAX_D2=20
PP_PDET_MAX_D3=20
PP_PDET_MAX_D4=20
PP_PDET_MAX_D5=20
TIER_GAMMA0_PP_MIN=$TIER_GAMMA0_PP_MIN   # floor: reserve N slots from higher tiers (prevents cbmf starvation)
TIER_GAMMA0_PP_MAX=$TIER_GAMMA0_PP_MAX   # cap concurrent gamma0-pp workers

# Tier 6 (gamma0-composite) — Collision
# Per-dim PDET bounds (parallel to Trans's PP_PDET_MAX_D{n}; match
# make-config.conf COMPOSITE_D_n). dispatch-enum.mag receives the right
# value for the order's dim via DISPATCH_PDET_MAX.
COMP_PDET_MAX_D2=20
COMP_PDET_MAX_D3=20
COMP_PDET_MAX_D4=20
COMP_PDET_MAX_D5=20
TIER_GAMMA0_COMPOSITE_MIN=0               # no floor reservation
TIER_GAMMA0_COMPOSITE_MAX=$TARGET         # composite items can run for days; permissive default

# Per-dim PDET caps for ranks-gamma0 and cbmf-gamma0 enumerators. Items
# whose stored <pdet>.<index> label has pdet exceeding the per-dim cap are
# skipped (not dispatched). 0 = unlimited (no cap; matches TIER_*_MAX
# convention). Default 20 — Taylor wants tight bounds while focused on the
# quaternion side; loosen when running into specific orders.
RANKS_PDET_MAX_D2=20
RANKS_PDET_MAX_D3=20
RANKS_PDET_MAX_D4=20
RANKS_PDET_MAX_D5=20
CBMF_PDET_MAX_D2=20
CBMF_PDET_MAX_D3=20
CBMF_PDET_MAX_D4=20
CBMF_PDET_MAX_D5=20

# Memory governor (he-6g3f Component 2) — hot-reloaded
# Aggressive floors (spec: he-vqah). SPAWN must exceed REAP; reload_conf swaps
# if violated. MemAvailable is read from /proc/meminfo each poll cycle.
MEM_SPAWN_FLOOR_GIB=100   # skip ALL spawning when available RAM below this
MEM_REAP_FLOOR_GIB=25     # SIGKILL newest inflight worker when available RAM below this

# Per-order exclusion list (#321) — space-separated full order labels.
# Orders in this list are skipped by ALL enumerators:
#   - enum_orders_for_dim  (tiers 4-9: gamma0-pp, gamma0-comp, subs, ranks-*, cbmf-*)
#   - enum_pending_sl2     (tier 3: don't compute SL2 for excluded orders)
#   - drain_priority_queue (tier 0: priority injections from dispatch-add.sh)
# Tier 2 (orders) is per-algebra, not per-order, so the deny list does not apply.
# Empty = no exclusions. Hot-reloadable.
# Running inflight workers on excluded orders are NOT killed.
#
# Non-maximal orders (is_maximal=f): cause runaway Gamma_0 computations.
# 3.1_a.m1600.160.80.1.100.10.1.1 verified non-maximal 2026-06-24 via
# is_maximal(O) recompute (disc -1600 = -2^6*5^2; fails p-maximal at one
# of p in {2,5}). 15 stuck gamma0-comp workers at level 25 lost to reboot.
DISPATCH_EXCLUDE_ORDERS="3.1_a.m1600.160.80.1.100.10.1.1"
EOF
}

reload_conf() {
    local mtime
    mtime="$(stat -c %Y "$CONF" 2>/dev/null || stat -f %m "$CONF" 2>/dev/null || echo 0)"
    [[ "$mtime" == "$LAST_CONF_MTIME" ]] && return
    LAST_CONF_MTIME="$mtime"
    # shellcheck source=/dev/null
    source "$CONF" 2>/dev/null || true
    # Sanity: MEM_SPAWN_FLOOR_GIB must exceed MEM_REAP_FLOOR_GIB; swap if violated.
    if (( ${MEM_SPAWN_FLOOR_GIB:-100} <= ${MEM_REAP_FLOOR_GIB:-25} )); then
        local _tmp="$MEM_SPAWN_FLOOR_GIB"
        MEM_SPAWN_FLOOR_GIB="${MEM_REAP_FLOOR_GIB:-25}"
        MEM_REAP_FLOOR_GIB="${_tmp:-100}"
        log_warn "mem-config-swap MEM_SPAWN_FLOOR_GIB=$MEM_SPAWN_FLOOR_GIB MEM_REAP_FLOOR_GIB=$MEM_REAP_FLOOR_GIB (was inverted)"
    fi
}

# ─────────────────────────────────────────────────────────────────────────────
# Logging
# ─────────────────────────────────────────────────────────────────────────────
log() {
    local level="$1" msg="$2"
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    # Write to stderr so command-substitution callers (e.g. drain_priority_queue
    # via $(...) in fill_slots) don't capture log lines as part of the function's
    # value. tee still appends to $HISTORY; its stdout is redirected to stderr.
    printf '%s [%s] %s\n' "$ts" "$level" "$msg" | tee -a "$HISTORY" >&2
}

log_info()  { log "INFO " "$1"; }
log_warn()  { log "WARN " "$1"; }
log_error() { log "ERROR" "$1"; }
log_done()  { log "DONE " "$1"; }
log_skip()  { log "SKIP " "$1"; }
log_start() { log "START" "$1"; }
log_reap()  { log "REAP " "$1"; }

# ─────────────────────────────────────────────────────────────────────────────
# Email
# ─────────────────────────────────────────────────────────────────────────────
test_email_transport() {
    echo "  Testing email transport..."
    if echo "dispatch.sh hello world from ${HOSTNAME}" \
            | mail -s "[dispatch] hello world" "$EMAIL" 2>/dev/null; then
        EMAIL_TRANSPORT="mailx"
        echo "  ✓ Email: mailx → $EMAIL"
        return 0
    fi
    EMAIL_TRANSPORT="disabled"
    echo "  ✗ Email: DISABLED (mailx failed — check mail setup on this server)"
}

send_email() {
    local subject="$1" body="$2"
    [[ "$EMAIL_TRANSPORT" == "disabled" || -z "$EMAIL" ]] && return
    echo "$body" | mail -s "$subject" "$EMAIL" 2>/dev/null || true
}

send_digest() {
    local now
    now="$(date '+%Y-%m-%d %H:%M:%S')"
    local inflight_count
    inflight_count="$(wc -l < "$INFLIGHT" 2>/dev/null || echo 0)"
    local ef_count
    ef_count="$(wc -l < "$SESSION_EF" 2>/dev/null || echo 0)"
    local recent_errors
    recent_errors="$(grep '\[ERROR\]' "$HISTORY" 2>/dev/null | tail -10 || true)"

    local body
    body="$(cat <<EOF
dispatch.sh digest — $now

WORKERS: $inflight_count / $TARGET running

EIGENFORMS THIS SESSION: $ef_count
$(cat "$SESSION_EF" 2>/dev/null | tail -20 || echo "  (none)")

RECENT ERRORS (last 10):
${recent_errors:-(none)}

---
aia-s27  repo: $REPO_DIR
EOF
)"
    send_email "[dispatch] 6h digest — ${HOSTNAME}" "$body"
    LAST_DIGEST="$(date +%s)"
}

send_crash_alert() {
    local body="dispatch.sh on ${HOSTNAME}: all workers died at $(date '+%Y-%m-%d %H:%M:%S').
DISPATCH_DIR: $DISPATCH_DIR
Last 20 history entries:
$(tail -20 "$HISTORY" 2>/dev/null || echo '(empty)')"
    send_email "[dispatch] CRASH — all workers dead on ${HOSTNAME}" "$body"
}

send_discovery_email() {
    local new_files=("$@")
    local count="${#new_files[@]}"
    [[ $count -eq 0 ]] && return

    local body_lines=()
    body_lines+=("New eigenform batch — $(date '+%Y-%m-%d %H:%M:%S')")
    body_lines+=("$count new eigenform(s) found:")
    body_lines+=("")
    for f in "${new_files[@]}"; do
        local label
        label="$(basename "$f")"
        local order_label
        order_label="$(basename "$(dirname "$f")")"
        # Read timing and label from the eigenform file (first |‑delimited field may be label)
        local line=""
        line="$(cat "$f" 2>/dev/null || true)"
        body_lines+=("  Label:  $label")
        body_lines+=("  Order:  $order_label")
        body_lines+=("  File:   $f")
        body_lines+=("  (full eigenvalue data in file)")
        body_lines+=("")
        # Record in session log
        printf '%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$order_label" "$label" \
            >> "$SESSION_EF"
    done
    body_lines+=("---")
    body_lines+=("All eigenforms this session ($(wc -l < "$SESSION_EF" 2>/dev/null || echo 0) total):")
    body_lines+=("$(cat "$SESSION_EF" 2>/dev/null | tail -30 || true)")

    local body
    body="$(printf '%s\n' "${body_lines[@]}")"
    send_email "[dispatch] $count new eigenform(s) — ${HOSTNAME}" "$body"
    log_info "Discovery email sent: $count new eigenforms"
}

# ─────────────────────────────────────────────────────────────────────────────
# Collision prevention
# ─────────────────────────────────────────────────────────────────────────────
# Lock key: step + order + item, with slashes sanitized
lock_key() {
    local step="$1" order="$2" item="$3"
    echo "${step}/${order}/${item//\//_}"
}

lock_acquire() {
    local key
    key="$(lock_key "$1" "$2" "$3")"
    mkdir -p "$LOCKS_DIR/$(dirname "$key")"
    mkdir "$LOCKS_DIR/$key" 2>/dev/null
}

lock_release() {
    local key
    key="$(lock_key "$1" "$2" "$3")"
    rmdir "$LOCKS_DIR/$key" 2>/dev/null || true
}

# ─────────────────────────────────────────────────────────────────────────────
# Per-item error-count tracking (#285)
# ─────────────────────────────────────────────────────────────────────────────
# Each (step, order, item) tuple has a counter file at
#   $DISPATCH_DIR/error-counts/<step>/<order>/<item>
# and an optional skip-sentinel sibling at <...>.skip. Once an item has
# emitted DISPATCH:ERROR MAX_ITEM_ERRORS times, the sentinel is created
# and `should_skip_max_errors` returns true so `spawn_worker` refuses to
# re-spawn the item. MAX_ITEM_ERRORS=0 disables the guard entirely
# (matches pre-#285 behavior).
#
# Operator recovery: delete the .skip sentinel (and optionally the
# counter file) to allow another N retries. The counter is intentionally
# NOT auto-reset on DONE — items that DONE shouldn't re-enumerate
# (cbmf_*_done predicate filters them), so stale counters are harmless.
error_count_path() {
    local step="$1" order="$2" item="$3"
    echo "$DISPATCH_DIR/error-counts/${step}/${order}/${item//\//_}"
}

should_skip_max_errors() {
    local step="$1" order="$2" item="$3"
    local max="${MAX_ITEM_ERRORS:-3}"
    [[ $max -le 0 ]] && return 1   # 0 disables guard
    local path
    path="$(error_count_path "$step" "$order" "$item")"
    [[ -f "${path}.skip" ]]
}

record_error_and_check_max() {
    local step="$1" order="$2" item="$3" reason="$4"
    local max="${MAX_ITEM_ERRORS:-3}"
    [[ $max -le 0 ]] && return
    local path
    path="$(error_count_path "$step" "$order" "$item")"
    mkdir -p "$(dirname "$path")"
    local count=0
    [[ -f "$path" ]] && count="$(cat "$path" 2>/dev/null || echo 0)"
    count=$(( count + 1 ))
    echo "$count" > "$path"
    if (( count >= max )); then
        touch "${path}.skip"
        log_warn "step=$step order=$order item=$item max_errors_exceeded count=$count threshold=$max last_reason=$reason — skip sentinel set"
    fi
}

item_inflight() {
    local step="$1" order="$2" item="$3"
    grep -qF "$step|$order|$item" "$INFLIGHT" 2>/dev/null
}

inflight_add() {
    local pid="$1" tier="$2" step="$3" order="$4" item="$5"
    local epoch
    epoch="$(date +%s)"
    printf '%s|%s|%s|%s|%s|%s\n' "$pid" "$tier" "$step" "$order" "$item" "$epoch" \
        >> "$INFLIGHT"
}

inflight_remove() {
    local pid="$1"
    sed -i "/^${pid}|/d" "$INFLIGHT" 2>/dev/null || \
        grep -v "^${pid}|" "$INFLIGHT" > "$INFLIGHT.tmp" && mv "$INFLIGHT.tmp" "$INFLIGHT" 2>/dev/null || true
}

inflight_count() {
    wc -l < "$INFLIGHT" 2>/dev/null || echo 0
}

# ─────────────────────────────────────────────────────────────────────────────
# Silent-exit fingerprinting (#275 / he-h7q9)
# ─────────────────────────────────────────────────────────────────────────────
# A worker that exits without writing a `DISPATCH:` line was historically
# logged under the single `no_dispatch_line` reason, conflating distinct
# failure modes. `fingerprint_silent_exit` classifies each silent exit into:
#
#   eval_1_escape — Magma's evaluator prints "(eval):1" to stderr and bypasses
#                   user-level try/catch (#275 family; ~22/day pre-patch on
#                   aia-s27). Detected by grepping the worker .err.
#
#   oom_kill      — Kernel OOM-killer terminated the worker. Detected via
#                   `dmesg | grep "Out of memory: Killed process"` within
#                   the recent window. Falls through to sigkill_other when
#                   dmesg is unreadable (`kernel.dmesg_restrict=1` without
#                   CAP_SYSLOG) — that degradation is itself diagnostic.
#
#   sigkill_other — External SIGKILL without OOM evidence (operator kill,
#                   cgroup termination, segfault). Heuristic: .err is empty
#                   and .out contains no Magma diagnostic content.
#
#   silent_other  — Catch-all: .err non-empty but no recognized pattern.
#                   The last non-empty .err line is preserved in `detail`.
#
# Each call writes a JSON sidecar at
#   $FINGERPRINT_DIR_BASE/<YYYY-MM-DD>/worker-<pid>.fp.json
# The daily-directory partition keeps cumulative size bounded and makes
# `ls $FINGERPRINT_DIR_BASE/$(date +%F)/*.fp.json | wc -l` the natural rate
# query. `magma/scripts/dispatch-fp-rate.sh` aggregates per-class daily
# counts in either live mode (sidecars) or retro mode (existing .err logs).
#
# Returns the class name on stdout so reap_workers can include it in
# log_error and pass it as the reason to record_error_and_check_max.
fingerprint_silent_exit() {
    local pid="$1" step="$2" order="$3" item="$4" elapsed="$5"
    local out_log="$DISPATCH_DIR/logs/worker-${pid}.out"
    local err_log="$DISPATCH_DIR/logs/worker-${pid}.err"
    local class="silent_other"
    local detail=""

    if [[ -f "$err_log" ]] && grep -q "(eval):1" "$err_log" 2>/dev/null; then
        class="eval_1_escape"
        detail="$(grep -m1 "(eval):1" "$err_log" 2>/dev/null | head -c 240)"
    elif dmesg 2>/dev/null | tail -n 200 \
        | grep -qE "Out of memory.*Killed process|oom-kill.*pid=${pid}\b"; then
        class="oom_kill"
        detail="$(dmesg 2>/dev/null | tail -n 200 \
            | grep -m1 -E "Out of memory.*Killed process|oom-kill" \
            | head -c 240)"
    elif [[ ! -s "$err_log" ]] \
        && { [[ ! -f "$out_log" ]] \
             || ! grep -qE "Runtime error|Traceback" "$out_log" 2>/dev/null; }; then
        class="sigkill_other"
    elif [[ -s "$err_log" ]]; then
        # Non-empty stderr with no recognized pattern. Preserve the last
        # non-empty line for forensics (most informative for diagnosis).
        # awk-based rather than tac so the script stays macOS-compatible
        # for local testing; aia-s27 production has both.
        detail="$(awk '/./{last=$0} END{print last}' "$err_log" 2>/dev/null | head -c 240)"
    fi

    local day; day="$(date +%Y-%m-%d)"
    local fp_dir="$FINGERPRINT_DIR_BASE/$day"
    mkdir -p "$fp_dir"
    local fp_path="$fp_dir/worker-${pid}.fp.json"
    local epoch; epoch="$(date +%s)"

    # Hand-roll the JSON line — jq is not guaranteed present on aia-s27. Escape
    # backslash first, then double-quote; strip newlines so the value stays on
    # a single line for awk-style aggregation.
    local detail_escaped
    detail_escaped="$(printf '%s' "$detail" | tr -d '\n\r' \
        | sed 's/\\/\\\\/g; s/"/\\"/g')"
    cat > "$fp_path" <<EOF
{"pid":"$pid","class":"$class","step":"$step","order":"$order","item":"$item","elapsed_sec":$elapsed,"epoch":$epoch,"detail":"$detail_escaped"}
EOF

    printf '%s' "$class"
}

# ─────────────────────────────────────────────────────────────────────────────
# Memory governor (he-6g3f Component 2)
# ─────────────────────────────────────────────────────────────────────────────

# Read MemAvailable from /proc/meminfo in KiB. Override with
# DISPATCH_MEM_AVAIL_KIB for tests (avoids /proc dependency in test harnesses).
read_mem_avail_kib() {
    if [[ -n "${DISPATCH_MEM_AVAIL_KIB:-}" ]]; then
        printf '%s' "$DISPATCH_MEM_AVAIL_KIB"
        return
    fi
    awk '/^MemAvailable:/{print $2; exit}' /proc/meminfo 2>/dev/null || echo 0
}

# Path to per-item reap-count file. Mirrors error_count_path.
reap_count_path() {
    local step="$1" order="$2" item="$3"
    echo "$REAP_COUNTS_DIR/${step}/${order}/${item//\//_}"
}

# SIGKILL the newest (highest start_epoch) inflight worker when available RAM
# falls below MEM_REAP_FLOOR_GIB. Called once per poll cycle from poll().
# Re-queues tier-0 items to priority.conf; tier-enumerated items are re-found
# automatically. Parks an item (no re-queue, ALERT) after 3 reaps.
mem_reap_newest() {
    [[ -f "$INFLIGHT" ]] || return
    local newest_pid="" newest_epoch=0
    local newest_tier="" newest_step="" newest_order="" newest_item=""

    while IFS='|' read -r pid tier step order item epoch; do
        [[ -z "$pid" ]] && continue
        kill -0 "$pid" 2>/dev/null || continue
        if (( epoch > newest_epoch )); then
            newest_epoch="$epoch"
            newest_pid="$pid"
            newest_tier="$tier"
            newest_step="$step"
            newest_order="$order"
            newest_item="$item"
        fi
    done < "$INFLIGHT"

    [[ -z "$newest_pid" ]] && return

    log_reap "pid=$newest_pid tier=$newest_tier step=$newest_step order=$newest_order item=$newest_item start_epoch=$newest_epoch reason=mem-reap"
    hold_rank_campaign "$newest_step" "$newest_order" "$newest_item" REAP
    # setsid makes the worker a process-group leader; kill -KILL -$pid kills the group.
    kill -KILL -"$newest_pid" 2>/dev/null || kill -KILL "$newest_pid" 2>/dev/null || true
    inflight_remove "$newest_pid"
    lock_release "$newest_step" "$newest_order" "$newest_item"
    rm -f "$STUCK_TIERS_DIR/$newest_pid" 2>/dev/null || true

    # Track reap count; park after 3 reaps instead of re-queuing.
    local rpath
    rpath="$(reap_count_path "$newest_step" "$newest_order" "$newest_item")"
    mkdir -p "$(dirname "$rpath")"
    local rcount=0
    [[ -f "$rpath" ]] && rcount="$(cat "$rpath" 2>/dev/null || echo 0)"
    rcount=$(( rcount + 1 ))
    printf '%s\n' "$rcount" > "$rpath"

    if (( rcount >= 3 )); then
        touch "${rpath}.park"
        log_warn "ALERT mem-reap-park step=$newest_step order=$newest_order item=$newest_item reap_count=$rcount — parked (needs quiet-box window)"
    else
        if [[ "$newest_tier" == "0" ]]; then
            printf 'step=%s order=%s item=%s do_over=true\n' \
                "$newest_step" "$newest_order" "$newest_item" >> "$PRIORITY"
            log_info "mem_reap: re-queued tier-0 step=$newest_step order=$newest_order item=$newest_item"
        fi
        # Tier-enumerated items are re-found automatically — no re-queue needed.
    fi
}

# Append one RSS sample per inflight worker to memory.log.
# Format: epoch|pid|item|rss_kb  (index joined offline from DATA records).
# Called every ~12th 5-s main-loop tick (≈1/min) from main().
log_memory_rss() {
    [[ -f "$INFLIGHT" ]] || return
    local epoch
    epoch="$(date +%s)"
    while IFS='|' read -r pid tier step order item start_epoch; do
        [[ -z "$pid" ]] && continue
        kill -0 "$pid" 2>/dev/null || continue
        local rss_kb
        rss_kb="$(awk '/^VmRSS:/{print $2; exit}' "/proc/$pid/status" 2>/dev/null || echo 0)"
        printf '%s|%s|%s|%s\n' "$epoch" "$pid" "$item" "${rss_kb:-0}" >> "$MEMORY_LOG"
    done < "$INFLIGHT"
}

# ─────────────────────────────────────────────────────────────────────────────
# Worker reaping
# ─────────────────────────────────────────────────────────────────────────────
reap_workers() {
    [[ -f "$INFLIGHT" ]] || return
    local tmp="$INFLIGHT.reap.$$"
    : > "$tmp"  # start empty; live rows appended below, dead rows pruned

    while IFS='|' read -r pid tier step order item epoch; do
        [[ -z "$pid" ]] && continue
        if kill -0 "$pid" 2>/dev/null; then
            # Still running — keep in inflight
            printf '%s|%s|%s|%s|%s|%s\n' "$pid" "$tier" "$step" "$order" "$item" "$epoch" >> "$tmp"
            continue
        fi

        # Process finished — read its output log
        local out_log="$DISPATCH_DIR/logs/worker-${pid}.out"
        local dispatch_line=""
        dispatch_line="$(grep '^DISPATCH:' "$out_log" 2>/dev/null | tail -1 || true)"

        local elapsed=$(( $(date +%s) - epoch ))

        local status="SILENT_EXIT"
        if [[ -z "$dispatch_line" ]]; then
            # #275 / he-h7q9: classify the silent exit so daily rates per
            # failure mode are recoverable. The fingerprint is written as a
            # JSON sidecar under $FINGERPRINT_DIR_BASE/<YYYY-MM-DD>/.
            local fp_class
            fp_class="$(fingerprint_silent_exit "$pid" "$step" "$order" "$item" "$elapsed")"
            log_error "worker pid=$pid step=$step order=$order item=$item: no DISPATCH: line (exit without status; fp=$fp_class) elapsed=${elapsed}s"
            record_error_and_check_max "$step" "$order" "$item" "$fp_class"
        else
            local reason
            status="$(echo "$dispatch_line" | sed 's/^DISPATCH: //' | cut -d' ' -f1)"
            reason="$(echo "$dispatch_line" | grep -o 'reason=[^ ]*' | cut -d= -f2 || echo unknown)"
            case "$status" in
                DONE)  log_done  "step=$step order=$order item=$item reason=$reason elapsed=${elapsed}s" ;;
                SKIP)  log_skip  "step=$step order=$order item=$item reason=$reason" ;;
                WAIT)  log_warn  "step=$step order=$order item=$item WAITING reason=$reason (will retry)"
                       record_error_and_check_max "$step" "$order" "$item" "$reason"
                       ;;
                ERROR) log_error "step=$step order=$order item=$item ERROR reason=$reason elapsed=${elapsed}s"
                       record_error_and_check_max "$step" "$order" "$item" "$reason"
                       ;;
                *)     log_error "step=$step order=$order item=$item unknown status='$status'" ;;
            esac
        fi

        hold_rank_campaign "$step" "$order" "$item" "$status"
        lock_release "$step" "$order" "$item"
        # #296: clean up stuck-tier sidecar if the worker had one
        rm -f "$STUCK_TIERS_DIR/$pid" 2>/dev/null || true
        # Don't re-add to inflight — it's done
    done < "$INFLIGHT"
    mv "$tmp" "$INFLIGHT" 2>/dev/null || true
}

# Clean up stale locks (lock dir exists but PID is dead)
cleanup_stale_locks() {
    [[ -d "$LOCKS_DIR" ]] || return
    find "$LOCKS_DIR" -mindepth 3 -maxdepth 3 -type d | while read -r lockdir; do
        local pid_file="$lockdir/pid"
        [[ -f "$pid_file" ]] || continue
        local pid
        pid="$(cat "$pid_file")"
        if ! kill -0 "$pid" 2>/dev/null; then
            rm -rf "$lockdir"
            log_warn "cleaned stale lock $lockdir (pid=$pid dead)"
        fi
    done
}

# Detect Magma workers outside dispatcher control + workers stuck without
# DISPATCH update past a threshold (#278). Log-only — never auto-kill.
#
# Two classes of finding:
#
#   ORPHAN — a running `magma … dispatch-*.mag` process whose PID is NOT in
#            inflight.txt. Sources include: pre-existing workers from a
#            crashed dispatch session, hand-started `mini-crunch.sh` workers,
#            ad-hoc dispatch-add.sh invocations that left strays, or
#            re-spawned workers after a kill-sweep where inflight was
#            externally truncated. Risks: stale-code writes to DATA/ that
#            the reaper cannot reconcile; CPU/RAM held without dispatcher
#            visibility (yesterday's 7-process incident).
#
#   STUCK  — a worker in inflight whose elapsed time exceeds
#            ORPHAN_STUCK_THRESHOLD_SEC (default 6h = 21600s) with no
#            DISPATCH line yet observed in its worker-<pid>.out. May be
#            legitimately slow (some ranks-gamma0 cross 8h+) — informational
#            log, not an error.
#
# Both are logged via log_warn. Operator runs `kill -TERM <pid>` if they
# decide. Auto-kill would race with legitimate long-running work.
#
# #296: STUCK warnings are tiered. A worker that has been stuck for ~24h would
# otherwise log_warn once per poll cycle (every POLL_INTERVAL ≈ 5min — up to
# 288 identical WARNs over 24h, drowning the log). Instead, WARN only when the
# elapsed time first crosses a tier boundary: 6h, 12h, 16h, 20h, 24h, 28h, 32h, …
# (first jump 6h, then every 4h). Per-PID sidecar file at
# $STUCK_TIERS_DIR/<pid> stores the last tier that was WARN'd; we only WARN
# again when current_tier > last_tier. reap_workers removes the sidecar when
# the worker exits.
stuck_tier_for_age() {
    # Args: age_in_seconds. Echoes the highest tier (in hours) at or below
    # the given age. Tiers: 0 (below threshold), 6, 12, 16, 20, 24, 28, 32, …
    local age_sec=$1
    local age_h=$(( age_sec / 3600 ))
    if (( age_h < 6  )); then echo 0;  return; fi
    if (( age_h < 12 )); then echo 6;  return; fi
    # ≥12h: tier is 12 + 4*floor((age_h - 12)/4)
    local n=$(( (age_h - 12) / 4 ))
    echo $(( 12 + n * 4 ))
}

detect_orphans_and_stuck() {
    [[ -f "$INFLIGHT" ]] || return
    local threshold="${ORPHAN_STUCK_THRESHOLD_SEC:-21600}"
    local me="${USER:-$(id -un)}"
    local logs="$DISPATCH_DIR/logs"

    mkdir -p "$STUCK_TIERS_DIR"

    # Collect tracked PIDs (column 1 of inflight)
    local tracked
    tracked="$(awk -F'|' '{print $1}' "$INFLIGHT" | sort -u)"

    # 1. ORPHAN detection: enumerate Magma processes running a dispatch-*.mag
    local pids
    pids="$(pgrep -u "$me" -f 'magma.*dispatch-.*\.mag' 2>/dev/null || true)"
    [[ -z "$pids" ]] && pids=""

    while IFS= read -r pid; do
        [[ -z "$pid" ]] && continue
        # Tracked? skip.
        if printf '%s\n' "$tracked" | grep -q "^${pid}$"; then continue; fi
        # Not tracked → orphan. Pull cmdline + elapsed for the log line.
        local cmd elapsed
        cmd="$(ps -p "$pid" -o command= 2>/dev/null | head -1 | awk '{print $NF}')"
        elapsed="$(ps -p "$pid" -o etimes= 2>/dev/null | tr -d ' ')"
        [[ -z "$elapsed" ]] && elapsed=0
        log_warn "orphan magma worker pid=$pid elapsed=${elapsed}s cmd=$cmd (not in inflight; no reaper attribution)"
    done <<< "$pids"

    # 2. STUCK detection: tracked PIDs in inflight, elapsed > threshold, no DISPATCH line yet.
    #     Tiered WARN (#296): only emit when current tier > last-reported tier.
    while IFS='|' read -r pid tier step order item epoch; do
        [[ -z "$pid" ]] && continue
        kill -0 "$pid" 2>/dev/null || continue
        local now=$(date +%s)
        local age=$(( now - epoch ))
        (( age > threshold )) || continue
        local out_log="$logs/worker-${pid}.out"
        if [[ -f "$out_log" ]] && grep -q '^DISPATCH:' "$out_log" 2>/dev/null; then
            continue   # already emitted a DISPATCH line, not stuck
        fi
        local current_tier last_tier=0
        current_tier="$(stuck_tier_for_age "$age")"
        (( current_tier == 0 )) && continue   # below threshold tier; shouldn't happen given the gate above
        local sidecar="$STUCK_TIERS_DIR/$pid"
        if [[ -f "$sidecar" ]]; then
            last_tier="$(cat "$sidecar" 2>/dev/null || echo 0)"
            [[ -z "$last_tier" ]] && last_tier=0
        fi
        (( current_tier > last_tier )) || continue
        printf '%s\n' "$current_tier" > "$sidecar"
        log_warn "stuck worker pid=$pid step=$step order=$order item=$item elapsed=${age}s tier=${current_tier}h (no DISPATCH line; threshold=${threshold}s)"
    done < "$INFLIGHT"
}

# ─────────────────────────────────────────────────────────────────────────────
# Discovery: scan cbmf dirs for new eigenform files
# ─────────────────────────────────────────────────────────────────────────────
check_discovery() {
    local cbmf_dirs=(
        "$DATA_DIR/cbmf_gamma0_eigenforms"
        "$DATA_DIR/cbmf_sub_eigenforms"
    )
    local new_files=()
    for cbmf_dir in "${cbmf_dirs[@]}"; do
        [[ -d "$cbmf_dir" ]] || continue
        # Files newer than last scan
        while IFS= read -r f; do
            new_files+=("$f")
        done < <(find "$cbmf_dir" -type f -newer "$SESSION_EF" 2>/dev/null || true)
    done

    [[ ${#new_files[@]} -eq 0 ]] && return
    send_discovery_email "${new_files[@]}"
    # Touch session-ef.log so next scan uses this timestamp as baseline
    touch "$SESSION_EF"
}

# ─────────────────────────────────────────────────────────────────────────────
# Work item enumeration
# ─────────────────────────────────────────────────────────────────────────────

# List one order label per algebra that still needs SL2 computed.
# Reads from DATA/orders/ (all 144 orders). SL2 files are keyed by algebra
# label (e.g. sl2/3.1_a), not order label, so we extract the first two
# dot-separated fields from each order label as the algebra label and deduplicate.
# Emits the first (lexicographic) order label for each algebra lacking a sl2 file.
#
# Math-eligibility filter (#277): the sl2 intrinsic requires the order to be
# both norm-Euclidean (field 6 == 't') AND *-invariant (field 7 == 't'). Orders
# failing either condition cause the worker to runtime-error every 5-min cycle
# with "Not implemented for orders which are not norm-euclidean and invariant
# under the star involution". Filter at queue-build time to prevent the
# infinite retry loop. Reproducers: 3.1_6.m144..., 3.2_5.m400... (is_si='f').
#
# Order DATA file column layout (alphabetical attrs per LMFDBCliffOrd_ATTRS):
#   1 basis | 2 clifford_algebra | 3 dimension | 4 discriminant
#   5 is_maximal | 6 is_norm_euclidean | 7 is_star_invariant
#   8 label | 9 label_old | 10 timing
enum_pending_sl2() {
    local dim="$1"
    local orders_dir="$DATA_DIR/orders"
    local sl2_dir="$DATA_DIR/sl2"
    [[ -d "$orders_dir" ]] || return
    local seen_algebras=""
    for f in "$orders_dir"/${dim}.*; do
        [[ -f "$f" ]] || continue
        local order_lbl alg_lbl
        order_lbl="$(basename "$f")"
        alg_lbl="$(echo "$order_lbl" | cut -d. -f1,2)"
        # Skip if SL2 already computed (sl2 file keyed by algebra label)
        [[ -f "$sl2_dir/$alg_lbl" ]] && continue
        # Skip if we already emitted an order for this algebra this pass
        [[ "$seen_algebras" == *"|${alg_lbl}|"* ]] && continue
        # #277: skip orders the sl2 intrinsic mathematically cannot compute
        local is_ne is_si
        IFS='|' read -r _ _ _ _ _ is_ne is_si _ < "$f"
        [[ "$is_ne" == "t" && "$is_si" == "t" ]] || continue
        # #321 extension: skip excluded orders so the SL2 prerequisite isn't built
        # for orders that no downstream tier will compute on. Without this filter
        # tier 3 would happily produce sl2/<alg_lbl> for a non-maximal order even
        # though tiers 4-9 all skip it via enum_orders_for_dim.
        local _excl _excluded=0
        for _excl in ${DISPATCH_EXCLUDE_ORDERS:-}; do
            [[ "$order_lbl" == "$_excl" ]] && _excluded=1 && break
        done
        [[ $_excluded -eq 1 ]] && continue
        seen_algebras="${seen_algebras}|${alg_lbl}|"
        echo "$order_lbl"
    done
}

# List order labels for a given dim from DATA/sl2/
enum_orders_for_dim() {
    local dim="$1"
    local sl2_dir="$DATA_DIR/sl2"
    [[ -d "$sl2_dir" ]] || return
    for f in "$sl2_dir"/*; do
        [[ -f "$f" ]] || continue
        # sl2 files: each line is a pipe-delimited LMFDB record; field 7 is the order label
        while IFS='|' read -r _ _ _ _ _ _ label _; do
            [[ -z "$label" ]] && continue
            # #321: skip orders in DISPATCH_EXCLUDE_ORDERS (exact full-label match).
            local _skip=0 _excl
            for _excl in ${DISPATCH_EXCLUDE_ORDERS:-}; do
                [[ "$label" == "$_excl" ]] && _skip=1 && break
            done
            [[ "$_skip" -eq 1 ]] && continue
            local d
            d="$(echo "$label" | cut -d. -f1)"
            if [[ "$dim" == "5" ]]; then
                [[ "$d" -ge 5 ]] 2>/dev/null && echo "$label"
            else
                [[ "$d" == "$dim" ]] && echo "$label"
            fi
        done < "$f"
    done
}

# List all gamma0 labels for an order (v2 scheme: one file per label)
enum_gamma0_labels() {
    local order="$1"
    local g0_dir="$DATA_DIR/gamma0/$order"
    [[ -d "$g0_dir" ]] || return
    for f in "$g0_dir"/*; do
        [[ -f "$f" ]] || continue
        basename "$f"
    done
}

# List all sub labels for an order
enum_sub_labels() {
    local order="$1"
    local sub_dir="$DATA_DIR/subgroups/$order"
    [[ -d "$sub_dir" ]] || return
    for f in "$sub_dir"/*; do
        [[ -f "$f" ]] || continue
        basename "$f"
    done
}

# Extract the pdet field from a gamma0 label of the form <order>.<pdet>.<index>.
# Since <order> itself contains dots, pdet is the second-to-last `.`-separated
# component. Returns "0" on parse failure (a cap comparison of pdet=0 against a
# positive cap will pass, but the caller should already have validated the label
# upstream; 0 here is "couldn't tell, default to permissive").
label_pdet() {
    local label="$1"
    local p
    p="$(echo "$label" | awk -F. '{print $(NF-1)}')"
    [[ "$p" =~ ^[0-9]+$ ]] && echo "$p" || echo "0"
}

# Extract the index field from a sub label of the form
# <order>.<index>.<base62-hash>. Same NF-1 position as label_pdet (the two label
# schemes happen to share the second-to-last-component convention even though
# they encode different quantities).
label_sub_index() {
    local label="$1"
    local i
    i="$(echo "$label" | awk -F. '{print $(NF-1)}')"
    [[ "$i" =~ ^[0-9]+$ ]] && echo "$i" || echo "0"
}

# Check if a gamma0 label is terminally done for cbmf-gamma0. True iff EITHER
# an eigenform file exists, OR the source gamma0 file has homological_rank == 0
# (no cuspidal eigenforms can exist, so nothing further will ever be computed).
# Schema: field 6 = homological_rank in LMFDBGrpSL2CliffGamma0_ATTRS (17-field
# alphabetical order; see gamma0_has_ranks comment below for the full list).
# The hrank=0 branch ONLY fires when the file exists AND the value is literally
# '0' — '\N' (rank not yet computed) and '' (malformed) both leave it pending,
# and a missing file means the item isn't enumerated yet so it stays pending too.
# Source-data-implied DONE (#267) — folds in what the prior pre-filter checked.
cbmf_gamma0_done() {
    local order="$1" label="$2"
    local ef_dir="$DATA_DIR/cbmf_gamma0_eigenforms/$order"
    [[ -d "$ef_dir" ]] && ls "$ef_dir/$label-"* 2>/dev/null | grep -q . && return 0
    local f="$DATA_DIR/gamma0/$order/$label"
    if [[ -f "$f" ]]; then
        local hrank
        hrank="$(cut -d'|' -f6 "$f" 2>/dev/null)"
        [[ "$hrank" == '0' ]] && return 0
    fi
    return 1
}

# Check if a sub label is terminally done for cbmf-sub. True iff EITHER
# an eigenform file exists, OR the source subgroup file has homological_rank == 0
# (no cuspidal eigenforms can exist, so nothing further will ever be computed).
# Schema: field 6 = homological_rank in LMFDBPSL2GrpCliffSub_ATTRS (24-field
# alphabetical order; see sub_has_ranks comment below for the full list).
# Same '0'-literal guard as cbmf_gamma0_done: '\N' / '' / missing file all
# leave the item pending. Source-data-implied DONE (#267).
cbmf_sub_done() {
    local order="$1" label="$2"
    local ef_dir="$DATA_DIR/cbmf_sub_eigenforms/$order"
    [[ -d "$ef_dir" ]] && ls "$ef_dir/$label-"* 2>/dev/null | grep -q . && return 0
    local f="$DATA_DIR/subgroups/$order/$label"
    if [[ -f "$f" ]]; then
        local hrank
        hrank="$(cut -d'|' -f6 "$f" 2>/dev/null)"
        [[ "$hrank" == '0' ]] && return 0
    fi
    return 1
}

# Check if a gamma0 label is terminally done for hecke-gamma0-ab. True iff
# a packet flat-file exists, OR the source gamma0 file has homological_rank == 0.
hecke_gamma0_ab_done() {
    local order="$1" label="$2"
    [[ -f "$DATA_DIR/hecke_gamma0_abelianization/$order/$label" ]] && return 0
    local f="$DATA_DIR/gamma0/$order/$label"
    if [[ -f "$f" ]]; then
        local hrank
        hrank="$(cut -d'|' -f6 "$f" 2>/dev/null)"
        [[ "$hrank" == '0' ]] && return 0
    fi
    return 1
}

# Check if a gamma0 label has homological_rank computed. True iff
# homological_rank (col 6) is populated (not '\N', not empty).
# manin_rank is not written by the rank-discovery campaign. The later
# gold-standard path writes it only after independently computed Manin rank
# agrees with homological_rank + num_cusps - 1.
gamma0_has_ranks() {
    # LMFDBGrpSL2CliffGamma0_ATTRS (17-field alphabetical order):
    # abelianization(1) defining_element(2) defining_element_label(3)
    # fp_coset_representatives(4) fp_generators(5) homological_rank(6)
    # index(7) label(8) level_norm(9) manin_rank(10) ...
    #
    # Semantics change 2026-06-30 (he-5v8b follow-up): treat homological_rank
    # alone as the ranks-tier's done-signal. A later Manin certification pass
    # owns writing manin_rank after it verifies the rank identity.
    local order="$1" label="$2"
    local f="$DATA_DIR/gamma0/$order/$label"
    [[ -f "$f" ]] || return 1
    local hrank
    hrank="$(cut -d'|' -f6 "$f" 2>/dev/null || echo '\N')"
    [[ "$hrank" != '\N' && -n "$hrank" ]]
}

# Check if subs of a specific index have already been enumerated for an order.
# Returns true iff DATA/subgroups/<order>/ contains at least one file whose
# name begins with <order>.<idx>. — meaning make_subs_single wrote output.
subs_index_done() {
    local order="$1" idx="$2"
    local sub_dir="$DATA_DIR/subgroups/$order"
    [[ -d "$sub_dir" ]] || return 1
    # Match subgroup files (.label) OR the no_subgroups sentinel (.empty).
    find "$sub_dir" -maxdepth 1 \
        \( -name "${order}.${idx}.*" -o -name "${order}.${idx}.empty" \) \
        -type f | grep -q .
}

# Check if a gamma0-prime-power label has been written.
# The candidate cache (see enum_pending_gamma0_pp) stores the expected file
# name in field 2; this helper just stats it.
gamma0_pp_done() {
    local order="$1" label="$2"
    [[ -f "$DATA_DIR/gamma0/$order/$label" ]]
}

# Check if a gamma0-composite label has been written.
# Per Pink's is_pending edge-case table (and Trans's gamma0_pp_done sibling):
# 0-byte file counts as DONE — Magma PrintFile is atomic, so 0 bytes means
# the writer crashed before reaching the write call; manual cleanup required,
# not auto-retry. (#256 inbox reconciliation 13:42:29.)
gamma0_comp_done() {
    local order="$1" label="$2"
    [[ -f "$DATA_DIR/gamma0/$order/$label" ]]
}

# Check if a sub label has ranks computed. True iff BOTH manin_rank (col 14)
# AND homological_rank (col 6) are populated (not '\N', not empty).
# Symmetric to gamma0_has_ranks — if either is '\N' the ranks tier (ranks-subs,
# tier 8) still owes work and cbmf-sub should not pick the item up yet (#265
# reopen).
sub_has_ranks() {
    # LMFDBPSL2GrpCliffSub_ATTRS (24-field alphabetical order):
    # abelian_rank(1) CosetTablePerms(2) cusp_representatives(3) generators_fp(4)
    # generators_matrix(5) homological_rank(6) index(7) involutions(8)
    # known_conjugate_intersection(9) known_gamma0_level(10) known_level_pdet(11)
    # label(12) low_index_number(13) manin_rank(14) ...
    local order="$1" label="$2"
    local f="$DATA_DIR/subgroups/$order/$label"
    [[ -f "$f" ]] || return 1
    local manin_rank hrank
    manin_rank="$(cut -d'|' -f14 "$f" 2>/dev/null || echo '\N')"
    hrank="$(cut -d'|' -f6 "$f" 2>/dev/null || echo '\N')"
    [[ "$manin_rank" != '\N' && -n "$manin_rank" \
       && "$hrank" != '\N' && -n "$hrank" ]]
}

# Enumerate pending cbmf-gamma0 items: (order, gamma0_label) pairs.
# cbmf_gamma0_done catches both (a) eigenforms already written and
# (b) source data with homological_rank=0 — the latter is the #267 fix.
# Items whose pdet exceeds CBMF_PDET_MAX_D<dim> are skipped (0 = unlimited).
enum_pending_cbmf_gamma0() {
    local dim="$1"
    local bound_var="CBMF_PDET_MAX_D${dim}"
    local pdet_cap="${!bound_var:-20}"
    while IFS= read -r order; do
        while IFS= read -r label; do
            item_inflight "cbmf-gamma0" "$order" "$label" && continue
            cbmf_gamma0_done "$order" "$label" && continue
            gamma0_has_ranks "$order" "$label" || continue
            local pdet; pdet="$(label_pdet "$label")"
            (( pdet_cap == 0 || pdet <= pdet_cap )) || continue
            printf '%s\t%s\n' "$order" "$label"
        done < <(enum_gamma0_labels "$order")
    done < <(enum_orders_for_dim "$dim" | sort -u)
}

# Enumerate pending cbmf-sub items. See enum_pending_cbmf_gamma0 — cbmf_sub_done
# subsumes hrank=0 detection (#267).
# Sub labels are <order>.<index>.<hash> (no pdet), so we cap on index via
# SUBS_MAX_INDEX (0 = unlimited) instead of a new var.
enum_pending_cbmf_sub() {
    local dim="$1"
    local idx_cap="${SUBS_MAX_INDEX:-20}"
    while IFS= read -r order; do
        while IFS= read -r label; do
            item_inflight "cbmf-sub" "$order" "$label" && continue
            cbmf_sub_done "$order" "$label" && continue
            sub_has_ranks "$order" "$label" || continue
            local idx; idx="$(label_sub_index "$label")"
            (( idx_cap == 0 || idx <= idx_cap )) || continue
            printf '%s\t%s\n' "$order" "$label"
        done < <(enum_sub_labels "$order")
    done < <(enum_orders_for_dim "$dim" | sort -u)
}

# Enumerate pending ranks-gamma0 items.
# Items whose pdet exceeds RANKS_PDET_MAX_D<dim> are skipped (0 = unlimited).
# Optional campaign manifests are exact labels, one per line. Missing manifests
# fail closed. A failed rank holds only this lane until an operator reviews it.
rank_campaign_allows() {
    local label="$1"
    if [[ "${RANKS_GAMMA0_HOLD_ON_FAILURE:-false}" == true \
          && -f "$DISPATCH_DIR/ranks-gamma0.hold" ]]; then
        return 1
    fi
    [[ -z "${RANKS_GAMMA0_TARGETS_FILE:-}" ]] && return 0
    [[ -r "$RANKS_GAMMA0_TARGETS_FILE" ]] || return 1
    grep -Fxq -- "$label" "$RANKS_GAMMA0_TARGETS_FILE"
}

hold_rank_campaign() {
    local step="$1" order="$2" item="$3" status="$4"
    [[ "$step" == ranks-gamma0 \
       && "${RANKS_GAMMA0_HOLD_ON_FAILURE:-false}" == true ]] || return 0
    if [[ "$status" == DONE || "$status" == SKIP ]] \
       && gamma0_has_ranks "$order" "$item"; then
        return 0
    fi
    printf 'step=%s order=%s item=%s status=%s\n' \
        "$step" "$order" "$item" "$status" > "$DISPATCH_DIR/ranks-gamma0.hold"
    log_warn "rank campaign held: order=$order item=$item status=$status; operator review required"
}

enum_pending_ranks_gamma0() {
    local dim="$1"
    local bound_var="RANKS_PDET_MAX_D${dim}"
    local pdet_cap="${!bound_var:-20}"
    while IFS= read -r order; do
        while IFS= read -r label; do
            rank_campaign_allows "$label" || continue
            item_inflight "ranks-gamma0" "$order" "$label" && continue
            gamma0_has_ranks "$order" "$label" && continue
            local pdet; pdet="$(label_pdet "$label")"
            (( pdet_cap == 0 || pdet <= pdet_cap )) || continue
            printf '%s\t%s\n' "$order" "$label"
        done < <(enum_gamma0_labels "$order")
    done < <(enum_orders_for_dim "$dim" | sort -u)
}

# Enumerate pending subs items: (order, "index=N") pairs.
# Emits exactly one item per order — "index=SUBS_MAX_INDEX" — rather than one
# per intermediate index. LowIndexSubgroups(G, max_idx) computes all indices
# 1..max_idx in a single pass; the worker's do_over:=false flag skips
# already-written subgroups, so a single dispatch at the cap handles all
# outstanding work. Intermediate-index inflight entries (e.g. from manual
# dispatch-add overrides) are irrelevant to this path. (#307)
# Item format "index=N" matches DISPATCH_ITEM expected by dispatch-subs.mag.
enum_pending_subs() {
    local dim="$1"
    local max_idx="${SUBS_MAX_INDEX:-50}"
    local item="index=$max_idx"
    while IFS= read -r order; do
        item_inflight "subs" "$order" "$item" && continue
        subs_index_done "$order" "$max_idx" && continue
        printf '%s\t%s\n' "$order" "$item"
    done < <(enum_orders_for_dim "$dim" | sort -u)
}

# Path to the per-(step, order) candidate cache used by the bash-side enum.
# Cache format: one "<item>\t<expected_label>" tuple per line, where <item>
# is the DISPATCH_ITEM string (e.g. "matrix=[[1,0],[0,5]]") and <expected_label>
# is the on-disk filename to check for done-ness.
enum_cache_path() {
    local step="$1" order="$2"
    echo "$DISPATCH_DIR/enum-cache/$step/$order.candidates"
}

# Refresh the gamma0-prime-power candidate cache for one order.
# - In production: shells out to dispatch-enum.mag (Pink, #256 lock #11) which
#   runs SNF enumeration in Magma and emits one tuple per line.
# - In tests: callers set DISPATCH_ENUM_TEST_MODE=1 and seed the cache file
#   themselves to bypass Magma. The TTL check is also skipped in test mode.
# Cache TTL = POLL_INTERVAL (5 min); bounds worst-case re-spawn window per
# Collision round-1 concern #2 (#256 lock #11).
# pdet_max is the per-dim PDET bound (PP_PDET_MAX_D<dim>); the caller
# (enum_pending_gamma0_pp) picks the right value for the dim being scanned.
refresh_gamma0_pp_candidates() {
    local order="$1" pdet_max="$2"
    local cache; cache="$(enum_cache_path "gamma0-pp" "$order")"
    [[ "${DISPATCH_ENUM_TEST_MODE:-0}" == "1" ]] && return 0
    local age=0
    if [[ -f "$cache" ]]; then
        local now mtime
        now="$(date +%s)"
        mtime="$(stat -c %Y "$cache" 2>/dev/null || stat -f %m "$cache" 2>/dev/null || echo 0)"
        age=$(( now - mtime ))
    fi
    [[ -f "$cache" && $age -lt $POLL_INTERVAL ]] && return 0
    mkdir -p "$(dirname "$cache")"
    (
        cd "$DISPATCH_MAG_DIR" 2>/dev/null && \
        DISPATCH_STEP=gamma0-pp \
        DISPATCH_ORDER="$order" \
        DISPATCH_PDET_MAX="$pdet_max" \
        magma -b dispatch-enum.mag 2>/dev/null
    ) > "$cache.tmp" 2>/dev/null && mv "$cache.tmp" "$cache" || rm -f "$cache.tmp"
}

# Enumerate pending gamma0-prime-power items: (order, "matrix=[[...]]") pairs.
# Reads the candidate cache populated by refresh_gamma0_pp_candidates and
# filters out items whose target Γ₀ label is already on disk (gamma0_pp_done)
# or already inflight. Item format matches DISPATCH_ITEM expected by
# dispatch-gamma0.mag (DISPATCH_STEP=gamma0-pp).
# PDET bound is picked per-dim from PP_PDET_MAX_D<dim> (Pink schema).
enum_pending_gamma0_pp() {
    local dim="$1"
    local bound_var="PP_PDET_MAX_D${dim}"
    local pdet_max="${!bound_var:-7}"     # fallback 7 matches Pink's dim≥5 default
    while IFS= read -r order; do
        refresh_gamma0_pp_candidates "$order" "$pdet_max"
        local cache; cache="$(enum_cache_path "gamma0-pp" "$order")"
        [[ -f "$cache" ]] || continue
        while IFS=$'\t' read -r item expected_label; do
            # #291: dispatch-enum.mag emits "# PROGRESS ..." lines on stdout
            # for visibility — skip them here so they don't get parsed as items.
            [[ "$item" == \#* ]] && continue
            [[ -z "$item" || -z "$expected_label" ]] && continue
            # Recheck warm caches after a bound decrease; malformed labels fail closed.
            local pdet; pdet="$(label_pdet "$expected_label")"
            (( pdet > 0 && pdet <= pdet_max )) || continue
            item_inflight "gamma0-pp" "$order" "$item" && continue
            gamma0_pp_done "$order" "$expected_label" && continue
            printf '%s\t%s\n' "$order" "$item"
        done < "$cache"
    done < <(enum_orders_for_dim "$dim" | sort -u)
}

# Count items in the gamma0-pp candidate cache that are still pending across
# all active dims — used by fill_slots to size the MIN-floor reservation.
# This is a lightweight count; it does NOT spawn, just sums enum output.
count_pending_gamma0_pp_all_dims() {
    local total=0 dim count
    for dim in $(echo "$DIMS" | tr ',' ' '); do
        count="$(enum_pending_gamma0_pp "$dim" | wc -l | tr -d ' ')"
        total=$(( total + count ))
    done
    echo "$total"
}

# Enumerate pending ranks-subs items
enum_pending_ranks_subs() {
    local dim="$1"
    while IFS= read -r order; do
        while IFS= read -r label; do
            item_inflight "ranks-subs" "$order" "$label" && continue
            sub_has_ranks "$order" "$label" && continue
            printf '%s\t%s\n' "$order" "$label"
        done < <(enum_sub_labels "$order")
    done < <(enum_orders_for_dim "$dim" | sort -u)
}

# Refresh the gamma0-composite candidate cache for one order.
# Sibling of tier-4's refresh_gamma0_pp_candidates. Shells out to
# dispatch-enum.mag with DISPATCH_STEP=gamma0-comp; the Magma side filters
# snfs_by_det by `not IsPrimePower(k)` and emits composite SNFs as
# "<item>\t<expected_label>" tab-separated tuples. TTL = POLL_INTERVAL (5 min),
# bounding worst-case double-dispatch to one poll cycle per #256 lock #11.
# In tests, DISPATCH_ENUM_TEST_MODE=1 bypasses the Magma spawn (cache file is
# pre-seeded by the harness).
# pdet_max is the per-dim PDET bound (COMP_PDET_MAX_D<dim>); the caller
# (enum_pending_gamma0_comp) picks the right value for the dim being scanned.
refresh_gamma0_comp_candidates() {
    local order="$1" pdet_max="$2"
    local cache; cache="$(enum_cache_path "gamma0-comp" "$order")"
    [[ "${DISPATCH_ENUM_TEST_MODE:-0}" == "1" ]] && return 0
    local age=0
    if [[ -f "$cache" ]]; then
        local now mtime
        now="$(date +%s)"
        mtime="$(stat -c %Y "$cache" 2>/dev/null || stat -f %m "$cache" 2>/dev/null || echo 0)"
        age=$(( now - mtime ))
    fi
    [[ -f "$cache" && $age -lt $POLL_INTERVAL ]] && return 0
    mkdir -p "$(dirname "$cache")"
    (
        cd "$DISPATCH_MAG_DIR" 2>/dev/null && \
        DISPATCH_STEP=gamma0-comp \
        DISPATCH_ORDER="$order" \
        DISPATCH_PDET_MAX="$pdet_max" \
        magma -b dispatch-enum.mag 2>/dev/null
    ) > "$cache.tmp" 2>/dev/null && mv "$cache.tmp" "$cache" || rm -f "$cache.tmp"
}

# Enumerate pending gamma0-composite items: (order, "matrix=[[...]]") pairs.
# Reads the candidate cache populated by refresh_gamma0_comp_candidates and
# filters out items that are already done / already inflight / have missing
# prime-power prerequisites.
#
# Cache row schema (#311 update): tab-separated 4 columns
#   <item>\t<expected_label>\t<pp_prereq_a>\t<pp_prereq_b>
# pp_prereq_a / pp_prereq_b carry the gamma0 labels of the coprime
# factorization D_alpha / D_beta from snf_collisions (see dispatch-enum.mag's
# emit_from_snfs_by_det). Empty means the composite has no stored coprime
# factorization (SNF is irreducible / non-decomposable), or this is a legacy
# 2-column cache row pre-upgrade; we fall through to the existing worker-side
# WAIT/SKIP path in that case.
#
# Composite-DONE semantics (#256 lock #12, #311 refinement): composite is DONE
# iff the composite file is on disk. Pre-#311 the worker emitted
# `DISPATCH: WAIT reason=prime_power_not_found` whenever a PP prereq was
# missing, which respawned every ~270 s and burned a tier-6 slot per item per
# poll on doomed work. With the pre-filter we never spawn the worker in that
# case; tier-6 capacity goes to actually-ready composites or is released to
# other tiers.
# PDET bound is picked per-dim from COMP_PDET_MAX_D<dim> (parallel to tier-4).
enum_pending_gamma0_comp() {
    local dim="$1"
    local bound_var="COMP_PDET_MAX_D${dim}"
    local pdet_max="${!bound_var:-420}"   # fallback matches uniform make-config.conf
    while IFS= read -r order; do
        refresh_gamma0_comp_candidates "$order" "$pdet_max"
        local cache; cache="$(enum_cache_path "gamma0-comp" "$order")"
        [[ -f "$cache" ]] || continue
        while IFS=$'\t' read -r item expected_label pp_a pp_b; do
            # #291: skip dispatch-enum.mag's "# PROGRESS ..." trail lines.
            [[ "$item" == \#* ]] && continue
            [[ -z "$item" || -z "$expected_label" ]] && continue
            local pdet; pdet="$(label_pdet "$expected_label")"
            (( pdet > 0 && pdet <= pdet_max )) || continue
            item_inflight "gamma0-comp" "$order" "$item" && continue
            gamma0_comp_done "$order" "$expected_label" && continue
            # #311: skip if any non-empty PP prereq is not yet on disk. Empty
            # prereq columns mean "no stored coprime factorization" (or legacy
            # 2-column row); leave such rows to the worker's classification.
            if [[ -n "$pp_a" ]] && ! gamma0_pp_done "$order" "$pp_a"; then
                continue
            fi
            if [[ -n "$pp_b" ]] && ! gamma0_pp_done "$order" "$pp_b"; then
                continue
            fi
            printf '%s\t%s\n' "$order" "$item"
        done < "$cache"
    done < <(enum_orders_for_dim "$dim" | sort -u)
}

# True (rc=0) iff no file in DATA/orders/ matches <alg_lbl>.* — i.e. the algebra
# has no orders computed yet. Tier 2 dispatches per-algebra: one
# MakeOrdersSingle(alg_lbl) call writes all maximal orders for that algebra,
# and the count is only known after the Magma run. Pink's canonical sibling to
# the per-order-label is_pending_orders (see #256 round-3 inbox 12:41:37).
is_pending_orders_algebra() {
    local alg_lbl="$1"
    ls "$DATA_DIR/orders/${alg_lbl}."* 2>/dev/null | grep -q . && return 1
    return 0
}

# Enumerate pending tier-2 (orders) items: algebra labels not yet computed.
# Master list comes from magma/scripts/known-algebras.txt (committed; regenerated
# from SQUARES_DIM* in package-make.mag by the print_known_algebras intrinsic).
# Item granularity = algebra label (e.g. "2.1", "3.1_1") — dispatch-orders.mag
# computes ALL maximal orders for one algebra in a single worker.
enum_pending_orders() {
    local algebras_file="$REPO_DIR/scripts/known-algebras.txt"
    [[ -f "$algebras_file" ]] || return
    while IFS= read -r alg_lbl; do
        # Skip blanks and comment lines
        [[ -z "$alg_lbl" || "$alg_lbl" == \#* ]] && continue
        # Skip if this algebra is already done
        is_pending_orders_algebra "$alg_lbl" || continue
        # Skip if a worker is already in flight for this algebra
        item_inflight "orders" "" "$alg_lbl" && continue
        echo "$alg_lbl"
    done < "$algebras_file"
}

# ─────────────────────────────────────────────────────────────────────────────
# Spawning workers
# ─────────────────────────────────────────────────────────────────────────────
spawn_worker() {
    local tier="$1" step="$2" order="$3" item="$4" do_over="${5:-false}" route="${6:-}"
    local script=""

    if [[ "$step" == ranks-gamma0 ]]; then
        rank_campaign_allows "$item" || return 1
    fi

    case "$step" in
        cbmf-gamma0)    script="$DISPATCH_MAG_DIR/dispatch-cbmf.mag" ;;
        cbmf-sub)       script="$DISPATCH_MAG_DIR/dispatch-cbmf.mag" ;;
        hecke-gamma0-ab) script="$DISPATCH_MAG_DIR/dispatch-hecke-gamma0-ab.mag" ;;
        ranks-gamma0)   script="$DISPATCH_MAG_DIR/dispatch-ranks.mag" ;;
        ranks-subs)     script="$DISPATCH_MAG_DIR/dispatch-ranks.mag" ;;
        gamma0-pp)      script="$DISPATCH_MAG_DIR/dispatch-gamma0.mag" ;;
        gamma0-comp)    script="$DISPATCH_MAG_DIR/dispatch-gamma0.mag" ;;
        subs)           script="$DISPATCH_MAG_DIR/dispatch-subs.mag" ;;
        sl2)            script="$DISPATCH_MAG_DIR/dispatch-sl2.mag" ;;
        orders)         script="$DISPATCH_MAG_DIR/dispatch-orders.mag" ;;
        repair)         script="$DISPATCH_MAG_DIR/dispatch-repair-gamma0.mag" ;;
        *) log_error "spawn_worker: unknown step $step"; return 1 ;;
    esac

    [[ -f "$script" ]] || { log_error "dispatch script missing: $script"; return 1; }

    # #285: refuse to spawn if this item has already exceeded MAX_ITEM_ERRORS.
    # The skip-sentinel was set in record_error_and_check_max during a prior
    # reap_workers cycle. Operator clears it manually to allow retries.
    if should_skip_max_errors "$step" "$order" "$item"; then
        return 1
    fi

    lock_acquire "$step" "$order" "$item" || return 1   # already locked

    mkdir -p "$DISPATCH_DIR/logs"
    local out_log="$DISPATCH_DIR/logs/worker-$$.out"
    local err_log="$DISPATCH_DIR/logs/worker-$$.err"

    # Run from the dispatch script's directory so its relative
    # AttachSpec("../../hecke.spec") and SetLMFDBRootFolder("../../")
    # resolve correctly. The subshell isolates the cd from dispatch.sh's
    # own CWD.
    #
    # stderr is split from stdout into worker-<pid>.err for diagnostic clarity.
    # Pre-change used `2>&1` which merged streams; runtime errors landed in
    # worker-<pid>.out fine, but mixing made it harder to scan for error-only
    # content. See commit message for the (eval):1 caveat.
    #
    # #287: `setsid` detaches the worker into its own session so it survives
    # `tmux kill-session -t dispatch` (or any other SIGHUP to the parent shell).
    # Without this, restarting the dispatcher SIGHUPs every running worker —
    # 2026-06-11 lost ~55 ranks-gamma0 workers (some at 24h+ elapsed) to a
    # daemon restart that should have been transparent. setsid is in coreutils
    # on Linux; not available on macOS (this daemon only runs on UPF/Linux).
    setsid bash -c "
        cd '$DISPATCH_MAG_DIR' || exit 1
        export DISPATCH_STEP='$step'
        export DISPATCH_ORDER='$order'
        export DISPATCH_ITEM='$item'
        export DISPATCH_DATA_DIR='$DATA_DIR'
        export DISPATCH_DO_OVER='$do_over'
        export DISPATCH_ROUTE='$route'
        exec magma -b '$script'
    " > "$out_log" 2> "$err_log" < /dev/null &

    local pid=$!
    # Write pid to lock dir so cleanup_stale_locks can find it
    echo "$pid" > "$LOCKS_DIR/$(lock_key "$step" "$order" "$item")/pid"
    # Rename log files to include the real pid
    mv "$out_log" "$DISPATCH_DIR/logs/worker-${pid}.out" 2>/dev/null || true
    mv "$err_log" "$DISPATCH_DIR/logs/worker-${pid}.err" 2>/dev/null || true

    inflight_add "$pid" "$tier" "$step" "$order" "$item"
    log_start "tier=$tier step=$step order=$order item=$item pid=$pid"
}

# ─────────────────────────────────────────────────────────────────────────────
# Priority queue handling
# ─────────────────────────────────────────────────────────────────────────────
# priority.conf format (written by dispatch-add.sh):
#   step=cbmf order=2.1.m4.1.2.1.1.2.1.1 item=2.1.m4.1.2.1.1.2.1.1-17.3
#   step=ranks order=2.1.m4.1.2.1.1.2.1.1 item=2.1.m4.1.2.1.1.2.1.1-17.3
#   step=gamma0-comp order=... item=matrix=... pp_a=<gamma0_pp_label> pp_b=<gamma0_pp_label>
# Lines starting with '#' are comments; blank lines ignored.
drain_priority_queue() {
    local slots_remaining="$1"
    [[ -f "$PRIORITY" ]] || return 0

    local spawned=0
    local repair_spawned_this_pass=0
    local ranks_gamma0_spawned_this_pass=0
    local cbmf_spawned_this_pass=0
    local ranks_gamma0_active
    local cbmf_active
    ranks_gamma0_active="$(awk -F'|' '$3=="ranks-gamma0"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    cbmf_active="$(awk -F'|' '$3=="cbmf-gamma0" || $3=="cbmf-sub"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    local step order item do_over route pp_a pp_b line
    local tmpfile
    tmpfile="$(mktemp "${PRIORITY}.draining.XXXXXX" 2>/dev/null)" || {
        # If tempfile creation fails, fall back to no-op to avoid data loss.
        echo "0"
        return 0
    }

    # #he-5v8b (2026-06-30): pop-on-spawn semantics. Each line in priority.conf
    # is classified during a single pass:
    #
    #   KEEP (write to tmpfile → survives to next cycle):
    #     - comments and blank lines
    #     - lines past the slot cap this cycle (not attempted yet)
    #     - items currently in-flight (dedup guard, retry next cycle)
    #     - spawn attempts that returned non-Zero (rare; retry)
    #
    #   DROP (do NOT write to tmpfile → removed from queue):
    #     - malformed lines (missing step/order/item)
    #     - excluded orders per DISPATCH_EXCLUDE_ORDERS (permanent)
    #     - items already done and do_over=false
    #     - ranks-gamma0 with sl2 missing (worker would die anyway; user must
    #       re-inject after sl2 lands)
    #     - successful spawns (worker now owns the item)
    #
    # At end of pass the tmpfile atomically replaces priority.conf.
    #
    # Before this change, priority.conf entries with do_over=true were never
    # removed after [DONE], producing an infinite re-spawn loop (observed
    # 2026-06-30 on Phase-1 ranks-gamma0 injection of 82 items — every worker
    # cycle re-ran the same items).
    #
    # The `{ … } >/dev/null` brace stays for the stdout-leak reason documented
    # below.
    #
    # The loop body calls spawn_worker, which calls log_start → log() →
    # `printf … | tee -a "$HISTORY"`. The tee writes to history.log AND
    # stdout; the caller does pq_spawned="$(drain_priority_queue …)" and
    # captures stdout, so every leaked [START] line ends up in pq_spawned.
    # Once enough items spawn in one drain pass, `free=$(( free - pq_spawned ))`
    # fails with "arithmetic syntax error" on the multi-line value. Confine
    # the leak by discarding inner stdout for the loop; the final count is
    # echoed after the brace group so the caller still sees it. (Brace
    # groups, unlike subshells, preserve variable assignments — `spawned`
    # increments persist.)
    {
        while IFS= read -r line; do
            # KEEP: comments and blank lines
            if [[ "$line" =~ ^[[:space:]]*# ]] || [[ -z "${line// }" ]]; then
                printf '%s\n' "$line" >> "$tmpfile"
                continue
            fi

            # KEEP: past slot cap this cycle (never attempted)
            if [[ $spawned -ge $slots_remaining ]]; then
                printf '%s\n' "$line" >> "$tmpfile"
                continue
            fi

            step="$(echo "$line" | grep -o 'step=[^ ]*' | cut -d= -f2)"
            order="$(echo "$line" | grep -o 'order=[^ ]*' | cut -d= -f2)"
            # item may itself contain '=' (e.g. "index=12" for subs) — preserve
            # fields 2+ joined with '='. Pre-#314 the truncating `cut -d= -f2`
            # silently dropped the value half, but dispatch-add.sh emits subs
            # items as `item=index=N` so the truncation was a latent bug.
            item="$(echo "$line" | grep -o 'item=[^ ]*' | cut -d= -f2-)"
            do_over="$(echo "$line" | grep -o 'do_over=[^ ]*' | cut -d= -f2)"
            do_over="${do_over:-false}"
            route="$(echo "$line" | grep -o 'route=[^ ]*' | cut -d= -f2)"
            pp_a="$(echo "$line" | grep -o 'pp_a=[^ ]*' | cut -d= -f2)"
            pp_b="$(echo "$line" | grep -o 'pp_b=[^ ]*' | cut -d= -f2)"

            # DROP: malformed
            [[ -z "$step" || -z "$order" || -z "$item" ]] && continue

            # DROP: excluded orders per DISPATCH_EXCLUDE_ORDERS (permanent).
            # (#321 extension) When order="*" (legacy dispatch-add format),
            # match against the item label; otherwise match order directly.
            # Strip optional "label=" prefix that dispatch-add.sh emits for
            # ranks items.
            local _check_label _excl _excluded=0
            if [[ "$order" == "*" ]]; then
                _check_label="${item#label=}"
            else
                _check_label="$order"
            fi
            for _excl in ${DISPATCH_EXCLUDE_ORDERS:-}; do
                if [[ "$_check_label" == "$_excl" || "$_check_label" == "$_excl".* ]]; then
                    _excluded=1
                    break
                fi
            done
            # #335: repair step must reach all orders regardless of DISPATCH_EXCLUDE_ORDERS
            [[ $_excluded -eq 1 && "$step" != "repair" ]] && continue

            # KEEP: currently in-flight (dedup guard; retry next cycle)
            if item_inflight "$step" "$order" "$item"; then
                printf '%s\n' "$line" >> "$tmpfile"
                continue
            fi

            # DROP: already done and do_over=false (#314 done-predicate)
            if [[ "$do_over" != "true" ]]; then
                local _done=0
                case "$step" in
                    subs)
                        local idx="${item#index=}"
                        subs_index_done "$order" "$idx" && _done=1
                        ;;
                    sl2)
                        # sl2 done = $DATA_DIR/sl2/<order_label> exists
                        [[ -f "$DATA_DIR/sl2/$order" ]] && _done=1
                        ;;
                    orders)
                        # orders done = any DATA/orders/<alg_lbl>.* exists
                        is_pending_orders_algebra "$order" || _done=1
                        ;;
                    ranks|ranks-gamma0)
                        # ranks (legacy generic) and ranks-gamma0 share the same
                        # done-check. For legacy order=*, gamma0_has_ranks handles
                        # the miss gracefully (returns false) so _done stays 0.
                        local _lbl="${item#label=}"
                        gamma0_has_ranks "$order" "$_lbl" && _done=1
                        ;;
                    ranks-subs)
                        sub_has_ranks "$order" "$item" && _done=1
                        ;;
                    cbmf-gamma0)
                        cbmf_gamma0_done "$order" "$item" && _done=1
                        ;;
                    cbmf-sub)
                        cbmf_sub_done "$order" "$item" && _done=1
                        ;;
                    hecke-gamma0-ab)
                        hecke_gamma0_ab_done "$order" "$item" && _done=1
                        ;;
                    gamma0-pp|gamma0-comp)
                        # FAIL OPEN — tracked as #315: implement SMC + label
                        # derivation, or have dispatch-add.sh precompute the
                        # expected_label. Until then the worker handles
                        # SKIP=exists at its own cost.
                        :
                        ;;
                    repair)
                        # No cheap on-disk done proxy — certification needs Magma. FAIL OPEN;
                        # dispatch-repair-gamma0.mag is idempotent and emits DISPATCH: SKIP
                        # reason=already_clean when re-run on a clean record.
                        :
                        ;;
                esac
                if [[ $_done -eq 1 ]]; then
                    # DROP: already done, no reason to keep
                    continue
                fi
            fi

            # Remap generic step=ranks (from dispatch-add) to ranks-gamma0;
            # strip label= prefix from item.
            if [[ "$step" == "ranks" ]]; then
                item="${item#label=}"
                step="ranks-gamma0"
            fi

            # DROP: ranks-gamma0 with sl2 missing (#330 pre-check). Worker
            # would die with no DISPATCH line; retry-guard would shitlist
            # after MAX_ITEM_ERRORS. Cleaner to log SKIP up-front and drop.
            # If sl2 arrives later, the user must re-inject.
            #
            # 2026-06-30 fix: sl2 files are keyed by the ALGEBRA prefix
            # (e.g., `sl2/3.1_2`), NOT the full order label
            # (e.g., `sl2/3.1_2.m64.32.16.1.4.2.1.1`). Extract algebra prefix
            # from _check_label by stripping the ".m…" suffix. Without this,
            # every priority-injected ranks-gamma0 item with a real full order
            # label got false-negative SKIP-dropped — 160 SKIPs in one hour
            # observed on 2026-06-30 during Phase-1 injection.
            if [[ "$step" == "ranks-gamma0" ]]; then
                local _sl2_alg="${_check_label%%.m*}"
                if [[ ! -f "$DATA_DIR/sl2/$_sl2_alg" ]]; then
                    log_skip "step=ranks-gamma0 order=$_check_label item=$item reason=sl2-missing path=$DATA_DIR/sl2/$_sl2_alg"
                    continue
                fi
            fi

            # DROP: cbmf-gamma0 without ranks (#319 / he-pcz7.1 loop guard).
            # The tier-9 enumerator (enum_pending_cbmf_gamma0) already gates on
            # gamma0_has_ranks; apply the same predicate here so priority-injected
            # items cannot bypass it.  Without this check a do_over=true item loops
            # indefinitely: DISPATCH:WAIT each cycle → error-count → shitlist after
            # MAX_ITEM_ERRORS.  This converts that loop into a clean DROP; re-inject
            # once ranks land.  The gate is convergent: ranks transition from '\N' to
            # a value exactly once and never regress.
            if [[ "$step" == "cbmf-gamma0" ]]; then
                if ! gamma0_has_ranks "$order" "$item"; then
                    log_skip "step=cbmf-gamma0 order=$order item=$item reason=ranks-not-evaluated"
                    continue
                fi
            fi

            if [[ "$step" == "hecke-gamma0-ab" ]]; then
                if ! gamma0_has_ranks "$order" "$item"; then
                    log_skip "step=hecke-gamma0-ab order=$order item=$item reason=ranks-not-evaluated"
                    continue
                fi
            fi

            # DROP: cbmf-sub without ranks (#319 / he-pcz7.1 gating predicate).
            # Symmetric to cbmf-gamma0 above.  sub_has_ranks requires both
            # homological_rank (col 6) and manin_rank (col 14); the tier-9 enumerator
            # (enum_pending_cbmf_sub) enforces the same predicate.  This closes the
            # gap in the priority-queue path.  Termination guarantee: once
            # sub_has_ranks passes for an item it stays true, so re-injection after
            # ranks land dispatches exactly once.
            if [[ "$step" == "cbmf-sub" ]]; then
                if ! sub_has_ranks "$order" "$item"; then
                    log_skip "step=cbmf-sub order=$order item=$item reason=ranks-not-evaluated"
                    continue
                fi
            fi

            # KEEP: priority-injected composite Gamma0 with missing prime-power
            # prerequisites. Normal tier-6 enumeration pre-filters these rows
            # from dispatch-enum.mag's pp_a/pp_b columns; priority lines need
            # the same convergence rule so they do not pop, spawn, emit
            # WAIT prime_power_not_found, and disappear from the queue.
            if [[ "$step" == "gamma0-comp" ]]; then
                if [[ -n "$pp_a" ]] && ! gamma0_pp_done "$order" "$pp_a"; then
                    printf '%s\n' "$line" >> "$tmpfile"
                    continue
                fi
                if [[ -n "$pp_b" ]] && ! gamma0_pp_done "$order" "$pp_b"; then
                    printf '%s\n' "$line" >> "$tmpfile"
                    continue
                fi
            fi

            # Priority entries run as tier 0, but heavy work still obeys the
            # same concurrency caps as the normal tier enumerators.
            if [[ "$step" == "ranks-gamma0" ]]; then
                local _ranks_max="${TIER_RANKS_GAMMA0_MAX:-0}"
                if (( _ranks_max > 0 &&
                      ranks_gamma0_active + ranks_gamma0_spawned_this_pass >= _ranks_max )); then
                    printf '%s\n' "$line" >> "$tmpfile"
                    continue
                fi
            fi

            if [[ "$step" == "cbmf-gamma0" || "$step" == "cbmf-sub" ]]; then
                local _cbmf_max="${TIER_CBMF_MAX:-0}"
                if (( _cbmf_max > 0 &&
                      cbmf_active + cbmf_spawned_this_pass >= _cbmf_max )); then
                    printf '%s\n' "$line" >> "$tmpfile"
                    continue
                fi
            fi

            # REPAIR_MAX: cap concurrent repair workers (RECOMPUTE_IQ is heavy).
            if [[ "$step" == "repair" ]]; then
                local _inflight_repair
                _inflight_repair="$(awk -F'|' '$3 == "repair"' "$INFLIGHT" 2>/dev/null | wc -l)"
                if (( _inflight_repair + repair_spawned_this_pass >= REPAIR_MAX )); then
                    printf '%s\n' "$line" >> "$tmpfile"
                    continue
                fi
            fi

            # Attempt spawn. On success → DROP (worker owns it). On failure
            # (rare) → KEEP for retry next cycle.
            if spawn_worker 0 "$step" "$order" "$item" "$do_over" "$route"; then
                (( spawned++ ))
                [[ "$step" == "repair" ]] && (( repair_spawned_this_pass++ ))
                [[ "$step" == "ranks-gamma0" ]] && (( ranks_gamma0_spawned_this_pass++ ))
                [[ "$step" == "cbmf-gamma0" || "$step" == "cbmf-sub" ]] && (( cbmf_spawned_this_pass++ ))
            else
                printf '%s\n' "$line" >> "$tmpfile"
            fi
        done < "$PRIORITY"
    } >/dev/null

    # Atomic swap. If tmpfile got wiped somehow, do NOT clobber priority.conf.
    if [[ -f "$tmpfile" ]]; then
        mv "$tmpfile" "$PRIORITY"
    fi

    echo "$spawned"
}

# ─────────────────────────────────────────────────────────────────────────────
# Main fill loop: fill free slots from tiers top-down
# ─────────────────────────────────────────────────────────────────────────────
fill_slots() {
    local current
    current="$(inflight_count)"
    local free=$(( TARGET - current ))
    [[ $free -le 0 ]] && return

    # Memory spawn gate (he-6g3f Component 2): skip ALL spawning below floor.
    # One log line per skipped cycle; TARGET remains the CPU-count cap (this is
    # a second, memory-side condition evaluated before any spawn path).
    local _fs_avail_kib
    _fs_avail_kib="$(read_mem_avail_kib)"
    local _spawn_floor_kib=$(( ${MEM_SPAWN_FLOOR_GIB:-100} * 1048576 ))
    if (( _fs_avail_kib < _spawn_floor_kib )); then
        local _fs_avail_gib=$(( _fs_avail_kib / 1048576 ))
        log_skip "reason=mem-gate avail=${_fs_avail_gib}GiB floor=${MEM_SPAWN_FLOOR_GIB:-100}GiB"
        return
    fi

    # Priority queue first (Tier 0)
    local pq_spawned=0
    pq_spawned="$(drain_priority_queue "$free")"
    # Defense-in-depth: drain_priority_queue's `{ … } >/dev/null` brace
    # already confines log() stdout leaks (7622d0f), but `set -uo pipefail`
    # makes a non-numeric value fatal in the next arithmetic. Coerce
    # anything other than a non-empty digit string to 0 before the math.
    case "$pq_spawned" in
        ''|*[!0-9]*) pq_spawned=0 ;;
    esac
    free=$(( free - pq_spawned ))
    [[ $free -le 0 ]] && return

    # Tier 4 (gamma0-prime-power) — declarations are hoisted so the FLOOR
    # block below (pre-tier-9) and the MAIN block (between tier-5 and tier-3)
    # share tier4_count. (#256 lock #4 schema; #256 round-1 4.3 floor.)
    local tier4_enabled="${TIER_GAMMA0_PP:-true}"
    local tier4_min="${TIER_GAMMA0_PP_MIN:-0}"
    local tier4_max="${TIER_GAMMA0_PP_MAX:-40}"
    local tier4_count
    tier4_count="$(awk -F'|' '$3=="gamma0-pp"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"

    # Tier 4 FLOOR reservation: spawn up to TIER_GAMMA0_PP_MIN tier-4 workers
    # BEFORE higher-priority tiers fill the pool. Without this, a long cbmf
    # surge can starve gamma0-prime-power for hours — the data-generation
    # pipeline stalls because cbmf eats every slot. (Trans round-1 4.3.)
    # The MAIN tier-4 block below (between tier-5 and tier-3) fills any
    # remaining capacity up to TIER_GAMMA0_PP_MAX, sharing tier4_count.
    # MIN=0 default → no floor enforcement (matches pre-#256 behavior).
    # NOTE: MIN is a spawn-time guarantee at each poll boundary, NOT a live
    # reservation. Once higher-tier workers are running, the floor cannot
    # claw back their slots; it only ensures up to MIN tier-4 workers START
    # per poll cycle before higher tiers grab the remaining capacity.
    if [[ "$tier4_enabled" == "true" && $tier4_min -gt 0 \
              && $tier4_count -lt $tier4_min \
              && $tier4_count -lt $tier4_max \
              && $free -gt 0 ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier4_count -ge $tier4_min ]] && break
            [[ $tier4_count -ge $tier4_max ]] && break
            while IFS=$'\t' read -r order item; do
                [[ $free -le 0 ]] && break
                [[ $tier4_count -ge $tier4_min ]] && break
                [[ $tier4_count -ge $tier4_max ]] && break
                spawn_worker 4 "gamma0-pp" "$order" "$item" \
                    && (( free-- )) && (( tier4_count++ )) || true
            done < <(enum_pending_gamma0_pp "$dim")
        done
    fi

    # ─────────────────────────────────────────────────────────────────────
    # #273 (Phase 2) — MIN-floor reservations for tiers 7, 3, 2
    # These run BEFORE tier-9 (cbmf) so the floors are honored even when
    # cbmf has a deep pending queue. Mirrors the tier-4 floor pattern above.
    # ─────────────────────────────────────────────────────────────────────

    # Tier 7 (ranks-subs) FLOOR
    local tier7_enabled="${TIER_RANKS_SUBS:-true}"
    local tier7_min="${TIER_RANKS_SUBS_MIN:-0}"
    local tier7_max="${TIER_RANKS_SUBS_MAX:-0}"
    local tier7_count
    tier7_count="$(awk -F'|' '$3=="ranks-subs"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$tier7_enabled" == "true" && $tier7_min -gt 0 \
              && $tier7_count -lt $tier7_min \
              && ( $tier7_max -eq 0 || $tier7_count -lt $tier7_max ) \
              && $free -gt 0 ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier7_count -ge $tier7_min ]] && break
            while IFS=$'\t' read -r order label; do
                [[ $free -le 0 ]] && break
                [[ $tier7_count -ge $tier7_min ]] && break
                spawn_worker 7 "ranks-subs" "$order" "$label" \
                    && (( free-- )) && (( tier7_count++ )) || true
            done < <(enum_pending_ranks_subs "$dim")
        done
    fi

    # Tier 3 (sl2) FLOOR
    local tier3_enabled="${TIER_SL2:-true}"
    local tier3_min="${TIER_SL2_MIN:-0}"
    local tier3_count
    tier3_count="$(awk -F'|' '$3=="sl2"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$tier3_enabled" == "true" && $tier3_min -gt 0 \
              && $tier3_count -lt $tier3_min && $free -gt 0 ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier3_count -ge $tier3_min ]] && break
            while IFS= read -r order_lbl; do
                [[ $free -le 0 ]] && break
                [[ $tier3_count -ge $tier3_min ]] && break
                item_inflight "sl2" "" "$order_lbl" && continue
                spawn_worker 3 "sl2" "" "$order_lbl" \
                    && (( free-- )) && (( tier3_count++ )) || true
            done < <(enum_pending_sl2 "$dim")
        done
    fi

    # Tier 2 (orders) FLOOR
    local tier2_enabled="${TIER_ORDERS:-false}"
    local tier2_min="${TIER_ORDERS_MIN:-0}"
    local tier2_count
    tier2_count="$(awk -F'|' '$3=="orders"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$tier2_enabled" == "true" && $tier2_min -gt 0 \
              && $tier2_count -lt $tier2_min && $free -gt 0 ]]; then
        while IFS= read -r alg_lbl; do
            [[ $free -le 0 ]] && break
            [[ $tier2_count -ge $tier2_min ]] && break
            spawn_worker 2 "orders" "" "$alg_lbl" \
                && (( free-- )) && (( tier2_count++ )) || true
        done < <(enum_pending_orders)
    fi

    # ─────────────────────────────────────────────────────────────────────
    # Tier 9: cbmf (gamma0 + sub) — combined cap via TIER_CBMF_MAX
    # ─────────────────────────────────────────────────────────────────────
    local tier9_enabled="${TIER_CBMF:-true}"
    local tier9_max="${TIER_CBMF_MAX:-0}"
    local tier9_count
    tier9_count="$(awk -F'|' '$3=="cbmf-gamma0" || $3=="cbmf-sub"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$tier9_enabled" == "true" && $free -gt 0 \
              && ( $tier9_max -eq 0 || $tier9_count -lt $tier9_max ) ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier9_max -gt 0 && $tier9_count -ge $tier9_max ]] && break
            while IFS=$'\t' read -r order label; do
                [[ $free -le 0 ]] && break
                [[ $tier9_max -gt 0 && $tier9_count -ge $tier9_max ]] && break
                spawn_worker 9 "cbmf-gamma0" "$order" "$label" \
                    && (( free-- )) && (( tier9_count++ )) || true
            done < <(enum_pending_cbmf_gamma0 "$dim")
            while IFS=$'\t' read -r order label; do
                [[ $free -le 0 ]] && break
                [[ $tier9_max -gt 0 && $tier9_count -ge $tier9_max ]] && break
                spawn_worker 9 "cbmf-sub" "$order" "$label" \
                    && (( free-- )) && (( tier9_count++ )) || true
            done < <(enum_pending_cbmf_sub "$dim")
        done
    fi

    # Tier 8: ranks-gamma0 — capped by TIER_RANKS_GAMMA0_MAX
    local tier8_enabled="${TIER_RANKS_GAMMA0:-true}"
    local tier8_max="${TIER_RANKS_GAMMA0_MAX:-0}"
    local tier8_count
    tier8_count="$(awk -F'|' '$3=="ranks-gamma0"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$tier8_enabled" == "true" && $free -gt 0 \
              && ( $tier8_max -eq 0 || $tier8_count -lt $tier8_max ) ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier8_max -gt 0 && $tier8_count -ge $tier8_max ]] && break
            while IFS=$'\t' read -r order label; do
                [[ $free -le 0 ]] && break
                [[ $tier8_max -gt 0 && $tier8_count -ge $tier8_max ]] && break
                spawn_worker 8 "ranks-gamma0" "$order" "$label" \
                    && (( free-- )) && (( tier8_count++ )) || true
            done < <(enum_pending_ranks_gamma0 "$dim")
        done
    fi

    # Tier 7: ranks-subs MAIN — uses any capacity not consumed by floor + caps.
    # tier7_enabled/min/max/count declared in the floor block above.
    if [[ "$tier7_enabled" == "true" && $free -gt 0 \
              && ( $tier7_max -eq 0 || $tier7_count -lt $tier7_max ) ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier7_max -gt 0 && $tier7_count -ge $tier7_max ]] && break
            while IFS=$'\t' read -r order label; do
                [[ $free -le 0 ]] && break
                [[ $tier7_max -gt 0 && $tier7_count -ge $tier7_max ]] && break
                spawn_worker 7 "ranks-subs" "$order" "$label" \
                    && (( free-- )) && (( tier7_count++ )) || true
            done < <(enum_pending_ranks_subs "$dim")
        done
    fi

    # Tier 6: gamma0-composite — composite Γ₀(α) at pdet = p·q·... via BFS
    # intersection of prime-power Γ₀ subgroups.
    # Priority: tier 7 (ranks-subs) > tier 6 > tier 5 (subs), matching the
    # header docstring ordering.
    # TIER_GAMMA0_COMPOSITE_MAX caps TOTAL inflight tier-6 workers — composite
    # items can run for days, so a TARGET-wide cap (default) is permissive
    # enough but tunable. TIER_GAMMA0_COMPOSITE_MIN=0 by default (no floor).
    # Prereq semantics (#256 lock #12): composite worker emits
    # `DISPATCH: WAIT reason=prime_power_not_found` if prime-power Γ₀ at the
    # required pdets isn't on disk yet. Enumerator does NOT pre-filter on
    # prereqs; the WAIT is re-tried automatically on next poll.
    # Atomic flip: this block ships together with make-gamma0-composite-{2,3,4,5}
    # removal from mini-crunch.sh KNOWN_NAMES so crunch and dispatch never race.
    local tier6_enabled="${TIER_GAMMA0_COMPOSITE:-false}"
    local tier6_max="${TIER_GAMMA0_COMPOSITE_MAX:-$TARGET}"
    local tier6_count
    tier6_count="$(awk -F'|' '$3=="gamma0-comp"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$tier6_enabled" == "true" && $free -gt 0 && $tier6_count -lt $tier6_max ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier6_count -ge $tier6_max ]] && break
            while IFS=$'\t' read -r order item; do
                [[ $free -le 0 ]] && break
                [[ $tier6_count -ge $tier6_max ]] && break
                spawn_worker 6 "gamma0-comp" "$order" "$item" \
                    && (( free-- )) && (( tier6_count++ )) || true
            done < <(enum_pending_gamma0_comp "$dim")
        done
    fi

    # Tier 5: subs — low-index subgroup enumeration, per (order, index) pair.
    # Priority: tier 5 > tier 3 (sl2), matching the header docstring ordering.
    # TIER_SUBS_MAX caps TOTAL inflight tier-5 workers (read from $INFLIGHT, not
    # reset per poll cycle) to bound RAM — LowIndexSubgroups at high index can
    # be multi-GB per process. Default 20 is conservative.
    # SUBS_MAX_INDEX matches make-config.conf MAX_INDEX (default 50).
    # Atomic flip: this block ships together with make-subs-{2,3,4,5} removal
    # from mini-crunch.sh KNOWN_NAMES so crunch and dispatch never race.
    local tier5_enabled="${TIER_SUBS:-false}"
    local tier5_max="${TIER_SUBS_MAX:-20}"
    local tier5_count
    tier5_count="$(awk -F'|' '$3=="subs"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$tier5_enabled" == "true" && $free -gt 0 && $tier5_count -lt $tier5_max ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier5_count -ge $tier5_max ]] && break
            while IFS=$'\t' read -r order item; do
                [[ $free -le 0 ]] && break
                [[ $tier5_count -ge $tier5_max ]] && break
                spawn_worker 5 "subs" "$order" "$item" \
                    && (( free-- )) && (( tier5_count++ )) || true
            done < <(enum_pending_subs "$dim")
        done
    fi

    # Tier 4: gamma0-prime-power — MAIN priority block.
    # Priority: tier 5 (subs) > tier 4 (gamma0-pp) > tier 3 (sl2),
    # matching the docstring's descending-tier convention.
    # tier4_enabled/min/max/count were declared up-front by the FLOOR
    # reservation block. The floor already spawned up to TIER_GAMMA0_PP_MIN;
    # this block fills the remaining capacity up to TIER_GAMMA0_PP_MAX.
    # SNF enumeration is delegated to dispatch-enum.mag via the candidate
    # cache (refresh_gamma0_pp_candidates; TTL = POLL_INTERVAL, lock #11).
    # Item format "matrix=[[...]]" matches DISPATCH_ITEM expected by
    # dispatch-gamma0.mag (DISPATCH_STEP=gamma0-pp).
    # Atomic flip: this commit also removes make-gamma0-prime-power-{2,3,4,5}
    # from mini-crunch.sh KNOWN_NAMES so crunch and dispatch never race.
    if [[ "$tier4_enabled" == "true" && $free -gt 0 && $tier4_count -lt $tier4_max ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            [[ $tier4_count -ge $tier4_max ]] && break
            while IFS=$'\t' read -r order item; do
                [[ $free -le 0 ]] && break
                [[ $tier4_count -ge $tier4_max ]] && break
                spawn_worker 4 "gamma0-pp" "$order" "$item" \
                    && (( free-- )) && (( tier4_count++ )) || true
            done < <(enum_pending_gamma0_pp "$dim")
        done
    fi

    # Tier 3: sl2 — compute SL2(O) for all orders not yet done
    local tier3_enabled="${TIER_SL2:-true}"
    if [[ "$tier3_enabled" == "true" && $free -gt 0 ]]; then
        for dim in $(echo "$DIMS" | tr ',' ' '); do
            [[ $free -le 0 ]] && break
            while IFS= read -r order_lbl; do
                [[ $free -le 0 ]] && break
                # DISPATCH_ITEM = order label; DISPATCH_ORDER left empty
                # (dispatch-sl2.mag reads DISPATCH_ITEM first, falls back to DISPATCH_ORDER)
                item_inflight "sl2" "" "$order_lbl" && continue
                spawn_worker 3 "sl2" "" "$order_lbl" && (( free-- )) || true
            done < <(enum_pending_sl2 "$dim")
        done
    fi

    # Tier 2: orders — compute all maximal orders for one algebra per worker.
    # Master list of algebras: magma/scripts/known-algebras.txt
    # (committed; regenerated from SQUARES_DIM* via print_known_algebras
    # intrinsic in package-make.mag).
    local tier2_enabled="${TIER_ORDERS:-false}"
    local tier2_max="${TIER_ORDERS_MAX:-$TARGET}"
    if [[ "$tier2_enabled" == "true" && $free -gt 0 ]]; then
        local tier2_active
        tier2_active="$(awk -F'|' '$3=="orders"' "$INFLIGHT" 2>/dev/null | wc -l | tr -d ' ')"
        while IFS= read -r alg_lbl; do
            [[ $free -le 0 ]] && break
            [[ $tier2_active -ge $tier2_max ]] && break
            # DISPATCH_ITEM = algebra label; DISPATCH_ORDER left empty
            # (dispatch-orders.mag reads DISPATCH_ITEM first, falls back to DISPATCH_ORDER)
            spawn_worker 2 "orders" "" "$alg_lbl" && (( free-- )) && (( tier2_active++ )) || true
        done < <(enum_pending_orders)
    fi

    # All eight tiers (0,2,3,4,5,6,7,8,9) now dispatched per-item by this
    # function. The atomic-flip migration of tiers 2/4/5/6 from crunch.sh
    # is complete (#256). crunch.sh / mini-crunch.sh / bomb.sh retain only
    # the orders-search-dim{2,3} jobs and the RANKS / SUBS_RANKS / CBMF_*
    # families that were never moved.
}

# ─────────────────────────────────────────────────────────────────────────────
# Status display (printed each poll cycle)
# ─────────────────────────────────────────────────────────────────────────────
print_status() {
    local current
    current="$(inflight_count)"
    local ef_count
    ef_count="$(wc -l < "$SESSION_EF" 2>/dev/null || echo 0)"
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    echo ""
    echo "─── $ts ───────────────────────────────────────────"
    echo "  workers: $current / $TARGET   eigenforms this session: $ef_count"
    if [[ "${PAUSED:-false}" == "true" ]] || [[ -f "$DISPATCH_DIR/PAUSE" ]]; then
        echo "  *** PAUSED ***"
    fi
    echo "─────────────────────────────────────────────────────────────────"
}

# ─────────────────────────────────────────────────────────────────────────────
# One poll cycle
# ─────────────────────────────────────────────────────────────────────────────
poll() {
    # 1. Reload config
    reload_conf

    # 1b. Memory reaper (he-6g3f Component 2): kill newest worker when RAM is
    # critically low. One kill per poll cycle; checked before dead-PID sweep so
    # inflight_remove and lock_release run in the same cycle as the kill.
    local _poll_avail_kib
    _poll_avail_kib="$(read_mem_avail_kib)"
    local _reap_floor_kib=$(( ${MEM_REAP_FLOOR_GIB:-25} * 1048576 ))
    if (( _poll_avail_kib < _reap_floor_kib )); then
        local _poll_avail_gib=$(( _poll_avail_kib / 1048576 ))
        log_warn "mem-reap trigger avail=${_poll_avail_gib}GiB floor=${MEM_REAP_FLOOR_GIB:-25}GiB"
        mem_reap_newest
    fi

    # 2. Clean stale locks
    cleanup_stale_locks

    # 3. Reap finished workers
    reap_workers

    # 3b. Detect orphan + stuck workers (#278; log-only, no auto-kill)
    detect_orphans_and_stuck

    # 4. Check for new eigenforms → discovery email
    check_discovery

    # 5. Crash alert: all workers dead
    local current
    current="$(inflight_count)"
    if [[ "$current" -eq 0 ]]; then
        log_warn "all workers dead"
        send_crash_alert
    fi

    # 6. Check pause
    if [[ "${PAUSED:-false}" == "true" ]] || [[ -f "$DISPATCH_DIR/PAUSE" ]]; then
        log_info "paused — not spawning"
        print_status
        return
    fi

    # 7. Fill slots
    fill_slots

    # 8. 6-hour digest
    local now
    now="$(date +%s)"
    if (( now - LAST_DIGEST >= DIGEST_INTERVAL )); then
        send_digest
    fi

    print_status
}

# ─────────────────────────────────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────────────────────────────────
main() {
    mkdir -p "$DISPATCH_DIR" "$LOCKS_DIR" "$DISPATCH_DIR/logs"

    # Rotate history.log on each fresh daemon launch so per-run forensics
    # don't have to grep through prior sessions. Empty files skipped.
    if [[ -s "$HISTORY" ]]; then
        local rot_ts
        rot_ts="$(date '+%Y%m%d-%H%M%S')"
        mv "$HISTORY" "${HISTORY}.${rot_ts}"
    fi

    # Rotate memory.log on launch (he-6g3f Component 2).
    if [[ -s "$MEMORY_LOG" ]]; then
        local mem_rot_ts
        mem_rot_ts="$(date '+%Y%m%d-%H%M%S')"
        mv "$MEMORY_LOG" "${MEMORY_LOG}.${mem_rot_ts}"
    fi

    touch "$INFLIGHT" "$SESSION_EF"
    echo $$ > "$PID_FILE"

    startup_wizard

    [[ -f "$CONF" ]] || write_default_conf
    reload_conf

    test_email_transport

    log_info "dispatch.sh started — target=$TARGET reserve=$RESERVE dims=$DIMS"

    local next_poll=0
    local _mem_log_ctr=0
    while true; do
        local now
        now="$(date +%s)"
        echo "$now" > "$DISPATCH_DIR/heartbeat"
        # Memory RSS instrumentation: log every ~12th 5-s tick (≈1/min).
        _mem_log_ctr=$(( _mem_log_ctr + 1 ))
        if (( _mem_log_ctr >= 12 )); then
            _mem_log_ctr=0
            log_memory_rss
        fi
        if (( now >= next_poll )); then
            poll
            next_poll=$(( now + POLL_INTERVAL ))
        fi
        sleep 5
    done
}

# Run main only when executed directly (not sourced), so test harnesses can
# `source dispatch.sh` to load function definitions without starting the loop.
[[ "${BASH_SOURCE[0]}" != "$0" ]] || main "$@"
