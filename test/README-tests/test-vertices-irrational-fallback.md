# test-vertices-irrational-fallback.mag

**Purpose:** Gate test for the Qbar fallback in `cone_to_hyppolt` — verifies that `polt`vertices`` is always assigned after the fix, including for irrational-height timelike rays where `is_rational_height` returns false.

**Runtime:** ~20s (Sub-test B dominates: `fundamental_domain_infty` + 2 FD cone reconstructions)

**What it covers:**

- **Sub-test A** — synthetic irrational-height cone for cl(Q,[-1,-3]):
  - Ray `[2,1,0,0,0]` has nrm = -3; `is_rational_height` returns false (sqrt(3) not rational)
  - Ray `[1,0,0,0,1]` is null (cusp at ∞)
  - After fix: `vertices` is assigned; cone yields 1 finite vertex + 1 infinite vertex
  - Finite vertex height > 0 confirmed via `real_algebraic_point`

- **Sub-test B** — FD cone sweep for cl(Q,[-1,-3]):
  - `fundamental_domain_infty(O)` produces 2 FD pieces
  - Each piece: `polyhedron(H, FD[i]) meet bub` → `cone(pol)` → `cone_to_hyppolt(C, H)`
  - Asserts `vertices` assigned for ALL cones (pre-fix: fails on any cone with an irrational ray)
  - Asserts #finite vertices = #timelike rays (1-to-1 inverse Lorentz lift)
  - Found 10 irrational-height rays total across the 2 FD cones; all reconstructed via Qbar

**Degree bound (why degree ≤ 2 suffices):**

For TorLatElt rays with integer Eltseq — which is the only input to `cone_to_hyppolt` in the FD workflow — the Lorentz norm `nrm = ⟨r,r⟩_Q` is always a rational integer (integer-coefficient form, integer eltseq). The irrational height is `t = sqrt(-nrm) / delta` where `delta = r[1] - r[d+3]` is a positive integer. The minimal polynomial of `t` over Q is `delta^2 x^2 + nrm`, which is at most quadratic. The `real_algebraic_point` degree-2 branch at `package-cusp.mag:733` handles this exactly.

The u-coordinates `u_k = r[k+1]/delta` are always rational (integer-over-integer), so only `t` needs to live in Qbar.

**Deps:** No `DATA/` directory required. All computation is from scratch.

**Gotchas / known issues:**

- Pre-fix behavior: `all_rational := false` left `polt`vertices`` unassigned — any caller of `vertices(polt)` on a cone with an irrational ray would hit "Attribute not assigned" at runtime.
- `delta > 0` is an implicit precondition of the inverse lift: the convention that Lorentz rays point into the future cone guarantees `r[1] > r[d+3]`, hence `delta > 0`. A future hardening pass could add an explicit `assert delta gt 0;` guard (noted by cusp in the code review of `1ad553b`).
- Qbar arithmetic overhead: `AlgebraicClosure(Q)` is called once inside the `else` branch per irrational ray. For FD cones (all degree ≤ 2), Magma's Qbar is fast (<1ms per ray at cl(Q,[-1,-3]) scale). High-dimensional cones with many irrational rays may be slower.

**Relation to test-vertices-cone-shortcircuit.mag:**

The shortcircuit branch in `vertices(pol::HypPol)` calls `cone_to_hyppolt` and reads `polt`vertices`. Pre-fix, `vertices` was never assigned for FD cones (all have irrational rays), so the shortcircuit silently fell back to the scheme path. Post-fix, `cone_to_hyppolt` always populates `vertices`, allowing the shortcircuit to serve real FD data via the cone path. See `test-vertices-cone-shortcircuit.md` §Gotchas for the pre-fix behavior this unblocks.

**Cross-refs:**
- `magma/package-polyhedra.mag` (`cone_to_hyppolt` — the `else` branch at the `is_rational_height` check; `polt`vertices` now always set)
- `magma/package-cusp.mag:1397` (`is_rational_height(r::TorLatElt, cl::CliffAlg) -> BoolElt`)
- `magma/package-cusp.mag:733` (`real_algebraic_point` degree-2 branch via NumberField + positive embedding)
- `magma/package-cusp.mag:745` (`elt(H, eltseq::SeqEnum[RngElt])` — the overload accepting Qbar elements)
- `feat/vertices-irrational-height-fallback` @ `1ad553b`
- `test-vertices-cone-shortcircuit.md` (the shortcircuit gap this fix closes)
- `test-322-defect-from-scratch.mag` (regression coverage; pre-existing Test 2 behavior unchanged)
