# test-halfspace-cone-subset-integration.mag

**Purpose:** Canonical positive coverage for `subset(P1::HypPol, P2::HypPol)` via
the halfspace-cone direct path. Verifies that the `'subset'` operator on `HypPol`
is representation-stable — identical geometric regions with sign-flipped or scaled
halfspace equations give consistent subset answers — and that the results agree
with the underlying `TorCon subset` at the Lorentz-cone level.

**Runtime:** ~3s wall (two FD computations on Q(i), all halfspaces constructed live;
no DATA/ needed).

**What it covers:**

- **Presentation-invariance under sign flip** (§A): the same halfspace presented as
  `(f, +1)` and `(-f, -1)` gives the same cone, so `P_pos subset P_neg` and
  `P_neg subset P_pos` both return `true`.
- **Proper subset** (§B): exterior of larger sphere (ρ=2) is strictly contained in
  exterior of smaller sphere (ρ=1); the reverse is false. Tests `not (P_big subset P_small)`.
- **Antimonotonicity** (§C): `(P1 meet P2) subset P1` and `subset P2`, while
  `not (P1 subset (P1 meet P2))`.
- **Subset on Q(i) FD cells** (§D): `(FD[1] meet FD[2]) subset FD[1]` and `⊆ FD[2]`
  using the live Gaussian fundamental domain.
- **HypPol vs TorCon cross-check** (§E): builds two overlapping flat-halfspace regions;
  `P_E1 subset P_E2` agrees with `C(P_E1) subset C(P_E2)` at TorCon level.
- **Scaling stability** (§F): `flat_halfspace(H, f, +1)` and `flat_halfspace(H, k*f, +1)`
  for rational scalars k give the same cone, so subset is an equivalence in both directions.
- **Idempotency** (§G): `P subset P` for the first three Q(i) FD cells.

**Key invariants documented:**

1. **Representation-stability.** `subset(P1, P2)` delegates to `cone(P1) subset cone(P2)`.
   Because `cone(::HypPol)` uses the direct-coefficient path and is sign-flip invariant
   (the core of issue #288), the subset relation is independent of how the halfspace
   equations are normalized.
2. **Antimonotonicity.** `meet(P1, P2)` produces a polyhedron whose cone is the TorCon
   intersection; by the toric-cone subset definition, `C(P1 ∩ P2) ⊆ C(P1)` and
   `⊆ C(P2)`. The HypPol-level `subset` thus inherits antimonotonicity from TorCon.
3. **TorCon agreement.** The `subset` intrinsic calls `cone(::HypPol)` (which lazy-builds
   via halfspace equations) and then delegates to `TorCon subset`. Any discrepancy
   between HypPol-level and TorCon-level subset is caught here.

**Gotchas / known issues:**

- The test uses `is_full` to distinguish the "all of H" polyhedron from normal cells.
  `empty_polyhedron(H)` returns `is_full(P) = true`; `subset(P, P_full)` short-circuits
  to `true` without building a cone. The tests in §C–G always use cells with halfspaces,
  so `is_full` is never hit on the left argument.
- `(P_bub subset P_fd_cell)` is NOT tested here because the bubble is a full halfspace
  (non-pointed cone), and whether it is a subset of a cell depends on the specific cell
  geometry. Subset tests use cells from the same FD to guarantee non-trivial and
  geometrically meaningful results.
- §D uses `fundamental_domain(O)` live without DATA. For larger orders that need stored
  group data, use `test-halfspace-cone-hurwitz-fd-data.mag` instead.

**Cross-refs:**

- `magma/package-polyhedra.mag:651` — `'subset'(P1::HypPol, P2::HypPol)` (intrinsic
  under test; delegates to `cone(P1) subset cone(P2)`).
- `magma/package-polyhedra.mag:455` — `'meet'(P1::HypPol, P2::HypPol)` (used in §C–D
  to construct the left argument for subset).
- `magma/package-polyhedra.mag:1511` — `halfspace_to_cone` private helper (critical
  path for `cone(::HypPol)` on which subset depends).
- `magma/test/README-tests/test-hyppol-cone-from-halfspaces.md` — sibling artifact for
  `cone(::HypPol)` itself; covers ray-count and halfspace-vs-vertex agreement.
- `magma/test/README-tests/test-halfspace-to-cone.md` — sign-flip invariance for the
  underlying `halfspace_to_cone` helper; the upstream guarantee this test relies on.
- `magma/test/test-halfspace-cone-meet-integration.mag` — meet variant of this test
  (verifies cone of meet = TorCon meet; this file uses meet only as a constructor for
  subset inputs).
- `magma/test/test-sub-issue-B-meet.mag` — B2 tests `is_subset(P_meet, P1)` via the
  cone path on manually-built HypPol; this artifact provides the same coverage via
  FD-derived HypPol and the public `subset` operator.
