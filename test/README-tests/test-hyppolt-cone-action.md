# test-hyppolt-cone-action.mag

**Purpose:** Canonical positive-coverage test for the cone-primary group action
`'*'(g::AlgMatElt, P::HypPolt) -> HypPolt` across four Clifford-Bianchi orders,
covering Path A (vertices assigned), Path B (cone-only, Qbar fallback), S²=id
sanity, and the group homomorphism identity.

**Narrative:** Narrative 1 of the cone-first refactor README harvest
(`narrative-curation-plan-2026-06-21.md`).

**Runtime:** ~30–90 s wall clock (dominated by `fundamental_domain` live
computation for the four algebras; no DATA/ load required).

**Status:** Active — supersedes `test-hyppolt-action-cone.mag` (preserved at
its current path for historical record) and replaces the obsolete
`mre-sub-issue-A5-irrational-height.mag` (guard removed by `he-auo`).

**Author:** taylor-claude-agent, 2026-07-12 (bead he-mt7.1)

---

## Mathematical background

The PSL₂(O) action on a `HypPolt` is implemented in
`package-polyhedra.mag:'*'(g::AlgMatElt, P::HypPolt)` via two paths:

**Path A** (when `P`vertices` is assigned): iterates the UHS vertex set, applies
the Möbius action `g * v` to each finite vertex and `g * infinity` to the ideal
cusp, then lifts each result back to a Lorentz cone ray via `cone_ray(·)`. Works
for vertices at any height (rational or algebraic) since the Möbius action is
computed in UHS coordinates.

**Path B** (cone-only, no `vertices`): iterates `Rays(P`cone)` directly. For
each timelike ray r:
- If `is_rational_height(r, cl)` (i.e. `-⟨r,r⟩_Q` is a perfect rational square):
  reconstructs the UHS point via `elt(H, r)` and acts normally.
- Otherwise (Qbar fallback, added by `he-auo`): lifts the UHS point over
  `AlgebraicClosure(Q)` using `t_alg = Sqrt(Qbar ! (-nrm)) / delta`, then acts.
  Valid because FD-derived rays always satisfy `delta = r[1] - r[d+3] > 0` and
  `-⟨r,r⟩_Q` is a rational integer (degree ≤ 2 over Q).

---

## What it covers (five sections)

| Section | Algebra | FD source | Path | Assert |
|---------|---------|-----------|------|--------|
| A | Q(i) synthetic | none | A | S²·P = P; (T·S)·P = T·(S·P) |
| B | Q(i) = cl(Q,[−1]) | `fundamental_domain(O_qi)` | A (polytope) | ray count bijection, cone-only output |
| C | Hurwitz cl(3,Q) | `fundamental_domain(O_hw)` | A (polytope) | ray count bijection, cone-only output |
| D | cl(Q,[−1,−3]) | `fundamental_domain(O_m13)` | B (cone-only) | Qbar exercised (n_irr > 0), ray count |
| E | Q(√−7) = cl(Q,[−7]) | `fundamental_domain(O_7)` | B (cone-only) | mixed heights, ray count |

---

## Key assertions

- **S²=id**: `(S*S*P)`cone` == `P`cone`` as polyhedral cones (Section A).
- **Group homomorphism**: `(T*S)*P` and `T*(S*P)` produce equal cones (Section A).
- **Ray-count bijection**: `#Rays(g*P`cone) == #Rays(P`cone)` for every FD cell
  under translation T = [[1,1],[0,1]] (Sections B–E). PSL₂ isometries are
  bijections on Lorentz rays.
- **Cone-only output**: acted `HypPolt` always has `cone` set, `vertices` unset
  (the public contract regardless of which path ran).
- **Qbar exercised**: `n_irr_m13 > 0` in Section D confirms that at least one
  cl(-1,-3) FD ray triggered the Qbar fallback. Without `he-auo` this section
  would abort with `require is_rational_height` errors.

---

## No-try/catch policy

This file contains **no** `try/catch` blocks and no explicit `is_rational_height`
guards on the action path. The Qbar fallback in `'*'(g, P::HypPolt)` is
transparent; the test verifies it by counting irrational-height rays before
the action and confirming the action succeeds and preserves ray count.

Policy: `gt remember feedback/group-action-no-guards` — group actions on
hyperbolic polytopes must just work without caller-side guards or error handling.

---

## Files folded

| Source file | Status |
|-------------|--------|
| `magma/test/test-hyppolt-action-cone.mag` (#20 in plan) | Folded — Path A/B logic captured here |
| `magma/test/mre-sub-issue-A5-irrational-height.mag` (#13 in plan) | Obsolete — guard removed by `he-auo`; delete from any branch it survives on |

---

## Cross-references

- `magma/package-polyhedra.mag:'*'(g::AlgMatElt, P::HypPolt)` — production
  intrinsic under test (Path A and Path B with Qbar fallback)
- `magma/package-cusp.mag:is_rational_height` — height predicate used inside
  Path B
- `magma/package-cusp.mag:cone_ray(::SpcHypCliffElt)` — un-normalized Lorentz
  lift (Reading D fix, allows irrational t when t² ∈ Q)
- `magma/package-polyhedra.mag:cone_to_hyppolt` — builds HypPolt from TorCon;
  same Qbar fallback pattern as Path B
- `magma/package-polyhedra.mag:fundamental_domain` — live FD computation used
  in Sections B–E (no DATA/ needed)
- `magma/test/README-tests/test-hyppolt-cone-meet.mag` — companion Narrative 2
  test covering `meet(::HypPolt, ::HypPolt)` across the same four algebras
- `magma/test/README-tests/test-hyppol-cone-from-halfspaces.mag` — Narrative 3
  test covering `cone(::HypPol)` from halfspace equations (Sub-issue B v2)
- Bead `he-auo` — adds the Qbar fallback to Path B (`'*'(g, P::HypPolt)`)
- Bead `he-mt7.1` — this narrative (Narrative 1 of `he-mt7`)
