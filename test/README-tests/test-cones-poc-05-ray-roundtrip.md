# test-cones-poc-05-ray-roundtrip.mag

**Purpose:** Tests the inverse Lorentz lift (cone ray → Bianchi point/cusp round-trip) using Sub-issue A intrinsics. Verifies that `lorentz_vector` → inverse map recovers the original object exactly.

**Runtime:** 0.06s (22 cases)

**What it covers:**
- Forward: `lorentz_vector(::SetCspCliffElt)` for 7 Gaussian cusps `{∞,0,1,i,1+i,3+4i,-1/2+3/2i}`
- Inverse for cusps: `delta = r[1] - r[d+3]`; detect ∞ by `delta = 0`; `u_k = r[k+1]/delta`; round-trip via `cl ! padded` with zero-fill for non-vector Clifford slots
- 4 UHS point round-trips (Gaussian): `t = 1/delta`, `u_k = r[k+1]/delta` (rational when lorentz_vector output is normalized)
- Step-5 FINAL spot-checks: exact match of `r(∞)=(1,0,0,1)`, `r(0)=(1,0,0,-1)`, `r(1)=(2,2,0,0)`, `r(i)=(2,0,2,0)`
- 5 Q(√-7) and 6 Hurwitz cusp round-trips

**Gotchas / known issues:**
- **`H ! (u_seq cat [t])` is broken** for `SpcHypCliffElt` construction — use `elt(H, u_seq cat [t])`. The helper `spc_hyp_cliff_elt_from_cone_ray` was fixed in commit `b7a1947` (A.3 fix) to use `elt(H, ...)` at line 101; the helper is correct as of master.
- The `padded` construction for Hurwitz (d=2): appends `2^d - (d+1) = 1` zero for the bivector slot `k=i_1*i_2`. `cl ! [u_0, u_1, u_2, 0]` correctly places coordinates.
- Fractional cusp `r(-1/2 + 3/2i) = (7/2,-1,3,3/2)` has non-integer entries. The inverse map still works exactly over ℚ (delta=2, `u_k = r[k+1]/2`).

**Cross-refs:**
- `test-polyhedra-A-lorentz-vector.mag` (forward direction with `recover_uhs` helper)
- `test-cones-poc-06-hyppolt-to-cone.mag` (HypPolt → Cone using these rays)
- `test-sub-issue-A1-caching.mag` (`cone_ray` = LCM-scaled `TorLatElt` production form)
- `latex/notes/hyperboloid.tex` §UHS Bijection (inverse map derivation)
