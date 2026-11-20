#!/bin/bash
# crunch.sh — autonomous Magma job monitor for aia-s27.
#
# Usage:
#   ./crunch.sh                   # full cycle: status + restart crashed/dead jobs
#   ./crunch.sh --status-only     # report only, no restarts
#   ./crunch.sh --dry-run         # show what would be done, take no action
#   ./crunch.sh --procs 60        # worker pool: 60 Magma processes distributed
#                                 # across active dim-aware scripts on restart
#   ./crunch.sh --disable-step NAME  # do not (re)launch the named KNOWN_NAMES
#                                 # entry; any in-flight bomb.sh tree drains
#                                 # naturally. Repeatable. Used by the #256
#                                 # tier-flip deploy ceremony (Trans, round 2).
#
# Requires data-generation.conf in the same directory as this script.
# Copy data-generation.conf.example to data-generation.conf and fill in your values.
#
# Compatible with bash 3.2+ (macOS system bash).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/data-generation.conf"

if [[ ! -f "$CONFIG" ]]; then
    echo "ERROR: $CONFIG not found."
    echo "Copy $SCRIPT_DIR/data-generation.conf.example to $CONFIG and fill in your values."
    exit 1
fi
# shellcheck source=/dev/null
source "$CONFIG"

DRY_RUN=0
STATUS_ONLY=0
PROCS=0
# Repeatable: collected and passed through to mini-crunch.sh as
# --disable-step <name> per entry. See header for usage.
DISABLED_STEPS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)      DRY_RUN=1;       shift ;;
        --status-only)  STATUS_ONLY=1;   shift ;;
        --procs)        PROCS="$2";      shift 2 ;;
        --disable-step) DISABLED_STEPS+=("$2"); shift 2 ;;
        *) echo "Unknown flag: $1"; exit 1 ;;
    esac
done

# Build the --disable-step pass-through string for mini-crunch.sh.
DISABLE_ARGS=""
for ds in "${DISABLED_STEPS[@]:-}"; do
    [[ -n "$ds" ]] && DISABLE_ARGS="$DISABLE_ARGS --disable-step $ds"
done

# Build SSH command.
SSH_OPTS="-o StrictHostKeyChecking=no -o ConnectTimeout=15"
[[ -n "${SSH_JUMP:-}" ]] && SSH_OPTS="$SSH_OPTS -o ProxyJump=$SSH_JUMP"
[[ -n "${SSH_KEY:-}"  ]] && SSH_OPTS="$SSH_OPTS -i $SSH_KEY"
SSH="ssh $SSH_OPTS $REMOTE_USER@$REMOTE_HOST"

echo "=== crunch.sh — $(date '+%Y-%m-%d %H:%M:%S') ==="
echo "    server: $REMOTE_USER@$REMOTE_HOST"
[[ $DRY_RUN    -eq 1 ]] && echo "    mode: DRY RUN"
[[ $STATUS_ONLY -eq 1 ]] && echo "    mode: STATUS ONLY"
[[ $PROCS -gt 0 ]] && echo "    procs: $PROCS"
echo ""

# ---------------------------------------------------------------------------
# Step 1: Status check
# ---------------------------------------------------------------------------
echo "--- Step 1: status check ---"

RAW_STATUS=$($SSH bash <<'ENDSSH'
echo "=LOGS="
for f in ~/hecke/logs/make-*.log; do
    [ -f "$f" ] || continue
    name=$(basename "$f" .log)
    last3=$(tail -3 "$f" 2>/dev/null)
    last1=$(tail -1 "$f" 2>/dev/null)
    status="RUNNING"
    echo "$last3" | grep -qE "^Done\.|^All done\."                         && status="DONE"
    echo "$last3" | grep -qE "Segmentation fault|Runtime error|Fatal Error" && status="ERROR"
    # Liveness check runs server-side so PIDs and the process table are valid.
    # Dim-aware jobs (prime-power-N, composite-N, subs-N) record their PID in a .pid file.
    # Fixed jobs (orders, sl2, ranks) have no .pid file — check via pgrep on script name.
    if [ "$status" = "RUNNING" ]; then
        pid_file="${f%.log}.pid"
        if [ -f "$pid_file" ]; then
            pid=$(cat "$pid_file")
            kill -0 "$pid" 2>/dev/null || status="DEAD"
        else
            pgrep -u "$USER" -f "${name}.mag" >/dev/null 2>&1 || status="DEAD"
        fi
    fi
    echo "LOG:$name:$status:$last1"
done
ENDSSH
)

# Use a temp file as key-value store: each line is "name:status:last"
JOB_FILE=$(mktemp)
trap 'rm -f "$JOB_FILE"' EXIT

while IFS=: read -r tag name status last; do
    [[ "$tag" == "LOG" ]] || continue
    echo "$name:$status:$last" >> "$JOB_FILE"
done < <(echo "$RAW_STATUS" | grep "^LOG:")

# Helper: look up status for a job name.
get_status() { grep -m1 "^${1}:" "$JOB_FILE" 2>/dev/null | cut -d: -f2 || echo "MISSING"; }

# Print status table.
printf "%-50s %s\n" "SCRIPT" "STATUS"
printf "%-50s %s\n" "------" "------"
ALL_DONE=1
while IFS=: read -r name status last; do
    [[ "$status" != "DONE" ]] && ALL_DONE=0
    printf "%-50s %s\n" "$name" "$status"
done < "$JOB_FILE" | sort
echo ""

# ---------------------------------------------------------------------------
# Step 2: Timing extrapolation (inline Python)
# ---------------------------------------------------------------------------
echo "--- Step 2: timing extrapolation ---"

# Fetch timing field (field 14, 0-indexed 13) from gamma0 DATA files.
TIMING_DATA=$($SSH bash <<'ENDSSH'
find ~/hecke/magma/DATA/gamma0 -type f 2>/dev/null \
  | xargs grep -h "" 2>/dev/null \
  | awk -F'|' '{if ($14 != "" && $14 != "\\N") print $6, $14}' \
  | head -200
ENDSSH
) || TIMING_DATA=""

ESTIMATE=$(python3 - "$TIMING_DATA" <<'ENDPY'
import sys, math

raw = sys.argv[1] if len(sys.argv) > 1 else ""
points = []
for line in raw.strip().splitlines():
    parts = line.split()
    if len(parts) == 2:
        try:
            n = float(parts[0])   # index (level_norm)
            t = float(parts[1])   # timing in seconds
            if n > 0 and t > 0:
                points.append((n, t))
        except ValueError:
            pass

if len(points) < 5:
    print(f"SAMPLES={len(points)} (< 5): using conservative estimate — assume each level ~3600s")
    print("FILL_24H=6")
else:
    xs = [math.log(p[0]) for p in points]
    ys = [math.log(p[1]) for p in points]
    n  = len(xs)
    mx = sum(xs)/n; my = sum(ys)/n
    b  = sum((x-mx)*(y-my) for x,y in zip(xs,ys)) / sum((x-mx)**2 for x in xs)
    a  = my - b*mx
    # Estimate time for the next 10 levels beyond max observed.
    max_n = max(p[0] for p in points)
    total = 0
    fill  = 0
    TARGET = 86400  # 24h in seconds
    for step in range(1, 50):
        est = math.exp(a + b*math.log(max_n + step))
        total += est
        fill += 1
        if total >= TARGET:
            break
    print(f"SAMPLES={len(points)} fit: log(t) = {a:.2f} + {b:.2f}*log(n)")
    print(f"FILL_24H={fill}  (estimated levels to fill ~24h)")
ENDPY
)

echo "$ESTIMATE"
FILL_24H=$(echo "$ESTIMATE" | grep "^FILL_24H=" | cut -d= -f2 | tr -d ' ')
FILL_24H="${FILL_24H:-6}"
echo ""

# ---------------------------------------------------------------------------
# Step 3: Parallelism cap
# ---------------------------------------------------------------------------
echo "--- Step 3: parallelism ---"
NPROC=$($SSH 'nproc' 2>/dev/null || echo "8")
CAP=$(python3 -c "print(min(${MAX_PARALLEL}, int('$NPROC') // 2))" 2>/dev/null || echo "$MAX_PARALLEL")
echo "nproc=$NPROC  MAX_PARALLEL=$MAX_PARALLEL  effective cap=$CAP"
echo ""

# ---------------------------------------------------------------------------
# Step 4: Alert check
# ---------------------------------------------------------------------------
echo "--- Step 4: alert check ---"
ALERTS=$($SSH "cat ~/hecke/magma/ALERT.log 2>/dev/null" || true)
if [[ -n "$ALERTS" ]]; then
    echo "!!! ALERTS FOUND !!!"
    echo "$ALERTS"
    if [[ $DRY_RUN -eq 0 ]]; then
        echo "$ALERTS" | mail -s "[hecke] RANK-1 ALERT from crunch.sh" $ALERT_EMAILS 2>/dev/null || true
        echo "(alert email sent to $ALERT_EMAILS)"
    fi
else
    echo "No alerts."
fi
echo ""

# ---------------------------------------------------------------------------
# Step 5: No-restart rule
# ---------------------------------------------------------------------------
ALL_RUNNING=1
while IFS=: read -r name status last; do
    [[ "$status" == "RUNNING" ]] || { ALL_RUNNING=0; break; }
done < "$JOB_FILE"

if [[ $ALL_RUNNING -eq 1 && $ALL_DONE -eq 0 ]]; then
    echo "--- Step 5: no-restart rule triggered ---"
    echo "All jobs are RUNNING. Skipping restart step."
    echo ""
    STATUS_ONLY=1
fi

# ---------------------------------------------------------------------------
# Step 6: Restart crashed / dead jobs (delegates to mini-crunch.sh)
# ---------------------------------------------------------------------------
if [[ $STATUS_ONLY -eq 0 ]]; then
    echo "--- Step 6: restart crashed/dead jobs ---"
    MINI="$REMOTE_REPO/magma/scripts/mini-crunch.sh"
    if [[ $DRY_RUN -eq 1 ]]; then
        $SSH "bash $MINI --dry-run --procs $PROCS$DISABLE_ARGS" || true
    else
        $SSH "bash $MINI --procs $PROCS$DISABLE_ARGS" || true
    fi
    echo ""
fi

# ---------------------------------------------------------------------------
# Step 7: Summary
# ---------------------------------------------------------------------------
echo "--- Summary ---"
while IFS=: read -r name status last; do
    printf "  %-50s %s\n" "$name" "$status"
done < "$JOB_FILE" | sort

if [[ $STATUS_ONLY -eq 1 ]]; then
    echo "  (no restarts — status-only mode)"
elif [[ $DRY_RUN -eq 1 ]]; then
    echo "  (dry run — no changes made)"
fi
echo ""
echo "=== done ==="
