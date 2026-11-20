#!/bin/bash
# Stage 2 of the magma/ cleanup: move all "driver" scripts into magma/make/.
#
# This combines:
#   (a) the 15 make_*.mag data-generation scripts
#   (b) the 15 research one-off "Bucket C2" drivers
#       (compute-hecke, compute-orders, groups-quat13, etc.)
#
# Per Taylor's earlier choice, both groups land in magma/make/.
# Stage 3a will then move primes.mag / count-cusps.mag / etc. into
# magma/scripts/, and at that point the remaining "../primes.mag" loads
# emitted by this script become "../scripts/primes.mag".
#
# Run from anywhere — the script cd's to the repo root by itself.

set -euo pipefail

REPO="/Users/tdupuy/repos/hecke"
cd "$REPO"

if [[ -f .git/index.lock ]]; then
  echo "Removing stale .git/index.lock"
  rm -f .git/index.lock
fi

echo "==> Branch: $(git branch --show-current)"

mkdir -p magma/make

#
# 1. The make_*.mag family (15 files, all tracked)
#
echo "==> Moving 15 make_*.mag files"
MAKE_FILES=(
  make_clifford_euclidean-1.mag
  make_clifford_euclidean-2.mag
  make_clifford_euclidean-3.mag
  make_gamma-1-1.mag
  make_gamma-1.mag
  make_gamma-2.mag
  make_gamma0-1-2-3.mag
  make_gamma0_rational_prime.mag
  make_gamma0_table.mag
  make_hecke_6.mag
  make_orders.mag
  make_sequences.mag
  make_sl2-1.mag
  make_sl2-2.mag
  make_sl2-3.mag
)
for f in "${MAKE_FILES[@]}"; do
  git mv "magma/$f" "magma/make/$f"
done

#
# 2. Bucket C2 research one-off drivers (15 files, all tracked)
#
echo "==> Moving 15 research drivers"
C2_FILES=(
  compute-hecke.mag
  compute-orders.mag
  groups-quat13.mag
  same-index-groups.mag
  two-cusps-ind-18.mag
  wrong-aq.mag
  aq-rank-1-to-24.mag
  torsion-hurwitz.mag
  subgps_m1m1.mag
  subgps_m1m3.mag
  lifting.mag
  practice-relations.mag
  fundamental-domain-1-3.mag
  primes_up_to.mag
  coset-table.mag
)
for f in "${C2_FILES[@]}"; do
  git mv "magma/$f" "magma/make/$f"
done

#
# 3. Standard path rewrites for everything that just landed in magma/make/.
#    BSD sed: -i '' is required. \. = literal dot in BRE.
#
echo "==> Applying standard path rewrites"
ALL_MOVED=()
for f in "${MAKE_FILES[@]}" "${C2_FILES[@]}"; do
  ALL_MOVED+=("magma/make/$f")
done

for f in "${ALL_MOVED[@]}"; do
  # AttachSpec("hecke.spec")        -> AttachSpec("../hecke.spec")
  sed -i '' 's|AttachSpec("hecke\.spec")|AttachSpec("../hecke.spec")|g'   "$f"
  # SetLMFDBRootFolder(".")         -> SetLMFDBRootFolder("../")
  sed -i '' 's|SetLMFDBRootFolder("\.")|SetLMFDBRootFolder("../")|g'      "$f"
  # SetLMFDBRootFolder("./")        -> SetLMFDBRootFolder("../")
  sed -i '' 's|SetLMFDBRootFolder("\./")|SetLMFDBRootFolder("../")|g'     "$f"
done

#
# 4. Special-case rewrites
#

echo "==> Applying special-case rewrites"

# make_gamma0_table.mag had unusual paths:
#   AttachSpec("magma/hecke.spec")   -> "../hecke.spec"
#   SetLMFDBRootFolder("magma")      -> "../"
sed -i '' 's|AttachSpec("magma/hecke\.spec")|AttachSpec("../hecke.spec")|g'  magma/make/make_gamma0_table.mag
sed -i '' 's|SetLMFDBRootFolder("magma")|SetLMFDBRootFolder("../")|g'        magma/make/make_gamma0_table.mag

# Cross-file load rewrites. The loaded files (primes.mag, count-cusps.mag,
# fundamental-domain.mag) are still at the top level of magma/ in Stage 2,
# so the new load string is "../<name>.mag". Stage 3a will rewrite these
# again to "../scripts/<name>.mag" once the loaded files relocate.

# compute-hecke.mag: load "primes.mag"
sed -i '' 's|load "primes\.mag"|load "../primes.mag"|g'         magma/make/compute-hecke.mag

# groups-quat13.mag: load "primes.mag", load "count-cusps.mag"
sed -i '' 's|load "primes\.mag"|load "../primes.mag"|g'         magma/make/groups-quat13.mag
sed -i '' 's|load "count-cusps\.mag"|load "../count-cusps.mag"|g' magma/make/groups-quat13.mag

# same-index-groups.mag: load "primes.mag"
sed -i '' 's|load "primes\.mag"|load "../primes.mag"|g'         magma/make/same-index-groups.mag

# lifting.mag: load "fundamental-domain.mag"
sed -i '' 's|load "fundamental-domain\.mag"|load "../fundamental-domain.mag"|g' magma/make/lifting.mag

# Note: make_orders.mag has `load "make_sequences.mag"` — make_sequences.mag
# is moving to magma/make/ alongside it, so the bare "make_sequences.mag"
# load string still resolves correctly. NO rewrite needed for that.
#
# Note: coset-table.mag has `load "coset-table.mag"` inside /* ... */
# comments showing example usage. Self-loads from inside its own folder
# still work, so leave those alone.

#
# 5. Stage tracked edits
#
echo "==> Staging changes"
git add "${ALL_MOVED[@]}"

# Sanity: no .ipynb should be staged in Stage 2.
if git diff --cached --name-only | grep -q '\.ipynb$'; then
  echo "ERROR: an .ipynb file got staged — aborting before commit." >&2
  git diff --cached --name-only | grep '\.ipynb$' >&2
  exit 1
fi

#
# 6. Commit
#
echo "==> Committing"
git commit -m "Cleanup stage 2: move data-generation and research drivers into magma/make/

15 make_*.mag files (data-generation scripts) and 15 Bucket C2 research
one-off driver scripts are all relocated into a new magma/make/ directory.

Path rewrites inside the moved files:
  AttachSpec(\"hecke.spec\")         -> \"../hecke.spec\"
  AttachSpec(\"magma/hecke.spec\")   -> \"../hecke.spec\"   (make_gamma0_table.mag)
  SetLMFDBRootFolder(\".\")          -> \"../\"
  SetLMFDBRootFolder(\"./\")         -> \"../\"
  SetLMFDBRootFolder(\"magma\")      -> \"../\"             (make_gamma0_table.mag)

Cross-file load rewrites (loaded files still live at magma/<name>.mag
until Stage 3a moves them into magma/scripts/):
  load \"primes.mag\"                -> \"../primes.mag\"
  load \"count-cusps.mag\"           -> \"../count-cusps.mag\"
  load \"fundamental-domain.mag\"    -> \"../fundamental-domain.mag\"

make_orders.mag's \`load \"make_sequences.mag\"\` is unchanged: both files
sit in magma/make/ together. coset-table.mag's self-loads are inside
example-usage block comments and continue to work from the new dir.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-authored-by: Claude <noreply@anthropic.com>"

echo
echo "==> Stage 2 complete."
echo "    Inspect with:  git log --stat -1"
echo "    Smoke test:    cd magma/make && magma make_orders.mag   # if applicable"
echo "    Push when all stages are done:"
echo "                   git push origin \$(git branch --show-current)"
