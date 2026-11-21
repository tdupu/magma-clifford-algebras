#!/bin/bash
# Stage 1 of the magma/ cleanup: move top-level test-* files into magma/test/.
#
# Run from anywhere — the script cd's to the repo root by itself.
# Idempotent-ish: if a destination already exists, the corresponding `mv` /
# `git mv` will error out and the script will stop (set -e). Re-run after
# fixing the conflict.
#
# What this does:
#   1. git mv 3 tracked .mag files into magma/test/ (renamed)
#   2. mv 8 untracked .ipynb files into magma/test/ (kept untracked)
#   3. Rewrite AttachSpec / load / import paths inside moved files
#   4. Fix stale SetLMFDBRootFolder(".") / wrong AttachSpec paths in
#      pre-existing magma/test/ files (one-time hygiene pass)
#   5. Commit only the tracked changes (notebooks stay untracked)

set -euo pipefail

REPO="/Users/tdupuy/repos/hecke"
cd "$REPO"

if [[ -f .git/index.lock ]]; then
  echo "Removing stale .git/index.lock"
  rm -f .git/index.lock
fi

echo "==> Branch: $(git branch --show-current)"
echo "==> Pulling latest..."
git pull --ff-only origin "$(git branch --show-current)" || true

#
# 1. Tracked .mag files — git mv + rename
#
echo "==> Moving tracked .mag files"
git mv magma/new-test-manin.mag magma/test/test-new-manin.mag
git mv magma/pres_test.mag      magma/test/test-pres.mag
git mv magma/test.mag           magma/test/test-foo-type.mag

#
# 2. Untracked .ipynb files — plain mv (do NOT git add per workflow rule)
#
echo "==> Moving untracked .ipynb files"
mv magma/test-manin-01.ipynb                            magma/test/test-manin-01.ipynb
mv magma/test-manin-02.ipynb                            magma/test/test-manin-02.ipynb
mv magma/test-manin-03                                  magma/test/test-manin-03.ipynb
mv magma/test-new-manin-01.ipynb                        magma/test/test-new-manin-01.ipynb
mv magma/test-new-manin-02.ipynb                        magma/test/test-new-manin-02.ipynb
mv magma/test-new-manin-03.ipynb                        magma/test/test-new-manin-03.ipynb
mv magma/test-new-manin-04.ipynb                        magma/test/test-new-manin-04.ipynb
mv magma/test-working-clifford-bianchi-dimension4.ipynb magma/test/test-working-clifford-bianchi-dimension4.ipynb

#
# 3. Path rewrites in moved files
#    macOS BSD sed needs `-i ''`. Escape the dot in the file string with `\.`.
#
echo "==> Rewriting paths in moved .mag files"
sed -i '' 's|AttachSpec("hecke\.spec")|AttachSpec("../hecke.spec")|g' magma/test/test-new-manin.mag
sed -i '' 's|load "find_torsion\.mag"|load "../find_torsion.mag"|g'   magma/test/test-new-manin.mag

sed -i '' 's|AttachSpec("hecke\.spec")|AttachSpec("../hecke.spec")|g' magma/test/test-pres.mag
sed -i '' 's|import "fundamental-domain-functions\.mag":sl2_data|import "../fundamental-domain-functions.mag":sl2_data|g' magma/test/test-pres.mag
# Note: load "primes.mag" / load "count-cusps.mag" / load "fundamental-domain.mag"
# do not appear in these two files, so no additional load rewrites needed for Stage 1.
# In Stage 3a these will move to magma/scripts/ and any then-broken loads will be fixed there.

echo "==> Rewriting paths in moved .ipynb files (JSON cell strings)"
for f in \
    magma/test/test-manin-01.ipynb \
    magma/test/test-manin-02.ipynb \
    magma/test/test-manin-03.ipynb \
    magma/test/test-new-manin-01.ipynb \
    magma/test/test-new-manin-02.ipynb \
    magma/test/test-new-manin-03.ipynb \
    magma/test/test-new-manin-04.ipynb \
    magma/test/test-working-clifford-bianchi-dimension4.ipynb; do
  if [[ -f "$f" ]]; then
    # In JSON, strings carry escaped quotes: \"hecke.spec\"
    sed -i '' 's|AttachSpec(\\"hecke\.spec\\")|AttachSpec(\\"../hecke.spec\\")|g'    "$f"
    sed -i '' 's|SetLMFDBRootFolder(\\"\.\\")|SetLMFDBRootFolder(\\"../\\")|g'        "$f"
  fi
done

#
# 4. Hygiene pass on PRE-EXISTING magma/test/ files
#    Many were copied from the top level long ago and still have
#    SetLMFDBRootFolder(".") / wrong AttachSpec / SetLMFDBRootFolder("magma/")
#    that only worked when cwd was magma/, not magma/test/.
#
echo "==> Cleaning up stale paths in pre-existing magma/test/ files"

# (a) .mag files: SetLMFDBRootFolder(".") -> SetLMFDBRootFolder("../")
STALE_DOT_MAGS=(
  experiments/test-hecke-quat-3prime.mag
  experiments/test-hecke-quat-lowind.mag
  experiments/test-hecke-quat3.mag
  experiments/test-many_cfs-03.mag
  experiments/test-many-cfs-06.mag
  experiments/test-many-cfs-07.mag
  experiments/test-wrong-aq-1-3.mag
  magma/test/test-many-cfs-05.mag
  magma/test/test-many-cfs-11-gamma0-qi.mag
  experiments/test-many-cfs-12-gamma0-hurwitz.mag
  magma/test/test-many-cfs-09.mag
  experiments/test-hecke-quat3-n5.mag
  experiments/test-many-cfs-08.mag
  experiments/test-gamma0-storage.mag
  experiments/test-hecke-quat13-lowind.mag
  magma/test/test-hecke-qi-aux.mag
  experiments/test-quat-1-3-abelianizations.mag
  experiments/test-hecke-qi-reload.mag
)
for f in "${STALE_DOT_MAGS[@]}"; do
  if [[ -f "$f" ]]; then
    sed -i '' 's|SetLMFDBRootFolder("\.")|SetLMFDBRootFolder("../")|g' "$f"
  fi
done

# (b) special cases — wrong absolute-ish paths
if [[ -f experiments/test-smith-normal-form.mag ]]; then
  sed -i '' 's|AttachSpec("magma/hecke\.spec")|AttachSpec("../hecke.spec")|g' experiments/test-smith-normal-form.mag
fi
if [[ -f experiments/snf_gamma0_test.mag ]]; then
  sed -i '' 's|SetLMFDBRootFolder("magma/")|SetLMFDBRootFolder("../")|g' experiments/snf_gamma0_test.mag
fi
if [[ -f magma/test/test-hecke01.ipynb ]]; then
  # Untracked, but worth fixing in place. JSON-escaped quotes.
  sed -i '' 's|AttachSpec(\\"hecke\.spec\\")|AttachSpec(\\"../hecke.spec\\")|g' magma/test/test-hecke01.ipynb
fi

#
# 5. Stage tracked changes ONLY (no .ipynb files per workflow rule)
#
echo "==> Staging changes"

# git mv already staged the renames. Add the in-place edits.
git add magma/test/test-new-manin.mag magma/test/test-pres.mag magma/test/test-foo-type.mag

# Add the bonus-fix .mag files (only those that exist + were modified by sed)
for f in "${STALE_DOT_MAGS[@]}" experiments/test-smith-normal-form.mag experiments/snf_gamma0_test.mag; do
  if [[ -f "$f" ]] && ! git diff --quiet -- "$f"; then
    git add "$f"
  fi
done

# Sanity check: confirm no .ipynb is staged
if git diff --cached --name-only | grep -q '\.ipynb$'; then
  echo "ERROR: an .ipynb file got staged — aborting before commit." >&2
  git diff --cached --name-only | grep '\.ipynb$' >&2
  exit 1
fi

#
# 6. Commit
#
echo "==> Committing"
git commit -m "Cleanup stage 1: move top-level test files into magma/test/

Top-level renames:
  new-test-manin.mag   -> magma/test/test-new-manin.mag
  pres_test.mag        -> magma/test/test-pres.mag
  test.mag             -> magma/test/test-foo-type.mag (was a stub)

Eight untracked .ipynb tests also moved into magma/test/ (kept untracked
per workflow rule: notebooks contain output and are not committed).

Path rewrites inside the moved files:
  AttachSpec(\"hecke.spec\")              -> \"../hecke.spec\"
  load \"find_torsion.mag\"               -> \"../find_torsion.mag\"
  import \"fundamental-domain-functions.mag\" -> \"../fundamental-domain-functions.mag\"
  SetLMFDBRootFolder(\".\")               -> \"../\"

Hygiene pass on pre-existing magma/test/ files: corrected stale
SetLMFDBRootFolder(\".\"), AttachSpec(\"magma/hecke.spec\"), and
SetLMFDBRootFolder(\"magma/\") that only worked when cwd was magma/.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-authored-by: Claude <noreply@anthropic.com>"

echo
echo "==> Stage 1 complete."
echo "    Inspect with:  git log --stat -1"
echo "    Push with:     git push origin \$(git branch --show-current)"
echo "    Or wait until all stages are done before pushing."
