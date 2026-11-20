# test-cone-first-refactor-golden.mag

**Purpose:** Pin the structural outputs of the cone-first refactor (Sub-issue A.1 + the Reading D un-normalized lift) as hard asserts, across Q(i), Q(sqrt(-7)), and Hurwitz. Distilled from the demo walkthrough `test/demo-cone-first-refactor-01.mag` and the four pre-cone-refactor diff goldens in `test/golden-pre-cone-refactor/`.

**Runtime:** ~20s on first run (cold maximal-order build for Hurwitz dominates; ~3s for each Q(i) / Q(sqrt(-7)) SL2O build, ~10s for Hurwitz).

## Why this test exists

The cone-first refactor moved the geometric source of truth for `HypPolt` from the SOCP path to Magma's `TorCon`. Three concurrent changes have to keep working together for FD-cell consumers (Manin symbols, side pairing, group action) to behave:

1. **Reading D un-normalized lift in `cone_ray`.** The old `cone_ray` divided by t. Hurwitz finite vertices have t = 1/√N(c) — irrational — and the division crashed. The new formula `(Q_u + t² + 1, 2u, Q_u + t² - 1)` avoids the divide; the cone lattice ingests it without needing the height to factor.
2. **Null-ray injection for ∞ in `hyppolt_cone`.** Level-1 FD cells include the cusp at infinity. Its Lorentz ray is the canonical null direction `(1, 0, …, 0, 1)`. `hyppolt_cone` adds this ray automatically so the cone reaches the right dimension.
3. **Eager cone construction in `polytope(::HypPol)`.** The first `polytope(pol)` builds and caches the `TorCon`. The second call returns the same `TorCon` — not a fresh one — so downstream meet/facet operations are amortized.

Each FD-cell pin in this test exercises all three: building the polytope (eager cone), reading vertices (null-ray inclusion), and reading rays (un-normalized lift on the finite vertices). If any of those regresses, the **facets ↔ cone codim-1 ↔ extremal_rays** oracle fails at one of the three algebras.

## Anchor: `test/demo-cone-first-refactor-01.mag`

The demo is the human-readable narrative; this test is its golden form. Mapping:

| Demo region                          | Demo coverage                                  | What this test pins                                                                                                                   |
| ------------------------------------ | ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `cone_ray: Reading D fix`            | `Eltseq(cone_ray(pt))` on a UHS point         | `[CR]` block: `cone_ray(basepoint)` returns `[2, 0, …, 0]` with `Type = TorLatElt`, `pt`cone_ray` set after the call.                |
| `Q(i) FD + hyppolt_cone`             | `dim(C)`, `#vert`, `#facets`, `#rays` per cell | `pin_algebra("Q(i)", …)` — pins all four plus the facets-vs-cone-codim-1 oracle on both cells of the FD.                              |
| `Q(sqrt-7) FD + low-unit stress`     | Same shape, ±1 unit group                      | `pin_algebra("Q(sqrt(-7))", …)`.                                                                                                       |
| `Hurwitz FD + ∞ vertex + algebraic`  | `cone_ray` on all 5 finite vertices succeeds   | `pin_algebra("Hurwitz", …)` — the Reading D fix is the only reason this doesn't crash on the algebraic-height finite vertices.        |
| `Cache short-circuit`                | `hyppolt_cone(polt) eq hyppolt_cone(polt)`     | Inline `C eq C2` check inside `pin_algebra`'s FD loop.                                                                                |
| `Gamma0 smoke`                       | `Gamma0_fp` construction doesn't crash         | Out of scope — the group-action sanity block exercises matrix-generator behavior on UHS pts/cusps, which is the FD-side analogue.    |

## What gets pinned (per algebra)

For each of Q(i), Q(sqrt(-7)), Hurwitz, the test asserts:

- **Order label** (`get_label(O)`): the canonical LMFDB-style maximal-order label.
- **`#matrix_generators(SL2O)`**: from the goldens — Q(i): 6, Q(sqrt-7): 8, Hurwitz: 8.
- **`Ngens(fp)`** matches `#matrix_generators` (FP and matrix presentations stay in sync).
- **`#Relations(fp)`**: Q(i): 28, Q(sqrt-7): 39, Hurwitz: 46.
- **`#FD = 2`** (level-1 FD always splits into 2 cells in this codebase's convention).
- **Per cell**:
  - `Type(pol) eq HypPol`, `Type(polytope(pol)) eq HypPolt`
  - `#vertices(polt)` equals the expected ray count (Q(i)/Q(sqrt-7): 5; Hurwitz: 6)
  - Exactly **1 infinite vertex** (the ∞ cusp) and `n_rays - 1` finite UHS vertices
  - `#facets(polt)` equals the same ray count
  - `Dimension(C)`: Q(i)/Q(sqrt-7): 4; Hurwitz: 5
  - `#Rays(C)` equals the ray count
  - **Oracle**: `#Faces(C, Dim(C)-1) eq #facets(polt)` — facets ↔ codim-1 cone faces stay in sync
  - `#extremal_rays(polt) eq #Rays(C)` and every entry has `Type = TorLatElt`
  - **Cache**: `hyppolt_cone(polt) eq hyppolt_cone(polt)`
- **Group-action sanity** (uses the same SL2O so the build cost is paid once):
  - `g * (h * pt_base) eq (g*h) * pt_base` (UHS basepoint)
  - `g * (h * c0)      eq (g*h) * c0`      (finite cusp 0)
  - `g * (g^(-1) * pt_base) eq pt_base`
  - At least one matrix generator fixes ∞
- **`cone_ray` on the UHS basepoint** `(0, …, 0, 1)`:
  - Returns a `TorLatElt` of length = expected cone dim
  - Eltseq leading coord = 2 (= Q_u + t² + 1 = 0 + 1 + 1)
  - All other Eltseq coords = 0
  - `pt_base`cone_ray` is `assigned` after the call (attribute caching)

## What is NOT pinned (and why)

- **Specific extremal-ray coordinates**. `Rays(C)` is a set; the enumeration order depends on Magma's `TorCon` backend and seed. The pre-cone-refactor goldens list specific orderings — useful for diff-snapshot regression but brittle as hard asserts. The counts + oracle catch the meaningful breakage (dropped rays, wrong dimension, facets/cone-faces drifting apart).
- **Specific cusp images under matrix generators**. The matrix-generator order is a presentation choice that can shift; the action-hom and inversion checks are what actually carry mathematical content.
- **Timing**. The goldens log seconds-per-step; that's environmental.

## Gotchas / known issues

- **Reading D fix is load-bearing for Hurwitz.** Without it, the test crashes at the first Hurwitz finite vertex (`cone_ray` divides by an algebraic height `1/√N(c)`). The failure mode is `Runtime error: Type mismatch` deep inside the Lorentz lift, not a clean oracle violation — read the stack trace before diagnosing a "real" regression.
- **`SL2O` build is the runtime bottleneck.** ~3s for the imaginary-quadratic algebras, ~10s for Hurwitz on the current machine. The downstream FD + cone steps are <1s. If `DATA/sl2/<label>` is pre-generated, `clifford_bianchi_group(O)` loads from cache and total runtime drops below 1s.
- **`cone_ray` returns the raw, un-normalized lift.** Don't expect `[1, 0, …, 0]` from the basepoint; the formula gives `[2, 0, …, 0]`. Primitivization happens later, inside `Cone()`.
- **`#FD = 2` is convention-specific.** Both cells together tessellate the same hyperbolic region; the split mirrors the `include_inv` vs `inv_stable` FD-of-∞ split. A future scope change to a single-cell FD would break this assertion.
- **Both cells of the FD have `#vertices == #facets == #Rays(C)`** at level 1. This is the cone-first refactor's clean assumption — the polytope is a simplex (n+1 vertices in n+1-dimensional cone). The level-of-N case (composite level) does not satisfy this.

## Cross-refs

- `test/demo-cone-first-refactor-01.mag` — the demo this test pins
- `test/golden-pre-cone-refactor/test-golden-{Qi,Qsqrt7,Hurwitz,groupact-sanity}.mag` — the four diff-snapshot probes
- `test/golden-pre-cone-refactor/golden-{Qi,Qsqrt7,Hurwitz,groupact-sanity}.txt` — captured outputs (seeds were June 2026; numerical values reproduced here)
- `magma/test/README-tests/test-cones-poc-06-hyppolt-to-cone.md` — pre-A.1 `hyppolt_to_cone` POC (superseded by the eager `hyppolt_cone` exercised here)
- `magma/test/README-tests/test-cones-meet-mre-01.md` — TorCon meet-is-geometric MRE (the cone trust this test relies on)
- `magma/package-cusp.mag` — `cone_ray` (UHS + cusp), `lorentz_vector`, `toric_lattice`
- `magma/package-polyhedra.mag` — `hyppolt_cone`, eager `polytope(::HypPol)`, `extremal_rays`, `facets`
- `latex/notes/hyperboloid.tex` — Lorentz-model reference (lift formula, ray correspondence)
