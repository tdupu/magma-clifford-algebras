# test-cones-poc-02-meet-and-faces.mag

**Purpose:** Tests `Cone` meet, subset, and face extraction on toy 2D/3D cones.

**Runtime:** <1s (all structured cones)

**What it covers:**
- Proper non-trivial meet in R^3: `Ca meet Cb` gives shared 3D sub-cone with 3 rays
- Degenerate meet = {0}: positive orthant meet negative orthant → dim=0, no rays
- `subset`: `Cmeet subset Ca` (true), `Ca subset Cb` (false), `Cb subset Ca` (true when rays of Cb are in Ca)
- `Faces(C, n)` for codim-1 faces: the canonical production alternative to `Facets(C)`
- M-matrix structured cone (analogy to Gram matrix of a simplex): verifies that `meet` and `Faces` work on geometry-motivated rays

**Gotchas / known issues:**
- `meet` IS set-theoretic intersection for `TorCon` (confirmed in 2D, 3D, and the MRE). For 4D Lorentz cones, the two cones for `{∞,0,1,i}` and `{∞,0,1,1+i}` genuinely share a 4D interior — see `test-cones-meet-mre-01.mag`.
- `Facets(C)` works when `Cone()` is constructed from `SeqEnum[SeqEnum[RngIntElt]]` (this POC's format). It does NOT work when `Cone()` is constructed from `SeqEnum[TorLatElt]` (Sub-issue A.1 format). Always prefer `Faces(C, Dimension(C)-1)` for forward-compatibility.
- This POC uses `SeqEnum[SeqEnum[RngIntElt]]` as input format. Sub-issue A.1 uses `SeqEnum[TorLatElt]`. Both produce `TorCon` but with different intrinsic availability.

**Cross-refs:**
- `test-cones-poc-01-handbook.mag` (basic Cone API: Rays, Dimension, Facets, Dual)
- `test-cones-meet-mre-01.mag` (MRE verifying `meet` semantics in 2D/3D/4D)
- `test-cones-poc-03-lorentz-rays.mag` (same primitives on Lorentz null rays)
