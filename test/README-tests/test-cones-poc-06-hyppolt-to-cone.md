# test-cones-poc-06-hyppolt-to-cone.mag

**Purpose:** Tests `hyppolt_to_cone` helper (pre-A.1 version) — converting a `HypPolt` with finite UHS vertices to a Magma `TorCon` via LCM-scaled integer Lorentz rays. Documents the ideal-cusp gap.

**Runtime:** 0.09s (3 structural tests + documented gap)

**What it covers:**
- Gaussian H³ finite tetrahedron (4 UHS points): cone dim=4, #Rays=4, `Facets(C)=4`
- Gaussian H³ finite triangle (3 UHS points): dim=3, #Rays=3, Facets=3
- Hurwitz H⁴ finite 4-simplex (5 UHS points in R^5): dim=5, #Rays=5, Facets=5
- **Ideal-cusp gap documentation** (Test 4): `vertices(::HypPol)` at line 1097 misses non-infinity ideal cusps. Workaround: pass `SetCspCliffElt` directly to `lorentz_vector(::SetCspCliffElt)`. TODO: `extremal_rays(::HypPol)` in Sub-issue D.
- `Facets(C)` works here because `Cone()` receives `SeqEnum[SeqEnum[RngIntElt]]` (int-seq format), not `SeqEnum[TorLatElt]`

**Gotchas / known issues:**
- This file's `hyppolt_to_cone` helper is superseded by `hyppolt_cone(::HypPolt)` from Sub-issue A.1 (`test-sub-issue-A1-caching.mag`), which uses `cone_ray(::SpcHypCliffElt)` and caches the result. Use A.1's intrinsic in new code.
- The inline Lorentz norm check at line 72 uses a hardcoded formula for Gaussian (d=1) — not a general `lorentz_norm_sq` helper.
- `Facets` vs `Faces(C, dim-1)`: this POC confirms `Facets` works for int-seq input. Sub-issue A.1 uses `TorLatElt` input (via `cone_ray`) which requires `Faces(C, dim-1)`. Don't mix.
- Ideal cusps: the step-5 FINAL ideal tetrahedron `{∞,0,1,i}` is built in Test 4 by calling `lorentz_vector(::SetCspCliffElt)` on each cusp directly — not via `vertices(polt)`.

**Cross-refs:**
- `test-sub-issue-A1-caching.mag` (`hyppolt_cone` production intrinsic, supersedes this POC's helper)
- `test-cones-poc-05-ray-roundtrip.mag` (ray ↔ cusp round-trip)
- `magma/package-polyhedra.mag` line 1097 (`vertices(::HypPol)` — the ideal-cusp gap)
- `latex/notes/hyperboloid.tex` §Triangulation (step 6), §Dihedral Angles (step 7)
