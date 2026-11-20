# test-polyhedra-A-lorentz-cusps.mag

**Purpose:** Tests `lorentz_vector(cusp :: SetCspCliffElt) -> ModTupFldElt` — null-ray lift for cusps (Sub-issue A).

**Runtime:** 0.05s (17 cases + 2 infinity sentinels)

**What it covers:**
- Null-ray formula: `r(u) = (Q(u)+1, 2*Eltseq(u), Q(u)-1)` for finite cusps; `r(∞) = (1,0,...,0,1)`
- `<r,r>_Q = 0` verified for all cusps
- ∞ sentinel: Gaussian `(1,0,0,1)`, Hurwitz `(1,0,0,0,1)`
- Three orders: Gaussian (ambient ℝ^4), Q(√-7) (ambient ℝ^4), Hurwitz (ambient ℝ^5)
- Printed rays match the step-5 FINAL values used in all downstream cone work

**Gotchas / known issues:**
- Output is `ModTupFldElt[FldRat]` (rational vector), NOT `TorLatElt`. Magma's `Cone()` does not accept this type directly — use `cone_ray(::SetCspCliffElt)` (Sub-issue A.1) for `TorLatElt` output.
- Cusp rays for integer cusps have all-integer entries (LCM=1), but `r(-1/2 + 3/2i)` has fractional entries: `(7/2, -1, 3, 3/2)`. Scale by 2 before passing to `Cone`.

**Cross-refs:**
- `magma/package-cusp.mag` (implementation)
- `test-sub-issue-A1-caching.mag` (`cone_ray` = LCM-scaled `TorLatElt` wrapper)
- `test-cones-poc-03-lorentz-rays.mag` (Gaussian cusp rays in a Cone)
- `latex/notes/hyperboloid.tex` §UHS Bijection (lift formula)
