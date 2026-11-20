#!/usr/bin/env bash
# cleaner-eigenforms.sh
#
# Phase 8 pre-WriteLine (#280): scans DATA/cbmf_*_eigenforms/ for files that
# currently store hecke_field_poly = [0,1] (the rational sentinel) and
# lists them as candidates for regeneration once Phase 6.5 step 2 lands.
#
# GATED: the actual re-run call (commented out below) requires
# hecke_field_poly_primitive to produce polredabs-canonicalized polynomials
# (Phase 6.5 step 2, feat/280-step2-*). Do not uncomment until that merge.
#
# Background: after Phase 6.5, some eigenforms that were computed before the
# Polredabs fix landed will have hecke_field_poly = [0,1] stored on disk but
# the live constructor will now produce the correct K ≠ Q polynomial. This
# script identifies which files need regeneration and, once the gate lifts,
# drives the re-run.
#
# Eigenform file format (pipe-delimited, 1-indexed):
#   $1  eigenvalues (list of lists)
#   $4  hecke_field_poly  ← checked here
#   $6  primes_used
#   $8  label
#   $10 parent_label
#
# Usage (from magma/make/one-offs/):
#   DRY_RUN=1 bash cleaner-eigenforms.sh          # scan only, no rewrites (DEFAULT)
#   bash cleaner-eigenforms.sh                    # !! GATED — see comment above !!
#   DATA_ROOT=/path/to/magma bash cleaner-eigenforms.sh   # override data root

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_ROOT="${DATA_ROOT:-$SCRIPT_DIR/../../}"
DATA_DIR="$DATA_ROOT/DATA"
DRY_RUN="${DRY_RUN:-1}"

gamma0_dir="$DATA_DIR/cbmf_gamma0_eigenforms"
sub_dir="$DATA_DIR/cbmf_sub_eigenforms"

rational_poly="[0,1]"
candidates=()

scan_dir() {
    local dir="$1"
    local kind="$2"

    [[ -d "$dir" ]] || return 0

    while IFS= read -r -d '' f; do
        [[ -f "$f" ]] || continue
        local poly
        poly=$(awk -F"|" 'NR==1 { print $4 }' "$f" 2>/dev/null || true)
        if [[ "$poly" == "$rational_poly" ]]; then
            candidates+=("$kind:$f")
        fi
    done < <(find "$dir" -mindepth 2 -maxdepth 2 -type f -print0 2>/dev/null)
}

echo "==> Scanning $gamma0_dir for hecke_field_poly = [0,1]"
scan_dir "$gamma0_dir" "gamma0"

echo "==> Scanning $sub_dir for hecke_field_poly = [0,1]"
scan_dir "$sub_dir" "sub"

echo ""
echo "==> Found ${#candidates[@]} rational eigenform file(s) (hecke_field_poly = [0,1]):"
for entry in "${candidates[@]}"; do
    kind="${entry%%:*}"
    fpath="${entry#*:}"
    label=$(awk -F"|" 'NR==1 { print $8 }' "$fpath" 2>/dev/null || basename "$fpath")
    printf "  [%s] %s\n" "$kind" "$label"
done

if [[ "$DRY_RUN" == "1" ]]; then
    echo ""
    echo "==> DRY_RUN=1 (default): no files rewritten."
    echo "    GATED: re-run is disabled until Phase 6.5 step 2 merges."
    echo "    Once that lands, unset DRY_RUN and uncomment the regeneration block."
    exit 0
fi

# ── GATED: regeneration block ─────────────────────────────────────────────────
# Uncomment and fill in once feat/280-step2-* merges.
#
# echo ""
# echo "==> Regenerating ${#candidates[@]} eigenform file(s) with updated constructor..."
# for entry in "${candidates[@]}"; do
#     kind="${entry%%:*}"
#     fpath="${entry#*:}"
#     label=$(awk -F"|" 'NR==1 { print $8 }' "$fpath" 2>/dev/null || basename "$fpath")
#     parent=$(awk -F"|" 'NR==1 { print $10 }' "$fpath" 2>/dev/null)
#     printf "  Regenerating [%s] %s (parent: %s)...\n" "$kind" "$label" "$parent"
#     # EIGENFORM_LABEL="$label" PARENT_LABEL="$parent" KIND="$kind" \
#     #     magma ../../make/one-offs/regen-single-eigenform.mag
# done
# echo "==> Done."
# ─────────────────────────────────────────────────────────────────────────────

echo ""
echo "ERROR: regeneration block is GATED on Phase 6.5 step 2."
echo "Set DRY_RUN=1 (the default) until that merge lands."
exit 1
