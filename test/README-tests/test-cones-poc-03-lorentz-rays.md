# test-cones-poc-03-lorentz-rays.mag

**Purpose:** Verifies that Magma `Cone` primitives work correctly on Lorentz null rays for PSL₂(ℤ[i]) cusps `{∞, 0, 1, i}`. Establishes the correct TorCon API pattern for subsequent Sub-issue POCs.

**Runtime:** 0.09s

**What it covers:**
- `lorentz_vector(::SetCspCliffElt)` (Sub-issue A) produces correct null rays: `r(∞)=(1,0,0,1)`, `r(0)=(1,0,0,-1)`, `r(1)=(2,2,0,0)`, `r(i)=(2,0,2,0)`
- `<r,r>_Q = 0` verified for all null rays (Lorentz form layer-on-top using `squares(cl)`)
- `Cone` ctor from `TorLatElt` rays: dim=4, `IsSimplicial=true`, `#Rays=4`
- `Faces(C, 3)`: 4 codim-1 faces (facets), each containing 3 of the 4 cusp rays
- `subset`: every facet ⊂ C
- Shared 3-face: `F_shared = Cone([r_∞,r_0,r_1])` verified `subset C` and `subset C2`; uniqueness of r_i and r_{1+i} confirmed (`not subset` each other's cone)

**Gotchas / known issues:**
- `Cone([ModTupFldElt,...])` does NOT work — `Cone` requires `TorLatElt`. Convert via `to_tor_lat(r, ToricLattice(4))` helper (or use `cone_ray(::SetCspCliffElt)` from Sub-issue A.1).
- `IsPointed(C)` does not exist for `TorCon` — use `IsSimplicial(C)` instead.
- `Facets(C)` does NOT work for `TorLatElt`-constructed cones — use `Faces(C, Dimension(C)-1)`.
- **`meet` is correct set-theoretic intersection for `TorCon`** (verified in `test-cones-meet-mre-01.mag`). The two 4D Lorentz cones `C` and `C2` have a genuine 4D intersection (not just the 3-face), because `r_1 + r_i = (4,2,2,0)` lies in both. Use explicit shared-face construction (`Cone([r_∞,r_0,r_1])`) for the 3-face, not `C meet C2`.
- The Gram matrix entry `G(∞,1) = 2` when using raw (non-top-normalized) rays — but the `Cone` primitive is scale-invariant so this does not affect cone geometry.

**Cross-refs:**
- `test-polyhedra-A-lorentz-cusps.mag` (forward direction: cusp → null ray)
- `test-cones-poc-05-ray-roundtrip.mag` (forward + inverse maps via Sub-issue A)
- `test-cones-meet-mre-01.mag` (MRE for `meet` behavior in 2D/3D/4D)
- `test-sub-issue-A1-caching.mag` (`cone_ray` supersedes `to_tor_lat` helper used here)
- `latex/notes/hyperboloid.tex` §Hyperboloid, §UHS Bijection
