#!/usr/bin/env bash
# pull-from-server.sh — pull DATA from the remote server to local disk.
#
# Two steps:
#   1. rsync remote DATA/ → dated snapshot  magma/DATA/snapshots/data-server-MM-DD-YY-NN/
#   2. rsync most-recent snapshot → canonical dirs  magma/DATA/{gamma0,order_snfs,orders,sl2,...}
#
# No database pipeline — plain textfile copy.
# The canonical dirs are updated additively by default. Local-only files are
# preserved so locally computed packets, especially DATA/hecke_gamma0_abelianization/,
# are not clobbered by a table refresh. Pass --replace to opt into the old exact
# mirror behavior, which adds rsync --delete for canonical dirs.
#
# Requires data-generation.conf in the same directory.
# Copy data-generation.conf.example to data-generation.conf and fill in your values.
#
# Usage (from anywhere):
#   bash magma/scripts/pull-from-server.sh
#   bash magma/scripts/pull-from-server.sh --replace   # exact mirror; deletes local-only files

set -uo pipefail

REPLACE_CANONICAL=false

usage() {
    cat <<'EOF'
Usage: bash magma/scripts/pull-from-server.sh [--additive|--replace]

Options:
  --additive   Default. Pull UPF DATA into a snapshot, then merge snapshot files
               into canonical DATA without deleting local-only files.
  --replace    Exact mirror mode. Adds rsync --delete when syncing snapshot dirs
               into canonical DATA; this can remove local-only files.
  -h, --help   Show this help.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --additive)
            REPLACE_CANONICAL=false
            ;;
        --replace|--exact)
            REPLACE_CANONICAL=true
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: unknown option '$1'" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

# rsync exit codes 23 (partial transfer) and 24 (source files vanished) are
# non-fatal for a data-pull; treat them as warnings rather than hard errors.
rsync_safe() {
    local rc=0
    rsync "$@" || rc=$?
    if [[ $rc -ne 0 && $rc -ne 23 && $rc -ne 24 ]]; then
        echo "ERROR: rsync failed (exit $rc)"
        return $rc
    fi
    [[ $rc -ne 0 ]] && echo "  (rsync exit $rc — partial transfer or vanished files, continuing)"
    return 0
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/data-generation.conf"

if [[ ! -f "$CONFIG" ]]; then
    echo "ERROR: $CONFIG not found."
    echo "Copy $SCRIPT_DIR/data-generation.conf.example to $CONFIG and fill in your values."
    exit 1
fi
# shellcheck source=/dev/null
source "$CONFIG"

REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
DATA_DIR="$REPO_ROOT/magma/DATA"
SNAP_DIR="$DATA_DIR/snapshots"

# Build SSH/rsync options from config (same pattern as crunch.sh)
SSH_OPTS="-o StrictHostKeyChecking=no -o ConnectTimeout=15"
[[ -n "${SSH_JUMP:-}" ]] && SSH_OPTS="$SSH_OPTS -o ProxyJump=$SSH_JUMP"
[[ -n "${SSH_KEY:-}"  ]] && SSH_OPTS="$SSH_OPTS -i $SSH_KEY"

REMOTE_DATA="$REMOTE_USER@$REMOTE_HOST:$REMOTE_REPO/magma/DATA/"

# DATA/order_snfs is the authoritative SNF source; deprecated SNF snapshots are not pulled.
CANONICAL=(gamma0 order_snfs orders sl2 subgroups cbmf_gamma0_eigenforms cbmf_sub_eigenforms hecke_gamma0_abelianization)
LOOSE_FILES=(cremona-513-computed.txt)

# ── Step 1: determine snapshot name ─────────────────────────────────────────
mkdir -p "$SNAP_DIR"
DATE_STAMP="$(date +%m-%d-%y)"
N=1
while [[ -d "$SNAP_DIR/data-server-$DATE_STAMP-$(printf '%02d' $N)" ]]; do
    N=$((N + 1))
done
SNAPSHOT="$SNAP_DIR/data-server-$DATE_STAMP-$(printf '%02d' $N)"

echo "=== pull-from-server: $REMOTE_USER@$REMOTE_HOST → $SNAPSHOT ==="
mkdir -p "$SNAPSHOT"

# ── Step 2: rsync each canonical dir from remote → snapshot ─────────────────
for dir in "${CANONICAL[@]}"; do
    echo "  fetching $dir/ ..."
    rsync_safe -avz \
        -e "ssh $SSH_OPTS" \
        "$REMOTE_DATA$dir/" \
        "$SNAPSHOT/$dir/"
done

for f in "${LOOSE_FILES[@]}"; do
    echo "  fetching $f ..."
    rsync_safe -avz \
        -e "ssh $SSH_OPTS" \
        "$REMOTE_DATA$f" \
        "$SNAPSHOT/$f"
done

# ── Step 3: find most-recent snapshot and sync → canonical dirs ──────────────
LATEST="$(ls -1d "$SNAP_DIR"/data-server-* 2>/dev/null | sort | tail -1)"
if [[ -z "$LATEST" ]]; then
    echo "ERROR: no snapshots found in $SNAP_DIR"
    exit 1
fi

echo ""
echo "=== pull-from-server: $LATEST → canonical DATA/ dirs ==="
if [[ "$REPLACE_CANONICAL" == true ]]; then
    echo "Mode: replace (--delete enabled; local-only canonical files can be removed)"
else
    echo "Mode: additive (local-only canonical files are preserved)"
fi

UPDATED=()
SKIPPED=()
for dir in "${CANONICAL[@]}"; do
    if [[ -d "$LATEST/$dir" ]]; then
        echo "  syncing $dir/ ..."
        rsync_args=(-a)
        [[ "$REPLACE_CANONICAL" == true ]] && rsync_args+=(--delete)
        rsync "${rsync_args[@]}" "$LATEST/$dir/" "$DATA_DIR/$dir/"
        UPDATED+=("$dir")
    else
        SKIPPED+=("$dir")
    fi
done

for f in "${LOOSE_FILES[@]}"; do
    if [[ -f "$LATEST/$f" ]]; then
        echo "  syncing $f ..."
        cp -f "$LATEST/$f" "$DATA_DIR/$f"
        UPDATED+=("$f")
    else
        SKIPPED+=("$f")
    fi
done

# ── Summary ──────────────────────────────────────────────────────────────────
echo ""
echo "=== Done ==="
echo "Snapshot: $SNAPSHOT"
echo "Synced from: $LATEST"
echo "Updated:  ${UPDATED[*]:-none}"
if [[ ${#SKIPPED[@]} -gt 0 ]]; then
    echo "Skipped (not in snapshot): ${SKIPPED[*]}"
fi

exit 0
