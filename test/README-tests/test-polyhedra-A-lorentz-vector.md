# test-polyhedra-A-lorentz-vector.mag

**Purpose:** Tests `lorentz_vector(pt :: SpcHypCliffElt) -> ModTupFldElt` — unit timelike lift for finite UHS points (Sub-issue A). Includes UHS round-trip via `recover_uhs`.

**Runtime:** 0.05s (13 cases)

**What it covers:**
- Timelike lift formula: `v = ((Q+t²+1)/(2t), u_0/t, ..., u_d/t, (Q+t²-1)/(2t))` satisfying `<v,v>_Q = -1`
- Round-trip: `t = 1/(v_top - v_bot)`, `u_k = v[k+2] * t` (exact over ℚ for normalized rays)
- Three orders: Gaussian (5 cases), Q(√-7) (3 cases), Hurwitz (5 cases)
- Includes fractional `t` (e.g. `t=1/2`, `t=1/3`) and non-origin Clifford coords
- Loud error on `is_infinite(pt)` — tested via the `require` statement

**Gotchas / known issues:**
- `SpcHypCliffElt` construction: use `elt(H, [u_0,...,u_d,t])`, NOT `H ! [...]`. The `H ! [...]` coercion silently produces an empty or wrong object (bug confirmed in POC-05 debugging).
- The `recover_uhs` index: `u_r := [v[k+2]*t : k in [0..d]]` — k=0 gives `v[2]` (the scalar u_0 coordinate), not a vector coordinate. u_seq[1] is the SCALAR part u_0, u_seq[2..d+1] are the generator parts.
- For non-normalized rays (norm ≠ -1), height recovery requires `t = sqrt(-<r,r>_Q)/delta` using `RealField` — not fully rational. POC-05 and Sub-issue A.1 restrict to normalized rays.

**Cross-refs:**
- `magma/package-cusp.mag` (implementation, after `lorentz_vector(cusp)`)
- `test-cones-poc-05-ray-roundtrip.mag` (full cusp+point round-trips via Sub-issue A)
- `latex/notes/hyperboloid.tex` §UHS Bijection (inverse map derivation)
