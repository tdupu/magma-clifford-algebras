# test-sub-issue-A1-caching.mag

**Purpose:** Tests Sub-issue A.1 — attribute caching on `SpcHypCliffElt`, `SetCspCliffElt`, `SpcHypCliff`, and `HypPolt` + new `cone_ray` / `toric_lattice` / `hyppolt_cone` intrinsics.

**Runtime:** 0.09s (18 assertions)

**What it covers:**
- Cache lifecycle: "not assigned before first call" → "assigned after first call" → "second call returns same value" — verified for each of the 5 cached attributes
- `toric_lattice(H :: SpcHypCliff) -> TorLat`: cached on `H`toric_lattice`; rank = d+3
- `cone_ray(pt :: SpcHypCliffElt) -> TorLatElt`: LCM-scaled integer lift; cached on `pt`cone_ray`; type is `TorLatElt` (correct input for `Cone()`)
- `cone_ray(cusp :: SetCspCliffElt) -> TorLatElt`: same for cusps; uses `toric_lattice(H)` if `hyperbolic_space` is assigned on the cusp set, else a new `ToricLattice(d+3)` as fallback
- `hyppolt_cone(P :: HypPolt) -> TorCon`: builds cone from `cone_ray` of each finite vertex; caches on `P`cone`; uses `Faces(C, dim-1)` (not `Facets`) for facet count
- Invalidation: verified correct — `HypPolt.vertices` is never mutated on an existing object post-construction (mutations only happen on `HypPol` or on newly created `HypPolt` at construction time)

**Gotchas / known issues:**
- `cone_ray(::SetCspCliffElt)` standalone fallback: when `Parent(cusp)`hyperbolic_space` is not assigned, each call creates a fresh `ToricLattice(d+3)`. Two standalone cusps may end up in different lattice instances. `Cone([c1`cone_ray, c2`cone_ray])` requires same-lattice inputs; use `hyppolt_cone` or ensure the cusp set has `hyperbolic_space` assigned.
- `Facets(C)` is NOT called here — `hyppolt_cone` uses `Faces(C, Dimension(C)-1)`. See `test-cones-poc-01-handbook.mag` §Timing note for why: `Facets` hangs on random high-dimensional cones.
- The test manually constructs a `HypPolt` via `New(HypPolt)` + attribute assignment for isolation; production code uses `polytope(pol :: HypPol)`.

**Cross-refs:**
- `magma/package-cusp.mag` (new `toric_lattice`, `cone_ray` for `SpcHypCliffElt`/`SetCspCliffElt`)
- `magma/package-polyhedra.mag` (new `hyppolt_cone`)
- `test-cones-poc-03-lorentz-rays.mag` (uses `to_tor_lat` helper, superseded by `cone_ray` from A.1)
- `test-cones-poc-06-hyppolt-to-cone.mag` (earlier `hyppolt_to_cone` helper, same semantics as `hyppolt_cone`)
