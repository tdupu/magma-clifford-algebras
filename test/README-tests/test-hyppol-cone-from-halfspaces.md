# test-hyppol-cone-from-halfspaces.mag

**Purpose:** Canonical positive coverage for Sub-issue B v2 — `cone(P :: HypPol)` builds the lazy Lorentz cone of a halfspace-defined polytope without enumerating finite vertices (no `RationalPoints` call), so it works on raw FD cells whose vertices may be ideal cusps or have irrational heights.

**Runtime:** ~1s wall (no DATA/ needed; both FDs are computed live).

**What it covers:**
- Single halfspace cones are non-pointed but full ambient dim
  - Q(i) bubble at origin: `Dim=4`, `#Rays=0`
  - Q(i) flat halfspace `u0 >= 0`: `Dim=4`, `#Rays=0`
- `meet(::HypPol, ::HypPol)` eagerly caches the resulting cone on `P_meet`cone` (no rebuild on the first `cone(P_meet)` call)
- `hyppol_cone` alias delegates to `cone(::HypPol)` and agrees on dimension
- Q(i) FD cell from halfspaces: 5 halfspaces → cone with `Dim=4`, `#Rays=5`
- Halfspace path vs vertex path agree as ray sets on Q(i) FD cells 1 and 2 (when present) — `hyppolt_cone(polytope(pol))` is the independent oracle, valid here because Q(i) FD vertices are rational cusps
- Every Q(i) FD ray satisfies the bubble halfspace `r[4] >= 0`
- Hurwitz FD cell from halfspaces: 6 halfspaces → cone with `Dim=5`, `#Rays=6` (no vertex-path comparison — irrational heights are exactly the case this intrinsic exists to handle)

**Key invariants documented:**
1. `cone(::HypPol)` returns a `TorCon` whose ambient dimension is `d + 3` for a Clifford algebra of arity `d`.
2. For a polytope cut out by `k` independent halfspaces, the resulting cone has `k` extreme rays — one per halfspace.
3. The halfspace and vertex paths agree on ray sets whenever the vertex path is defined (rational heights).
4. `meet` eagerly populates `cone` on its result; `cone(P_meet)` short-circuits to the cached value.

**Why halfspace-path matters (the production motivation):**

The vertex path `hyppolt_cone(polytope(pol))` requires `RationalPoints` on the underlying `TorPol`, which fails on FD cells whose vertices include irrational-height UHS points or non-infinity ideal cusps. `cone(P :: HypPol)` sidesteps this entirely by reading the halfspace equations directly and intersecting their `Dual(Cone([n_int]))` half-space cones. This is the route the cone-first refactor relies on for Hurwitz and the irrational-height orders.

**Gotchas / known issues:**
- The halfspace path lives in `DualLattice(L)` (where `L = toric_lattice(H)`) while `hyppolt_cone` lives in the primal `L`. They share integer coordinates, so the normalized-ray set comparison in §4 is meaningful, but a direct `C1 eq C1_verts` cone comparison would be a category mismatch. Always normalize via `Eltseq + GCD + sign`.
- Hurwitz cells include irrational-height vertices; do not call `polytope(pol_h)` on them for a cross-check. The omission is intentional, not a missing assertion.
- Single halfspace cones have `#Rays(C) = 0` because a half-space is not a pointed cone. Test §1 documents the expected shape explicitly so it does not look like a regression.
- The test asserts `#halfspaces(pol1) = 5` (Q(i)) and `= 6` (Hurwitz). If the FD construction changes its facet enumeration the counts move together with `#Rays` — adjust both at once.
- `is_full(P)` guards `cone(::HypPol)` against polytopes with zero halfspaces. This test never exercises that path because every input has at least one halfspace; the guard is covered indirectly by the syntax-check half of the folded source.

**Folds and supersedes:**
- `magma/test/test-sub-issue-B-v2-halfspace-cone.mag` — Q(i) FD ray validation + halfspace-vs-vertex comparison + Hurwitz FD cell
- `magma/test/test-sub-issue-B-v2-syntax-check.mag` — single-halfspace and `meet`-eager-cone smoke check

Both source files were authored on the `feat/sub-issue-B-respec` branch as Sub-issue B v2 was landing. This README-tests artifact consolidates their coverage into one canonical positive-path test for `master`.

**Cross-refs:**
- `magma/package-polyhedra.mag:1554` — `cone(P :: HypPol)` (lazy halfspace cone)
- `magma/package-polyhedra.mag:1575` — `hyppol_cone(P :: HypPol)` (backward-compatible alias)
- `magma/package-polyhedra.mag:1456` — `hyppolt_cone(P :: HypPolt)` (vertex-path oracle for the agreement check)
- `magma/package-polyhedra.mag` `halfspace_to_cone` private — the per-halfspace `Dual(Cone([L ! n_int]))` building block
- `magma/README-cones.md` §5 — index of cone-architecture worked examples
- `magma/test/README-tests/test-cones-poc-06-hyppolt-to-cone.md` — vertex path on `HypPolt` (the path this one complements)
- `magma/test/README-tests/test-sub-issue-A1-caching.md` — `hyppolt_cone` + `cone_ray` cache verification
- `magma/test/README-tests/mre-sub-issue-A5-irrational-height.md` — the MRE that motivated bypassing `RationalPoints`
