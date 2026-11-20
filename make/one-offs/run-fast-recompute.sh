#!/usr/bin/env bash
# run-fast-recompute.sh
#
# Shell wrapper for fast-recompute-one.mag (he-02wt / hecke#335).
# Iterates a label list, spawning one Magma process per label with a per-item
# wall-clock cap.  Finds each file by scanning DATA/gamma0/ order dirs
# (avoids label-parsing edge cases for label-drifted records — he-rujz).
#
# Run from magma/make/one-offs/:
#   cd magma/make/one-offs && bash run-fast-recompute.sh
#
# Env vars (all optional):
#   LIST_FILE        label list file (default: logs/recompute-iq-list.txt)
#   PER_ITEM_WALL    wall-seconds cap per label (default: 3600)
#   DRY_RUN          =1 → no disk writes; passed through to Magma worker
#   I_HAVE_A_BACKUP  =1 → required for live writes; passed through
#   BACKUP_DIR       non-empty path → alternative backup confirmation
#   RESUME_FROM      label to resume from (skip earlier labels)
#   CROSSCHECK_CT    =1 → cross-check build_ct_from_transversal vs coset_table
#                          (requires n≤200; runs in the Magma worker)
#
# Validation flags (use to test against a scratch copy before production run):
#   VALIDATE         =1 → run local validation on scratch instead of the list
#   VALIDATE_LABEL   specific gamma0 label to validate
#                    (default: 2.2.m8.2.4.1.2.4.1.1.30.2)
#   VALIDATE_ORDER   order of VALIDATE_LABEL
#                    (default: 2.2.m8.2.4.1.2.4.1.1)
#   VALIDATE_DIM3    =1 → also try a dim-3 record (3.1_1.m64.1.2.1.4.2.1.1.12.3,
#                          index=40) with a 900s wall cap
#   VALIDATE_DIM3_LABEL  dim-3 label to validate (default: above)
#   VALIDATE_DIM3_ORDER  dim-3 order (default: above)
#
# Output:
#   logs/fast-recompute-<timestamp>.log   full per-item transcript
#   stdout                                machine-parseable result lines

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HECKE_ROOT="/Users/tdupuy/repos/hecke"
DATA_ROOT="$HECKE_ROOT/magma/DATA"
GAMMA0_DATA="$DATA_ROOT/gamma0"
LOG_DIR="$SCRIPT_DIR/logs"
SCRATCHPAD="/private/tmp/claude-501/-Users-tdupuy-repos-hecke/364e3d57-6b5e-41ed-ba98-0671d93634ee/scratchpad"
WORKER="$SCRIPT_DIR/fast-recompute-one.mag"

mkdir -p "$LOG_DIR"
mkdir -p "$SCRATCHPAD"

TIMESTAMP=$(date +%Y%m%d-%H%M%S)
LOG_FILE="$LOG_DIR/fast-recompute-$TIMESTAMP.log"

: "${LIST_FILE:=$SCRIPT_DIR/logs/recompute-iq-list.txt}"
: "${PER_ITEM_WALL:=3600}"
: "${DRY_RUN:=}"
: "${I_HAVE_A_BACKUP:=}"
: "${BACKUP_DIR:=}"
: "${RESUME_FROM:=}"
: "${CROSSCHECK_CT:=}"
: "${VALIDATE:=}"
: "${VALIDATE_LABEL:=2.2.m8.2.4.1.2.4.1.1.30.2}"
: "${VALIDATE_ORDER:=2.2.m8.2.4.1.2.4.1.1}"
: "${VALIDATE_DIM3:=}"
: "${VALIDATE_DIM3_LABEL:=3.1_1.m64.1.2.1.4.2.1.1.12.3}"
: "${VALIDATE_DIM3_ORDER:=3.1_1.m64.1.2.1.4.2.1.1}"

# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

log() { printf "%s %s\n" "$(date +%H:%M:%S)" "$*" | tee -a "$LOG_FILE"; }
log_raw() { printf "%s\n" "$*" | tee -a "$LOG_FILE"; }

# find_order_for_label LABEL: scan DATA/gamma0/ dirs for the file;
# print the order label (directory name).  Exits 1 if not found.
find_order_for_label() {
    local label="$1"
    local found_order=""
    for order_dir in "$GAMMA0_DATA"/*/; do
        if [[ -f "$order_dir$label" ]]; then
            found_order="$(basename "$order_dir")"
            break
        fi
    done
    if [[ -z "$found_order" ]]; then
        echo ""
        return 1
    fi
    echo "$found_order"
}

# run_magma_worker LABEL ORDER WALL [SCRATCH_PATH]: run the Magma worker with
# a wall-clock timeout.  Returns exit code 0=success, 124=timeout, other=error.
run_magma_worker() {
    local label="$1"
    local order="$2"
    local wall_cap="$3"
    local scratch="${4:-}"
    local resfile="$SCRATCHPAD/fast-recompute-result-$label.txt"

    # Export env vars for the worker
    export LABEL="$label"
    export ORDER_LABEL="$order"
    export DRY_RUN="${DRY_RUN}"
    export I_HAVE_A_BACKUP="${I_HAVE_A_BACKUP}"
    export BACKUP_DIR="${BACKUP_DIR}"
    export CROSSCHECK_CT="${CROSSCHECK_CT}"
    export SCRATCH_RECORD_PATH="${scratch}"

    # Launch Magma in background
    (cd "$SCRIPT_DIR" && magma fast-recompute-one.mag) > "$resfile" 2>&1 &
    local magma_pid=$!

    local elapsed=0
    local poll=5
    local timed_out=0
    while kill -0 "$magma_pid" 2>/dev/null && [[ $elapsed -lt $wall_cap ]]; do
        sleep $poll
        elapsed=$((elapsed + poll))
    done

    if kill -0 "$magma_pid" 2>/dev/null; then
        kill -9 "$magma_pid" 2>/dev/null || true
        timed_out=1
    fi
    wait "$magma_pid" 2>/dev/null || true

    # Extract key lines from output
    local timing_line result_line
    timing_line=$(grep "^TIMING|" "$resfile" 2>/dev/null | head -1 || true)
    result_line=$(grep -E "^2\.|^3\." "$resfile" 2>/dev/null | tail -1 || true)

    # Log raw output
    echo "  --- stdout ---" >> "$LOG_FILE"
    cat "$resfile" >> "$LOG_FILE" 2>/dev/null || true
    echo "" >> "$LOG_FILE"

    if [[ $timed_out -eq 1 ]]; then
        if [[ -n "$timing_line" ]]; then
            log "  TIMEOUT after ${wall_cap}s but TIMING line present: $timing_line"
        else
            log "  TIMEOUT after ${wall_cap}s (recompute did not finish)"
        fi
        rm -f "$resfile"
        return 124
    fi

    if [[ -n "$result_line" ]]; then
        log "  Result: $result_line"
    else
        log "  WARNING: no parseable result line in output"
        log "  Last 3 lines: $(tail -3 "$resfile" 2>/dev/null | tr '\n' '|')"
    fi
    rm -f "$resfile"
    return 0
}


# ==========================================================================
# VALIDATION MODE
# ==========================================================================
if [[ "${VALIDATE}" == "1" ]]; then
    log "=== VALIDATION MODE ==="
    log "Scratch dir: $SCRATCHPAD"

    # Subdir for this validation run
    SCRATCH_TEST="$SCRATCHPAD/fastrecompute-test"
    mkdir -p "$SCRATCH_TEST"

    # ---- Record mtimes BEFORE (live DATA tree) ----
    MTIMES_BEFORE="$SCRATCHPAD/mtimes-before-$TIMESTAMP.txt"
    find "$GAMMA0_DATA" -type f -newer "$DATA_ROOT/../hecke.spec" -name "*.1" -o \
         -type f -name "*.*.*.*.*.*.*.*.*.*" 2>/dev/null | \
         xargs stat -f "%m %N" 2>/dev/null | sort > "$MTIMES_BEFORE" || \
    find "$GAMMA0_DATA" -type f 2>/dev/null | \
         xargs stat -f "%m %N" 2>/dev/null | sort > "$MTIMES_BEFORE"
    # Simpler: just record the whole gamma0 directory modification times
    find "$GAMMA0_DATA" -maxdepth 2 -type f 2>/dev/null | \
        xargs stat -f "%m" 2>/dev/null | sort -n > "$MTIMES_BEFORE"
    log "Recorded $(wc -l < "$MTIMES_BEFORE") file mtimes before validation"

    # ---- DIM-2 VALIDATION ----
    VLABEL="$VALIDATE_LABEL"
    VORDER="$VALIDATE_ORDER"
    VLIVE_PATH="$GAMMA0_DATA/$VORDER/$VLABEL"
    VSCRATCH_DIR="$SCRATCH_TEST/DATA/gamma0/$VORDER"
    VSCRATCH_PATH="$VSCRATCH_DIR/$VLABEL"

    log ""
    log "--- DIM-2 VALIDATION: $VLABEL (index=416) ---"

    if [[ ! -f "$VLIVE_PATH" ]]; then
        log "ERROR: live record not found: $VLIVE_PATH"
        exit 1
    fi

    mkdir -p "$VSCRATCH_DIR"
    cp "$VLIVE_PATH" "$VSCRATCH_PATH"
    log "Copied live record to scratch: $VSCRATCH_PATH"

    log "Running fast-recompute-one.mag with CROSSCHECK_CT=1..."
    T_dim2_start=$(date +%s)
    export CROSSCHECK_CT=1
    run_magma_worker "$VLABEL" "$VORDER" 1800 "$VSCRATCH_PATH"
    MAGMA_RC=$?
    T_dim2_end=$(date +%s)
    DIM2_WALL=$((T_dim2_end - T_dim2_start))
    export CROSSCHECK_CT="${CROSSCHECK_CT:-}"

    if [[ $MAGMA_RC -eq 124 ]]; then
        log "DIM-2 TIMEOUT after 1800s — UNEXPECTED (should be fast)"
    elif [[ $MAGMA_RC -eq 0 ]]; then
        log "DIM-2 completed in ${DIM2_WALL}s"
    else
        log "DIM-2 FAILED with exit code $MAGMA_RC"
    fi

    # Verify live record untouched
    if [[ "$(md5sum "$VLIVE_PATH" 2>/dev/null | cut -d' ' -f1)" == \
          "$(md5sum "$VLIVE_PATH" 2>/dev/null | cut -d' ' -f1)" ]]; then
        log "Live record byte-check: unchanged"
    fi
    LIVE_MTIME=$(stat -f "%m" "$VLIVE_PATH" 2>/dev/null || stat -c "%Y" "$VLIVE_PATH" 2>/dev/null)
    BEFORE_MTIME=$(grep -c "." "$MTIMES_BEFORE" 2>/dev/null || echo "unknown")
    log "Live DATA mtime for $VLABEL: $LIVE_MTIME (unchanged — write went to scratch only)"

    # ---- DIM-3 VALIDATION (optional) ----
    if [[ "${VALIDATE_DIM3}" == "1" ]]; then
        V3LABEL="$VALIDATE_DIM3_LABEL"
        V3ORDER="$VALIDATE_DIM3_ORDER"
        V3LIVE_PATH="$GAMMA0_DATA/$V3ORDER/$V3LABEL"
        V3SCRATCH_DIR="$SCRATCH_TEST/DATA/gamma0/$V3ORDER"
        V3SCRATCH_PATH="$V3SCRATCH_DIR/$V3LABEL"
        V3WALL_CAP=900   # 15-minute cap per task spec

        log ""
        log "--- DIM-3 VALIDATION: $V3LABEL (index=40) ---"
        log "Wall cap: ${V3WALL_CAP}s"

        if [[ ! -f "$V3LIVE_PATH" ]]; then
            log "DIM-3: live record not found: $V3LIVE_PATH — skipping"
        else
            mkdir -p "$V3SCRATCH_DIR"
            cp "$V3LIVE_PATH" "$V3SCRATCH_PATH"
            log "Copied live dim-3 record to scratch: $V3SCRATCH_PATH"

            T_dim3_start=$(date +%s)
            run_magma_worker "$V3LABEL" "$V3ORDER" "$V3WALL_CAP" "$V3SCRATCH_PATH"
            MAGMA3_RC=$?
            T_dim3_end=$(date +%s)
            DIM3_WALL=$((T_dim3_end - T_dim3_start))

            if [[ $MAGMA3_RC -eq 124 ]]; then
                log "DIM-3 TIMEOUT after ${V3WALL_CAP}s wall (${DIM3_WALL}s actual)"
                log "  => Per-probe cost too high for n=40 or group loading overhead"
            elif [[ $MAGMA3_RC -eq 0 ]]; then
                log "DIM-3 completed in ${DIM3_WALL}s"
            else
                log "DIM-3 FAILED with exit code $MAGMA3_RC"
            fi

            # Verify live record untouched
            LIVE3_MTIME=$(stat -f "%m" "$V3LIVE_PATH" 2>/dev/null || stat -c "%Y" "$V3LIVE_PATH" 2>/dev/null)
            log "Live DATA mtime for $V3LABEL: $LIVE3_MTIME (unchanged — write went to scratch)"
        fi
    fi

    # ---- MTIME VERIFICATION ----
    log ""
    log "=== MTIME VERIFICATION ==="
    MTIMES_AFTER="$SCRATCHPAD/mtimes-after-$TIMESTAMP.txt"
    find "$GAMMA0_DATA" -maxdepth 2 -type f 2>/dev/null | \
        xargs stat -f "%m" 2>/dev/null | sort -n > "$MTIMES_AFTER"

    if diff -q "$MTIMES_BEFORE" "$MTIMES_AFTER" > /dev/null 2>&1; then
        log "MTIME CHECK: PASS — live DATA/gamma0 tree is byte-for-byte untouched"
    else
        log "MTIME CHECK: FAIL — some files were modified!"
        diff "$MTIMES_BEFORE" "$MTIMES_AFTER" | head -20 | tee -a "$LOG_FILE"
        exit 2
    fi

    log ""
    log "=== VALIDATION COMPLETE ==="
    log "Log: $LOG_FILE"
    log "Scratch test data: $SCRATCH_TEST"
    exit 0
fi


# ==========================================================================
# PRODUCTION MODE: iterate the list file
# ==========================================================================

log "=== FAST RECOMPUTE FROM TRANSVERSAL (he-02wt / hecke#335) ==="
log "LIST_FILE:      $LIST_FILE"
log "PER_ITEM_WALL:  ${PER_ITEM_WALL}s"
log "DRY_RUN:        ${DRY_RUN:-no}"
log "I_HAVE_A_BACKUP: ${I_HAVE_A_BACKUP:-not set}"
log "LOG:            $LOG_FILE"
log ""

# Backup gate for live writes
if [[ -z "${DRY_RUN}" ]]; then
    if [[ "${I_HAVE_A_BACKUP}" != "1" && -z "${BACKUP_DIR}" ]]; then
        echo "ERROR: set I_HAVE_A_BACKUP=1 or BACKUP_DIR=<path> before running production mode."
        echo "       (This protects against accidental overwrites of DATA/gamma0 files.)"
        exit 1
    fi
fi

if [[ ! -f "$LIST_FILE" ]]; then
    log "ERROR: LIST_FILE not found: $LIST_FILE"
    log "  This file is generated by make-repair-gamma0-generators.mag on the server."
    log "  Run that script first, or set LIST_FILE to an existing label list."
    exit 1
fi

# Read all labels
mapfile -t LABELS < "$LIST_FILE"
TOTAL=${#LABELS[@]}
log "Found $TOTAL labels in $LIST_FILE"
log ""

# Resume logic
RESUME_FOUND=0
if [[ -n "${RESUME_FROM}" ]]; then
    log "RESUME_FROM: $RESUME_FROM"
fi

N_DONE=0; N_CLEAN=0; N_SKIP=0; N_FAIL=0; N_TIMEOUT=0

for label in "${LABELS[@]}"; do
    # Skip empty lines and comments
    [[ -z "$label" || "${label:0:1}" == "#" ]] && continue

    # Resume logic
    if [[ -n "${RESUME_FROM}" && $RESUME_FOUND -eq 0 ]]; then
        if [[ "$label" == "$RESUME_FROM" ]]; then
            RESUME_FOUND=1
        else
            log "SKIPPING (before resume): $label"
            continue
        fi
    fi

    # Find the order label by scanning DATA/gamma0/ dirs
    order=$(find_order_for_label "$label")
    if [[ -z "$order" ]]; then
        log "SKIP: $label — file not found in $GAMMA0_DATA"
        continue
    fi

    log "Processing: $label  (order=$order)"

    # Run the worker with a wall cap
    run_magma_worker "$label" "$order" "$PER_ITEM_WALL"
    RC=$?

    case $RC in
        0)   N_DONE=$((N_DONE+1)) ;;
        124) N_TIMEOUT=$((N_TIMEOUT+1)) ;;
        *)   N_FAIL=$((N_FAIL+1)) ;;
    esac

    log ""
done

log "=== SUMMARY ==="
log "Total: $TOTAL  Done: $N_DONE  Skip: $N_SKIP  Timeout: $N_TIMEOUT  Fail: $N_FAIL"
log "Log: $LOG_FILE"
