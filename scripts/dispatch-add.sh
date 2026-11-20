#!/bin/bash
# dispatch-add.sh — inject priority requests into the running dispatch.sh queue
#
# Usage:
#   dispatch-add --step orders <algebra_label1> [<label2> ...]
#   dispatch-add --step sl2    <order_label1>   [<label2> ...]
#   dispatch-add --step gamma0 <order_label> --matrix "[[1,0],[0,{3,2}]]"
#   dispatch-add --step gamma0 <order_label> --matrix M1 --matrix M2
#   dispatch-add --step gamma0 <order_label> --pdet-max 25
#   dispatch-add --step subs   <order_label> --index 9
#   dispatch-add --step subs   <order_label> --index 9..15
#   dispatch-add --step subs   <order_label> --index 9..15 --sequential
#   dispatch-add --step ranks  <group_label>
#   dispatch-add --step cbmf   <group_label>
#   dispatch-add --step cbmf   *
#   dispatch-add --step hecke-gamma0-ab <gamma0_label>
#   dispatch-add --step hecke-gamma0-ab *
#   dispatch-add --step ranks  <group_label> --do-over
#
# All positional arguments after --step <name> are treated as label targets.
# Wildcards: * means "all available items of this step type".
# Flags:
#   --matrix   "literal"  Magma-literal 2x2 matrix (can be repeated)
#   --pdet-max N          all prime-power SNFs with pdet <= N
#   --index N             subgroup index (or N..M for a range)
#   --sequential          queue index range one-at-a-time in order
#   --do-over             back up existing DATA/ file and recompute
#
# Writes to $REPO_ROOT/dispatch/priority.conf which dispatch.sh reads every 30s.

set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SELF_DIR/../.." && pwd)"
DISPATCH_DIR="$REPO_DIR/dispatch"
PRIORITY="$DISPATCH_DIR/priority.conf"

mkdir -p "$DISPATCH_DIR"

# ─────────────────────────────────────────────────────────────────────────────
# Argument parsing
# ─────────────────────────────────────────────────────────────────────────────
STEP=""
LABELS=()
MATRICES=()
PDET_MAX=""
INDEX_SPEC=""
SEQUENTIAL=false
DO_OVER=false

if [[ $# -eq 0 ]]; then
    echo "dispatch-add: no arguments. Run with --help for usage." >&2
    exit 1
fi

while [[ $# -gt 0 ]]; do
    case "$1" in
        --step)
            STEP="$2"; shift 2 ;;
        --matrix)
            MATRICES+=("$2"); shift 2 ;;
        --pdet-max)
            PDET_MAX="$2"; shift 2 ;;
        --index)
            INDEX_SPEC="$2"; shift 2 ;;
        --sequential)
            SEQUENTIAL=true; shift ;;
        --do-over)
            DO_OVER=true; shift ;;
        --help|-h)
            sed -n '2,30p' "$0" | sed 's/^# \?//'
            exit 0 ;;
        -*)
            echo "dispatch-add: unknown flag '$1'" >&2; exit 1 ;;
        *)
            LABELS+=("$1"); shift ;;
    esac
done

[[ -z "$STEP" ]] && { echo "dispatch-add: --step is required" >&2; exit 1; }

# ─────────────────────────────────────────────────────────────────────────────
# Validation helpers
# ─────────────────────────────────────────────────────────────────────────────
DATA_DIR="$REPO_DIR/magma/DATA"

validate_order_label() {
    local label="$1"
    # LMFDB order label: starts with <dim>.<form>... (e.g. 2.1.m4.1.2.1.1.2.1.1)
    if [[ ! "$label" =~ ^[0-9]+\. ]]; then
        echo "dispatch-add: '$label' does not look like an order label (expected <dim>.<form>...)" >&2
        return 1
    fi
}

validate_group_label() {
    local label="$1"
    # Group label: order_label + suffix (either gamma0 hash or sub prelabel)
    # Must contain at least one dot and be non-empty beyond that
    if [[ ! "$label" =~ \. ]]; then
        echo "dispatch-add: '$label' does not look like a group label" >&2
        return 1
    fi
}

check_order_exists() {
    local order="$1"
    local sl2_dir="$DATA_DIR/sl2"
    if [[ ! -d "$sl2_dir" ]]; then
        echo "dispatch-add: warning — DATA/sl2/ not found; cannot verify order '$order'" >&2
        return 0
    fi
    if ! grep -rq "$order" "$sl2_dir" 2>/dev/null; then
        echo "dispatch-add: warning — order '$order' not found in DATA/sl2/ (may be a prerequisite issue)" >&2
    fi
}

# ─────────────────────────────────────────────────────────────────────────────
# Emit a priority.conf entry
# ─────────────────────────────────────────────────────────────────────────────
emit_entry() {
    local step="$1" order="$2" item="$3"
    local do_over_flag=""
    [[ "$DO_OVER" == "true" ]] && do_over_flag=" do_over=true"
    local line
    line="step=$step order=$order item=$item${do_over_flag}"
    echo "$line" >> "$PRIORITY"
    echo "  queued: $line"
}

emit_comment() {
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    echo "# dispatch-add $ts: $*" >> "$PRIORITY"
}

# ─────────────────────────────────────────────────────────────────────────────
# Step handlers
# ─────────────────────────────────────────────────────────────────────────────
handle_orders() {
    [[ ${#LABELS[@]} -eq 0 ]] && { echo "dispatch-add: --step orders requires at least one algebra label" >&2; exit 1; }
    emit_comment "orders ${LABELS[*]}"
    for label in "${LABELS[@]}"; do
        emit_entry "orders" "$label" "$label"
    done
}

handle_sl2() {
    [[ ${#LABELS[@]} -eq 0 ]] && { echo "dispatch-add: --step sl2 requires at least one order label" >&2; exit 1; }
    emit_comment "sl2 ${LABELS[*]}"
    for label in "${LABELS[@]}"; do
        validate_order_label "$label" || exit 1
        emit_entry "sl2" "$label" "$label"
    done
}

handle_gamma0() {
    [[ ${#LABELS[@]} -eq 0 ]] && { echo "dispatch-add: --step gamma0 requires an order label" >&2; exit 1; }
    local order="${LABELS[0]}"
    validate_order_label "$order" || exit 1
    check_order_exists "$order"

    emit_comment "gamma0 order=$order"

    if [[ -n "$PDET_MAX" ]]; then
        # Wildcard by pdet: emit a special range entry; dispatch.sh will enumerate
        emit_entry "gamma0-pp" "$order" "pdet_max=$PDET_MAX"
        return
    fi

    if [[ ${#MATRICES[@]} -eq 0 ]]; then
        echo "dispatch-add: --step gamma0 requires --matrix or --pdet-max" >&2
        exit 1
    fi

    for mat in "${MATRICES[@]}"; do
        # Item is the Magma-literal matrix string; dispatch-gamma0.mag will parse via GetEnv
        emit_entry "gamma0-pp" "$order" "matrix=$mat"
    done
}

handle_subs() {
    [[ ${#LABELS[@]} -eq 0 ]] && { echo "dispatch-add: --step subs requires an order label" >&2; exit 1; }
    local order="${LABELS[0]}"
    validate_order_label "$order" || exit 1

    [[ -z "$INDEX_SPEC" ]] && { echo "dispatch-add: --step subs requires --index N or --index N..M" >&2; exit 1; }

    emit_comment "subs order=$order index=$INDEX_SPEC sequential=$SEQUENTIAL"

    if [[ "$INDEX_SPEC" =~ ^([0-9]+)\.\.([0-9]+)$ ]]; then
        local lo="${BASH_REMATCH[1]}" hi="${BASH_REMATCH[2]}"
        local prev=""
        for (( i=lo; i<=hi; i++ )); do
            local entry="index=$i"
            [[ "$SEQUENTIAL" == "true" && -n "$prev" ]] && entry="$entry after=$prev"
            emit_entry "subs" "$order" "$entry"
            prev="index=$i"
        done
    elif [[ "$INDEX_SPEC" =~ ^[0-9]+$ ]]; then
        emit_entry "subs" "$order" "index=$INDEX_SPEC"
    else
        echo "dispatch-add: invalid --index '$INDEX_SPEC' (expected N or N..M)" >&2
        exit 1
    fi
}

handle_ranks() {
    [[ ${#LABELS[@]} -eq 0 ]] && { echo "dispatch-add: --step ranks requires a group label" >&2; exit 1; }
    emit_comment "ranks ${LABELS[*]}"
    for label in "${LABELS[@]}"; do
        if [[ "$label" == "*" ]]; then
            emit_entry "ranks-gamma0" "*" "*"
            emit_entry "ranks-subs"   "*" "*"
        else
            validate_group_label "$label" || exit 1
            # Determine whether this is a gamma0 or sub label by structure
            # Sub labels contain a cycle-structure segment (prelabel); gamma0 labels have a hash.
            # Heuristic: gamma0 labels end in a base62 hash (alphanumeric, len ~5-7);
            # sub labels end in ordinal letters after a dash. For now, emit both and
            # let dispatch.sh route by checking DATA/ dirs.
            emit_entry "ranks" "*" "label=$label"
        fi
    done
}

handle_cbmf() {
    [[ ${#LABELS[@]} -eq 0 ]] && { echo "dispatch-add: --step cbmf requires a group label or *" >&2; exit 1; }
    emit_comment "cbmf ${LABELS[*]}"
    for label in "${LABELS[@]}"; do
        if [[ "$label" == "*" ]]; then
            emit_entry "cbmf-gamma0" "*" "*"
            emit_entry "cbmf-sub"    "*" "*"
        else
            validate_group_label "$label" || exit 1
            emit_entry "cbmf" "*" "label=$label"
        fi
    done
}

handle_hecke_gamma0_ab() {
    [[ ${#LABELS[@]} -eq 0 ]] && { echo "dispatch-add: --step hecke-gamma0-ab requires a Gamma0 label or *" >&2; exit 1; }
    emit_comment "hecke-gamma0-ab ${LABELS[*]}"
    for label in "${LABELS[@]}"; do
        if [[ "$label" == "*" ]]; then
            local prio_dir="$DATA_DIR/tables/priority-hecke-gamma0-ab"
            local found=false
            if [[ -d "$prio_dir" ]]; then
                while IFS= read -r line; do
                    [[ -z "${line// }" || "$line" == \#* ]] && continue
                    echo "$line" >> "$PRIORITY"
                    echo "  queued: $line"
                    found=true
                done < <(cat "$prio_dir"/phase-*.md 2>/dev/null)
            fi
            [[ "$found" == "true" ]] || {
                echo "dispatch-add: no generated hecke-gamma0-ab priority entries found in $prio_dir" >&2
                exit 1
            }
        else
            validate_group_label "$label" || exit 1
            local order="${label%.*.*}"
            emit_entry "hecke-gamma0-ab" "$order" "$label"
        fi
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# Dispatch
# ─────────────────────────────────────────────────────────────────────────────
echo "dispatch-add → $PRIORITY"
case "$STEP" in
    orders)  handle_orders ;;
    sl2)     handle_sl2 ;;
    gamma0)  handle_gamma0 ;;
    subs)    handle_subs ;;
    ranks)   handle_ranks ;;
    cbmf)    handle_cbmf ;;
    hecke-gamma0-ab) handle_hecke_gamma0_ab ;;
    *) echo "dispatch-add: unknown step '$STEP' (valid: orders sl2 gamma0 subs ranks cbmf hecke-gamma0-ab)" >&2; exit 1 ;;
esac

echo "Done. dispatch.sh will pick up new entries within 30s."
