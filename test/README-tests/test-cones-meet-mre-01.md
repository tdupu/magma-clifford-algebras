# test-cones-meet-mre-01.mag

**Purpose:** MRE investigating whether Magma TorCon's `meet` gives set-theoretic intersection. Diagnoses the POC-03 observation that `Dimension(C meet C2) = 4` for two Lorentz null-ray cones expected to share only a 3-face.

**Runtime:** <0.5s

**What it covers:**
- 2D `meet`: `cone([1,0],[1,1]) meet cone([0,1],[1,1])` → dim=1 (shared ray [1,1]) ✓
- 3D `meet`: two simplicial 3-cones sharing a 2-face → dim=2 ✓
- 4D `meet`: `C = cone({r_∞,r_0,r_1,r_i})` meet `C2 = cone({r_∞,r_0,r_1,r_{1+i}})` → dim=4 (NOT 3)
- Diagnosis: the point `r_i + r_1 = (4,2,2,0)` lies in BOTH cones → genuine 4D overlap
- Alt-A: which rays of C are in C2 — correctly identifies `{r_∞,r_0,r_1} ⊂ C2`, `r_i ∉ C2`
- Alt-B: shared 3-face `Cone([r_∞,r_0,r_1])` verified `subset C` and `subset C2` ✓
- Alt-C: dual-cone approach `Dual(Dual(C) meet Dual(C2))` — also gives dim=4 (confirming 4D overlap)
- `.ipynb` version at same path for Taylor's step-through (gitignored)

**Gotchas / known issues:**
- `meet` IS set-theoretic intersection for `TorCon` in 2D and 3D. The 4D Lorentz case is geometrically correct: `r_i = (2,0,2,0)` is NOT in C2, but the cone C = positive-hull(r_∞,r_0,r_1,r_i) and C2 = positive-hull(r_∞,r_0,r_1,r_{1+i}) share a 4D interior because `1·r_0 + 1·r_{1+i} = (4,2,2,0) = 1·r_1 + 1·r_i`. The cones "wrap around" each other in 4D.
- POC-03's original expectation (`meet` = shared 3-face) was **wrong**. The workaround (explicit shared-face construction) is correct for extracting the common face, but `meet` itself is behaving correctly.

**Cross-refs:**
- `test-cones-poc-03-lorentz-rays.mag` (POC-03 where the observation was first made)
- `test-cones-poc-02-meet-and-faces.mag` (2D/3D sanity checks confirming `meet` semantics)
