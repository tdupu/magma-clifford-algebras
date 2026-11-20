#!/bin/bash
# dispatch-add-quat-hom-ranks.sh
#
# Inject all positive-ab-rank quaternion Gamma0 groups into the dispatch
# priority queue (Tier 0) in ascending index order (phases 1-5).
#
# Default: do_over=false (the dispatcher's done-check skips already-computed
# entries). Pass --do-over to force recomputation — useful after a correctness
# fix invalidates previously-computed hom_rank values (e.g. #322).
#
# Run on UPF after `git pull`:
#   cd ~/hecke
#   bash magma/scripts/dispatch-add-quat-hom-ranks.sh [--phase N] [--do-over]
#
# Options:
#   --phase N   inject only phase N (1=idx 1-200, 2=201-400, ... 5=801-1000)
#               default: inject all 5 phases
#   --dry-run   print what would be added, don't write to priority.conf
#   --do-over   force recomputation of already-computed entries (opt-in;
#               historically the default during #322 backfill)
#
# Prerequisites: dispatch.sh must already be running on aia-s27.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
DISPATCH_ADD="$SCRIPT_DIR/dispatch-add.sh"
DATA_DIR="$REPO_DIR/magma/DATA/gamma0"

PHASE_FILTER=""
DRY_RUN=0
DO_OVER_FLAG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --phase)   PHASE_FILTER="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        --do-over) DO_OVER_FLAG="--do-over"; shift ;;
        *) echo "Unknown flag: $1"; exit 1 ;;
    esac
done

QUAT_ORDERS=(
    "3.1_1.m64.1.2.1.4.2.1.1"
    "3.1_2.m64.32.16.1.4.2.1.1"
    "3.1_3.m144.48.24.1.9.3.1.1"
    "3.1_7.m784.112.56.1.49.7.1.1"
    "3.2_2.m64.64.8.1.4.2.1.1"
    "3.2_a.m400.5120.160.1.25.5.1.1"
    "3.2_e.m784.7168.224.1.49.7.1.1"
    "3.2_q.m2704.13312.416.1.169.13.1.1"
)

phase_bounds() {
    case "$1" in
        1) echo "1 200" ;;
        2) echo "201 400" ;;
        3) echo "401 600" ;;
        4) echo "601 800" ;;
        5) echo "801 1000" ;;
        *) echo "Unknown phase $1" >&2; exit 1 ;;
    esac
}

# Collect all candidate (order_label, gamma0_label, index) triples,
# sorted globally by (index, order, label), then bin by phase.
# We scan the live DATA files — no dependency on the markdown lists.

total=0
for phase in 1 2 3 4 5; do
    [[ -n "$PHASE_FILTER" && "$phase" != "$PHASE_FILTER" ]] && continue

    read -r idx_min idx_max <<< "$(phase_bounds $phase)"
    echo "=== Phase $phase: index [$idx_min, $idx_max] ==="

    # Build sorted list of candidates for this phase using awk
    candidates=()
    while IFS=$'\t' read -r order label index; do
        candidates+=("$order $label $index")
    done < <(
        for ol in "${QUAT_ORDERS[@]}"; do
            d="$DATA_DIR/$ol"
            [[ -d "$d" ]] || continue
            for f in "$d"/*; do
                [[ -f "$f" ]] || continue
                awk -F'|' -v ol="$ol" -v lo="$idx_min" -v hi="$idx_max" '
                {
                    ab_str=$1; idx=$7+0; label=$8; pdet=$9+0
                    if(idx < lo || idx > hi) next
                    # count zeros in abelianization
                    n=split(ab_str,a,","); ab_rank=0
                    for(i=1;i<=n;i++) { gsub(/[^0-9]/,"",a[i]); if(a[i]+0==0) ab_rank++ }
                    if(ab_rank == 0) next
                    print ol "\t" label "\t" idx
                }' "$f" 2>/dev/null
            done
        done | sort -t$'\t' -k3,3n -k1,1 -k2,2
    )

    n=${#candidates[@]}
    echo "  Found $n candidates"
    (( total += n ))

    for entry in "${candidates[@]}"; do
        read -r order label index <<< "$entry"
        if [[ $DRY_RUN -eq 1 ]]; then
            echo "  [dry-run] dispatch-add --step ranks $label $DO_OVER_FLAG  (idx=$index)"
        else
            bash "$DISPATCH_ADD" --step ranks "$label" $DO_OVER_FLAG
        fi
    done
    echo "  Phase $phase: $n items injected."
    echo ""
done

echo "Total injected: $total groups across phases."
