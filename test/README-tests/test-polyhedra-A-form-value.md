# test-polyhedra-A-form-value.mag

**Purpose:** Tests `LorentzFormValue(u :: CliffOrdElt) -> FldRatElt` (Sub-issue A, merged 5180d53).

**Runtime:** 0.07s (16 cases)

**What it covers:**
- `LorentzFormValue` computes the weighted quadratic form `Q(u) = u_0^2 + a_1*u_1^2 + ... + a_d*u_d^2` from `CliffOrdElt` using `VectorCoordinates()` + `Squares()` (NOT `nm·bar`, which fails on sums)
- Three orders: Gaussian `Z[i]` (a_1=1), `Z[sqrt(-7)]` (a_1=7), Hurwitz (a_1=a_2=1)
- Spot-checks: `Q(0)=0`, `Q(1)=1`, `Q(i)=1`, `Q(1+i)=2`, `Q(3+4i)=25` (Gaussian); `Q(sqrt(-7))=7` (Bianchi)

**Gotchas / known issues:**
- Input type is `CliffOrdElt`, not `CliffAlgElt`. If you coerce via `cl ! u` first, then `VectorCoordinates(cl ! u)` gives the correct Eltseq.
- `VectorCoordinates(v)` on a `CliffAlgElt` includes the scalar part `u_0` as `Eltseq[1]`. If `VectorCoordinates` only returns the degree-1 part, `Q_u` would silently drop `u_0^2`. The test cases with nonzero scalar parts (e.g. `3+4i`) catch this failure mode.

**Cross-refs:**
- `magma/package-cliff.mag` (implementation, near line 914)
- `latex/notes/hyperboloid.tex` §Lorentz Lift (formula derivation)
- `test-polyhedra-A-lorentz-cusps.mag`, `test-polyhedra-A-lorentz-vector.mag` (downstream)
