# test-45-lorentz-cones.mag

**Purpose:** README coverage for `README.md §Lorentz Cones: meet, subset, and emptiness` — the section's code examples verbatim, as hard asserts. This is the numbered section-mirror test; the deep-coverage artifacts are the un-numbered `test-*cone*.mag` files alongside (see Cross-refs).

**Runtime:** ~2s wall (no `DATA/` needed; the Q(i) FD is computed live, ~0.6s; `facets(polt)` ~0.5s).

**What it covers:**
- `cone(P :: HypPol)` on a Q(i) FD cell: `Dim=4`, `#Rays=5`, built from the 5 halfspace equations
- Cache + alias: second `cone(pol1)` call returns the identical `TorCon`; `hyppol_cone` agrees
- `meet(::HypPol, ::HypPol)` on the two FD cells: 7 halfspaces, eager cone with `Dim=3`, `#Rays=3` (the shared wall)
- `'subset'` via Lorentz-cone containment (#109): wall ⊆ each parent, parents ⊄ each other, parent ⊄ wall
- `is_empty` on the wall: false (a nonempty face — its cone has timelike rays)
- `extremal_rays(pol1)`: exactly `{(1,0,0,0), (1,0,0,1), (2,0,1,0), (2,1,0,0), (2,1,1,0)}` as `TorLatElt`s, including the null ray `(1,0,0,1)` of the cusp at infinity
- `facets(polytope(pol1))` cone-first (#118, #153): 5 facets, one per extremal ray

**Gotchas:**
- `facets` at the `HypPol` level (`facets(pol1)`) uses the schematic `faces(pol, dimension(pol)-1)` path and returns a different count (1 — the shared wall) than `facets(polt)` on the polytope (5). The README section deliberately shows only the polytope-level call, which matches the cone oracle.
- The pinned halfspace/ray counts (5 per cell, meet = 7) move together with the FD construction; if facet enumeration of the Q(i) FD changes, adjust all pins at once (same caveat as `test-hyppol-cone-from-halfspaces.md`).

**Cross-refs:**
- `README.md §Lorentz Cones: meet, subset, and emptiness` — the section this file mirrors
- `magma/README-cones.md` §5 — index of cone-architecture worked examples
- `test-hyppol-cone-from-halfspaces.mag` — halfspace-path construction in depth (Hurwitz irrational heights)
- `test-halfspace-to-cone.mag` — per-halfspace lift invariants, sign-invariance (#288)
- `test-hyppolt-cone-meet.mag` — cone-primary `meet` at the `HypPolt` level, four orders
- `test-cone-first-refactor-golden.mag` — structural pins across Q(i), Q(√-7), Hurwitz
- `test-41-facets-on-FD.mag` — production-FD facets, algebraic-height vertices
