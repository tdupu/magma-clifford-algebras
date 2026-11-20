# sl2-data-fixture-setup

**Purpose:** Documents the minimal DATA fixture needed to unblock tests that require
a pre-stored `SL_2(O)` group (Clifford-Bianchi group data). Without this fixture,
these tests exit early with `FAIL  SL2O loaded / Cannot load SL2O`.

**DATA is never git-tracked** — it lives in `magma/DATA/` which is gitignored.
This setup is a one-time workspace initialization step.

## What the fixture is

Two subdirectories of `magma/DATA/` must exist relative to the LMFDBRootFolder:

| Directory | Contents |
|-----------|----------|
| `magma/DATA/orders/2.1.m4.1.2.1.1.2.1.1` | Gaussian order (label `2.1.m4.1.2.1.1.2.1.1`) |
| `magma/DATA/orders/3.1_1.m64.1.2.1.4.2.1.1` | Hurwitz order (label `3.1_1.m64.1.2.1.4.2.1.1`) |
| `magma/DATA/sl2/2.1` | SL₂(O) data for the Gaussian algebra label `2.1` |
| `magma/DATA/sl2/3.1_1` | SL₂(O) data for the Hurwitz algebra label `3.1_1` |

Each file is a single pipe-delimited line containing the LMFDB record.

## Setup commands

Run once per new workspace (worktree, rig repo, or fresh checkout):

```bash
# Source: canonical upstream DATA checkout
SRC=/Users/tdupuy/repos/hecke/magma/DATA

# Target: the hecke rig's magma/DATA (adjust path as needed)
# e.g. for a polecat worktree: <worktree>/magma/DATA
# e.g. for the refinery rig:  ~/gt/hecke/refinery/rig/magma/DATA
DEST=<your-magma-root>/DATA

mkdir -p "$DEST/sl2"
mkdir -p "$DEST/orders"

cp "$SRC/sl2/2.1"                           "$DEST/sl2/"
cp "$SRC/sl2/3.1_1"                         "$DEST/sl2/"
cp "$SRC/orders/2.1.m4.1.2.1.1.2.1.1"      "$DEST/orders/"
cp "$SRC/orders/3.1_1.m64.1.2.1.4.2.1.1"   "$DEST/orders/"
```

Verify:

```bash
wc -c "$DEST/sl2/2.1" "$DEST/sl2/3.1_1"
wc -c "$DEST/orders/2.1.m4.1.2.1.1.2.1.1" "$DEST/orders/3.1_1.m64.1.2.1.4.2.1.1"
```

Expected sizes (bytes): `2.1` ≈ 1607, `3.1_1` ≈ 3902, Gaussian order ≈ 69, Hurwitz order ≈ 115.

## Data path resolution

Tests use `SetLMFDBRootFolder(relative_path)` where `relative_path` is relative to
the CWD when `magma` is invoked. The IO layer appends `DATA/` to get the base folder.

| Test location | `SetLMFDBRootFolder` arg | Resolved `magma/DATA/` |
|---|---|---|
| `magma/test/` | `"../"` | `<worktree>/magma/DATA/` |
| `magma/test/README-tests/` | `"../../"` | `<worktree>/magma/DATA/` |
| `magma/make/crunch/` | `"../../"` | `<worktree>/magma/DATA/` |

Always run test scripts from their documented CWD (see CLAUDE.md §Working directory rules).

## Tests unblocked by this fixture

The following tests were verified to pass (exit 0) on 2026-07-03 after materializing
the fixture into a fresh polecat worktree on the hecke rig:

| Test | Run from | Result | Wall time |
|------|----------|--------|-----------|
| `magma/test/test-canonical-coset-fix.mag` | `magma/test/` | 7/7 PASS | ~8s |
| `magma/test/README-tests/test-19-modular-symbols.mag` | `magma/test/README-tests/` | OK | ~6s |
| `magma/test/test-roundtrip-01.mag` | `magma/test/` | 4/4 round-trips PASS | ~15s |

These were previously FIXTURE-BLOCKED with the error `FAIL  SL2O loaded / Cannot load SL2O`.

## Notes

- `gamma0` data (in `magma/DATA/gamma0/`) is NOT required by these tests — `Gamma0_fp`
  computes from scratch for small index (e.g., index-3 subgroups complete in <1s).
- Only `2.1` and `3.1_1` data are needed for the currently known FIXTURE-BLOCKED tests.
  Other algebra labels (`2.2`, `2.3`, `3.1_2`, etc.) are in the upstream repo if
  additional tests need them.
- The `SRC` path above is `~/repos/hecke/` — the canonical upstream checkout on
  Taylor's machine. Adjust if your machine layout differs.
- Do NOT `git add` any file under `magma/DATA/`. That directory is in `.gitignore`.

## Cross-refs

- `he-tzpe` — the infra bead that filed and tracked this fixture setup
- `he-7odb` — brief-record for `fix/faces-dead-code-1293` (cherry-pick gated on this fixture)
- CLAUDE.md §Data Storage — canonical description of `magma/DATA/` conventions
- `magma/test/test-canonical-coset-fix.mag` — primary test unblocked by this fixture
