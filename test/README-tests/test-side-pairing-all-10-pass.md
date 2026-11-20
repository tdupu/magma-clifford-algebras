# test-side-pairing-all-10-pass.mag

**Purpose:** Gate test for fix/327 — verifies that `side_pairing(O)` via the new 3-line delegation body satisfies `g*Fp eq F` for ALL entries, including the 2 S-type (bottom-face) entries that failed silently in the old 43-line hand-rolled body.

**Runtime:** ~10–20s (dominated by `clifford_bianchi_group` cold-call inside `side_pairing`)

**What it covers:**
- `side_pairing(O)` called COLD (no prior `clifford_bianchi_group(O)` call) for two orders:
  1. `cl(Q,[-1,-3])` — the algebra where 2 S-type entries failed; 10 entries expected
  2. `clifford_algebra(2, Q)` (Gaussian integers) — 8 entries expected
- Strict assertion: `n_fail eq 0` — every entry `(g, F, Fp)` must satisfy `g * Fp eq F`
- Structural assertion: `#Keys(sp) gt 0` — map is non-empty

**Why the old body was wrong (issue #327):**

The 43-line hand-rolled body used `S := Matrix(2, 2, [R!-1, R!0, R!0, R!1])` for all bottom-face (inversion) pairings. The true inversion element maps a vertex `v` to `-bar(v)` (negated bar involution), not `S*v` for non-real Clifford elements. For orders with non-real vertices on the bottom face, `S*(-bar(v)) ≠ v`, so those 2 entries stored incorrect group elements in `O\`side_pair`.

The new body delegates entirely to `clifford_bianchi_group(O)`, which populates `O\`side_pair` via `sl2_data`. That function verifies `g*F_w eq F_v` (line 393 of `fundamental-domain-functions.mag`) before storing each entry, so correctness is guaranteed at population time.

**Design notes:**
- Cold-call design is intentional: the new body must trigger `clifford_bianchi_group(O)` internally when `O\`side_pair` is not yet assigned. The test verifies this path.
- `include_inv` parameter: confirmed dead at all call sites (3 callers in `golden-pre-cone-refactor/`, grep-verified by ash). The new body silently ignores it (the `O\`side_pair` dict from `sl2_data` is the canonical pairing).
- No baseline comparisons against stored golden output — the 3 existing callers in `golden-pre-cone-refactor/` are diagnostic-only (print counts, no assertions).

**Gotchas / known issues:**
- None at this time. The delegation approach eliminates the S-matrix hardcode entirely.

**Cross-refs:**
- `magma/package-fundamental-domain.mag` (new 3-line `side_pairing(O::CliffOrd)` body, replaces lines 2153–2205)
- `magma/scripts/fundamental-domain-functions.mag:393` (`sl2_data` side-pair population with `g*F_w eq F_v` verification)
- `magma/package-fundamental-domain.mag:164` (`inversion_inv` — the correct map: `v → -bar(v)`)
- GitHub issue #327
- `magma/test/golden-pre-cone-refactor/test-golden-Hurwitz.mag`, `test-golden-Qi.mag`, `test-golden-Qsqrt7.mag` — 3 existing callers of `side_pairing(O)`
