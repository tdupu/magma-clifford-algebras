# test-cones-poc-01-handbook.mag

**Purpose:** Reproduces 2–3 Magma TorCon handbook examples to establish baseline behavior. Determines the correct `Cone()` input format and the `Facets()` hang risk.

**Runtime:** <1s for structured rays; NOT RUN with random R^5 rays (hangs).

**What it covers:**
- `Cone([[int,int,...], ...])` — canonical input format (`SeqEnum[SeqEnum[RngIntElt]]`). This format also supports `Facets()` directly.
- Positive orthant in R^3: dim=3, 3 rays, 3 facets, self-dual
- Wedge in R^2: dim=2, 2 rays
- Cone over a quadrilateral in R^3: 4 rays, non-simplicial
- Redundant ray removal: `Cone([[1,0,0],[0,1,0],[0,0,1],[1,1,1]])` → 3 rays (interior [1,1,1] dropped)
- `HilbertBasis`, `Dual`, `Rays`, `Dimension`, `Facets`
- Hurwitz-scale timing: 8 structured rays in R^5 — `Cone` ctor, `Facets`, `Rays`, `Dimension`, pointedness

**Gotchas / known issues:**
- **`Facets()` hangs on random R^5 cones.** Convex hull in high dimension has exponential worst case. Always use structured (geometry-motivated) rays, not random rays. For production code, prefer `Faces(C, Dimension(C)-1)` which is equivalent but avoids this issue.
- **`IsPointed` does not exist on `TorCon`.** Use `Dimension(C meet -C) = 0` instead. Equivalently: `IsSimplicial(C)` checks that `#Rays = Dimension`, which implies pointedness for simplicial cones.
- `Cone()` with `TorLatElt` input (Sub-issue A.1 convention) does NOT support `Facets()` — only `Faces(C, dim-1)`. The int-seq format (`SeqEnum[SeqEnum[RngIntElt]]`) supports both.

**Cross-refs:**
- Magma handbook: <https://magma.maths.usyd.edu.au/magma/handbook/text/1871>
- `test-cones-poc-02-meet-and-faces.mag` (meet, faces, subset on toy examples)
- `test-cones-poc-03-lorentz-rays.mag` (Lorentz null rays in a Cone)
- `test-cones-meet-mre-01.mag` (MRE: `meet` is set-theoretic intersection; 4D Lorentz cones genuinely overlap)
