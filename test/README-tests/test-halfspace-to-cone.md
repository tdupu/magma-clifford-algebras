# test-halfspace-to-cone.mag

**Purpose:** Canonical positive coverage for the private `halfspace_to_cone`
helper (package-polyhedra.mag:1506). Two invariants are exercised together:
direct coefficient extraction from the polynomial form of a curved halfspace,
and sign-invariance under simultaneous flip of equation and sign datum
(`(f, +1)` ≡ `(-f, -1)`). The sign-invariance lift is the substantive content
of issue #288 — without it, Möbius pullbacks that introduce a leading-
coefficient sign flip break `cone(::HypHs)` and surface as the FD-assert.

**Runtime:** ~1s wall (no `DATA/` needed; all halfspaces are constructed live).

**What it covers:**
- Sign-invariance, exterior and interior:
  - `cone(curved_halfspace(H, f, +1)) eq cone(curved_halfspace(H, -f, -1))`
  - `cone(curved_halfspace(H, f, -1)) eq cone(curved_halfspace(H, -f, +1))`
  - Exterior ≠ interior for the same sphere (sign-invariance must not collapse
    geometrically distinct halfspaces).
- Direct extraction agrees with center/radius construction:
  - Unit sphere at the origin, `curved_halfspace(cen, ρ)` vs.
    `curved_halfspace(H, eqn, +1)`.
  - Sphere at `c0 = 1+0i`, same comparison.
  - Sphere at `c0 = (1/2, 0)`, sign-flip lift.
- Closed-form formula `n = sgn·(const+λ, b₀, ..., bₐ, λ−const)`:
  - Verified for the unit sphere at the origin: `n = (0, 0, 0, 2)`, both sign-
    equivalent representations land on `Dual(Cone([(0,0,0,2)]))`.
- Möbius pullback consistency:
  - `S · (f, +1)` and `S · (-f, -1)` must produce equal cones (the sharpest
    form of the #288 regression).
  - `S^4 = I` in PSL₂ acts trivially on the cone (composition of pullbacks
    does not accumulate sign drift).
- Geometric correctness via the public constructors:
  - `bubble(H)` and `flip(bubble(H))` are opposite halfspaces; their cones
    must differ.
  - `S · bubble(H)` remains a non-trivial halfspace cone.

**Key invariants documented:**
1. **Direct extraction.** The curved branch of `halfspace_to_cone` reads the
   normal off polynomial coefficients (λ from the `t²` coefficient, `b` from
   the linear `uₖ` coefficients, `const` from the polynomial evaluated at
   zero) and applies `sgn` once. There is no center/radius round-trip in
   the lift.
2. **Sign-invariance by construction.** Because the lift is
   `n = sgn·(const+λ, b, λ−const)`, the pair `(f, +1)` and `(-f, -1)` produce
   the same `n` (every sign cancels), so the lifted `TorCon` is identical.
3. **Geometric distinctness preserved.** Sign-invariance does NOT identify
   `(f, +1)` with `(f, -1)` — those are the closed exterior and interior of
   the same sphere, and their lifted cones differ.
4. **Pullback stability.** Möbius action on a curved halfspace may rewrite
   the equation as `(g·f, sgn)` or as `(-g·f, -sgn)` depending on the leading
   coefficient. The lift must collapse the two; the test enforces this with
   `S = [[0,-1],[1,0]]` on the unit sphere at the origin.

**Why this matters (the production motivation):**

`halfspace_to_cone` is a private helper, but it sits on the critical path for
`cone(::HypPol)` (package-polyhedra.mag:1554) and `meet(::HypPol, ::HypPol)`
(the eager-cone path). Both are entered during fundamental-domain construction
and during the group action on FD cells. Before the direct-extraction fix the
curved branch went through `curved_halfspace_center_radius` to recover `c0, ρ`
and then re-derived the normal, which silently relied on the leading
coefficient of `f` being `+1`. Möbius pullbacks of the form `g * hs` produce
equations whose `Numerator` can come back with a negative leading coefficient,
and the sign of the lifted normal then flipped under the user's nose — the
FD-assert at issue #288 was the visible symptom. Direct coefficient
extraction makes the lift a pure function of `(f, sgn)` modulo the
sign-invariance identification, eliminating that whole class of bug.

**Gotchas / known issues:**
- The test does NOT exercise group action on `HypPolt` — it stays on the
  halfspace lane, which is the lane this regression manifests on. The
  irrational-height fix for `'*'(g::AlgMatElt, P::HypPolt)` (bead `he-auo`)
  is orthogonal; tests touching that path live elsewhere.
- The closed-form check in §3 hard-codes the Z⁴ lattice (Q(i), d=1). The
  formula generalises to any Clifford algebra, but only the d=1 case is
  asserted here; widening to Q(√-7) or Hurwitz would require recomputing
  `n` by hand for the chosen sphere.
- The Möbius matrix `S = [[0,-1],[1,0]]` is the natural inversion in PSL₂;
  composition tests rely on `S^4 = I` modulo the centre. If a future
  refactor changes the orientation convention of `'*'(::AlgMatElt, ::HypHs)`,
  §5 will need to be updated (the assertion still holds geometrically, but
  the intermediate cones reached by `S^k · hs` may rotate differently).

**Folds and supersedes:**
- `magma/test/test-288-halfspace-to-cone-direct.mag` — equation vs. center/
  radius construction; Möbius action consistency; `S^4 = I` sanity;
  bubble/flip non-collapse.
- `magma/test/test-288-halfspace-to-cone-sign-flip.mag` — sign-invariance
  for exterior and interior; closed-form formula verification.

Both source files were authored on the
`fix/halfspace-to-cone-direct-coefficients` branch alongside the
sign-stabilisation fix. This README-tests artifact consolidates their
coverage into one canonical positive-path test on `master`.

**Cross-refs:**
- `magma/package-polyhedra.mag:1506` — `halfspace_to_cone` (private helper
  under test).
- `magma/package-polyhedra.mag:1554` — `cone(P :: HypPol)` (caller; meets the
  per-halfspace lifts).
- `magma/package-polyhedra.mag:1575` — `hyppol_cone(P :: HypPol)` (backward-
  compatible alias).
- `magma/README-cones.md` §5 — index of cone-architecture worked examples.
- `magma/test/README-tests/test-hyppol-cone-from-halfspaces.md` — sibling
  artifact for `cone(::HypPol)`; verifies halfspace-path vs. vertex-path
  agreement on Q(i) FD cells and the Hurwitz cell.
- `magma/test/README-tests/test-cones-poc-06-hyppolt-to-cone.md` — vertex
  path on `HypPolt` (the dual lane to the halfspace lift exercised here).
- GitHub issue #288 — `halfspace_to_cone sign-invariance` (closed by this
  narrative on merge).
