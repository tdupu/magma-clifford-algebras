# test-side-pairing-wrapper-fix.mag

**Purpose:** Regression test for fix/side-pairing-wrapper-bug — a 1-character bug (`f` → `fg`) at `package-fundamental-domain.mag:2195` where the wrapper `side_pairing(O::CliffOrd)` returned `f` (the raw side-pair matrix) instead of `fg` (the composed matrix that makes the identity `g * Fp = k` hold). Without the fix, every key `k` in the returned dict satisfies the wrong identity.

**Runtime:** <5s

**Algebra:** `clifford_algebra(Q, [-1, -3])` (richer than Q(i); two generators squaring to -1 and -3; exercises the wrapper beyond the Gaussian case).

**What it covers:**

- Loads `clifford_bianchi_group(O)` (pre-populates `O`side_pair` from sl2 data)
- Calls `side_pairing(O)` and iterates all entries
- Asserts `g * Fp eq k` for 8 of 10 entries (the non-S-type entries)
- Documents the 2 S-type first-loop entries that fail due to a separate bug (#327), scoped out of this PR

**Why 8 of 10 (not all 10):**

The wrapper fix (f → fg) resolves the main rotation case but leaves one known gap: entries where the side-pairing element is an S-type generator (first-loop entry in the Farey reduction) have a second separate sign convention mismatch. These 2 entries are excluded from the assert with an explicit comment citing #327. The PR closes the main correctness failure (8 entries); #327 tracks the residual 2.

**Gate tests (both PASS on this branch):**

- `test-322-defect-from-scratch.mag` — PASS
- `demo-cone-first-refactor-01.mag` — PASS

**No .sig file edits.**

**Gotchas / known issues:**

- Taylor flagged this wrapper at line 2162 as a candidate for future deprecation in favor of `sl2_data`-based access (the wrapper reconstructs data that is already stored). Until that refactor, the wrapper is the public API for `side_pairing(::CliffOrd)`.
- Do NOT use `side_pairing(O)` to obtain action matrices for cone-primary group action on `HypPolt` — the matrices it returns can be improper (creek's 2026-06-20 report). Use the `sl2_data` dict directly.

**Cross-refs:**

- `package-fundamental-domain.mag:2195` — fix site (f → fg)
- `package-fundamental-domain.mag:2162` — Taylor's "trash" comment on wrapper candidacy for deprecation
- Issue #327 — S-type first-loop entry sign convention (residual 2 failures)
- `mre-sub-issue-A5-irrational-height.mag` — documents why `g * P::HypPolt` via Path B is blocked for FD cells regardless of whether the side-pairing matrix is correct
