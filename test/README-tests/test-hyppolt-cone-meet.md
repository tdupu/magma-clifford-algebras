# test-hyppolt-cone-meet.mag

**Purpose:** Positive coverage for cone-primary `meet(::HypPolt, ::HypPolt)` — the cone-side definition of polyhedral intersection on hyperbolic polytopes, exercised across the four reference Bianchi/Clifford orders. Folds the development tests `magma/test/test-hyppolt-meet-cone.mag` and `magma/test/test-sub-issue-B-v2-meet-fd.mag` into one README-grade artifact; the originals stay in place as research scratch.

**Runtime:** ~10s end-to-end. The dominant cost is `fundamental_domain` per order (≈0.5s Q(i), ≈2.7s Hurwitz, ≈2.1s cl(-1,-3), ≈0.4s Q(√-7)). Meet operations themselves are sub-second across all orders.

**What it covers:**

Five cases, the same four orders used by Narrative 1 (`test-hyppolt-cone-action.mag`) plus an explicit identities check that ties them together.

- **Case 1 — Q(i)** via `clifford_algebra(Q, [-1])`: rational Lorentz heights, simplest nontrivial Bianchi order.
- **Case 2 — Hurwitz Q⟨i,j,k⟩** via `clifford_algebra(3, Q)`: 4D ambient, rational heights.
- **Case 3 — cl(-1,-3)** via `clifford_algebra(Q, [-1, -3])`: the historical "Sub-issue A.5" path — FD vertices produce timelike rays whose Lorentz norms are not all squares. The cone-primary meet is intentionally guard-free here because intersection happens entirely in the toric-cone world; no `is_rational_height` check is touched.
- **Case 4 — Q(√-7)** via `clifford_algebra(Q, [-7])`: the next d=1 imaginary quadratic with class number 1 and ±1 units, parallel to Q(i) but with different ramification.
- **Case 5 — eager-cone consistency**: across all four orders, asserts that `polt1 meet polt2` has its `cone` attribute eagerly assigned and that those rays equal the rays of `hyppolt_cone(polt1) meet hyppolt_cone(polt2)`. This is the contract the cone-primary refactor was meant to enforce.

For every order, the per-case helper checks:

- `meet(::HypPolt, ::HypPolt)` returns a `HypPolt` with `cone` set and `vertices` NOT assigned (cone-only result).
- The meet cone is strictly lower-dimensional than each parent cone: `Dim(C_meet) < Dim(C_parent)`. This is the "proper shared face" property — FD adjacency forces a real codim ≥ 1 drop.
- `Rays(P_meet`cone)` equals `Rays(hyppolt_cone(polt1) meet hyppolt_cone(polt2))` as ray sets.
- `Faces(C_meet, Dimension(C_meet) - 1)` gives the codim-1 cone-faces — used in place of `Facets(C_meet)` per CLAUDE.md TorCon conventions, because `Cone()` here is built from `SeqEnum[TorLatElt]` via the Sub-issue A.1 `cone_ray` cache.
- **Idempotency**: `polt1 meet polt1` has the same ray set as `hyppolt_cone(polt1)`.
- **Chained meet**: `(polt1 meet polt2) meet polt1` works on a cone-only `HypPolt` (the first meet has no vertices), still produces a cone-only `HypPolt`, and reproduces the meet ray set.

**Invocation:**

Works from any of three working directories without modification:

```
magma magma/test/README-tests/test-hyppolt-cone-meet.mag      # from rig root
cd magma/test/README-tests && magma test-hyppolt-cone-meet.mag # from README-tests
cd magma && magma test/README-tests/test-hyppolt-cone-meet.mag # from magma/
```

The header uses `OpenTest` to probe candidate `hecke.spec` paths before `AttachSpec`, avoiding the forward-reference issue that bites `try`/`catch` blocks containing `SetLMFDBRootFolder`.

**Gotchas / known issues:**

- `meet(::HypPolt, ::HypPolt)` is the cone-primary operation: the result's `cone` attribute is the toric-cone intersection of the two parent cones, and `vertices` is intentionally not pre-populated. Code that needs explicit vertex elements must call `vertices(::HypPolt)` (which short-circuits through the cone path — see `test-vertices-cone-shortcircuit.md`). The cone-primary meet has NO `is_rational_height` guard; the historical "Sub-issue A.5" framing has been retired for this intrinsic.
- The "proper face" assertion (`Dim(C_meet) < Dim(C_parent)`) assumes `FD[1]` and `FD[2]` are adjacent in the FD adjacency graph. This holds in all four reference orders today. If a future order produces a fundamental domain whose first two cells are disjoint (or whose meet is the full ambient cone), the assertion would correctly fail — that would be a structural FD bug, not a meet bug.
- `Faces(C, Dimension(C) - 1)` is the production-safe codim-1 selector. Do NOT replace it with `Facets(C)` in tests over A.1-format cones (rays built via `cone_ray`/`TorLatElt`); `Facets(C)` is only safe when `Cone()` was constructed from `SeqEnum[SeqEnum[RngIntElt]]` — see `test-cones-poc-02-meet-and-faces.md` for the gotcha.
- Q(√-7) FD is small (#FD = 2) and fast (~0.35s). cl(-1,-3) FD also has #FD = 2 in this baseline; if cell decomposition changes, the skip path (#FD < 2) keeps the test honest rather than silently mis-passing.

**Cross-refs:**

- `magma/test/test-hyppolt-meet-cone.mag` — original development test (Q(i) only); kept as scratch, superseded by this artifact for canonical coverage.
- `magma/test/test-sub-issue-B-v2-meet-fd.mag` — original eager-cone-on-meet test (Q(i) + Hurwitz); kept as scratch, superseded by this artifact for canonical coverage.
- `magma/test/README-tests/test-vertices-cone-shortcircuit.md` — vertex reconstruction from the meet's cone short-circuit; consumes the contract this test enforces.
- `magma/test/README-tests/test-cones-poc-02-meet-and-faces.md` — toy `Cone meet Cone` semantics (2D/3D), the upstream foundation for `meet(::HypPolt, ::HypPolt)`.
- `magma/test/README-tests/test-sub-issue-A1-caching.md` — `hyppolt_cone` caching contract this test relies on.
- `magma/test/README-tests/test-41-facets-on-FD.md` — `Faces(C, Dim-1)` precedent on production FD cones for Q(i) and Hurwitz.
- `magma/README-cones.md` §`HypPolt::cone` (A.1.c) — the cached-cone attribute being exercised.
- Sibling Narrative 1: `test-hyppolt-cone-action.md` (in-flight on `polecat/he-auo`) — same four reference orders for `'*'(g::AlgMatElt, P::HypPolt)`.
