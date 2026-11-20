# test-vertices-cone-shortcircuit.mag

**Purpose:** Tests the cone short-circuit branch in `vertices(pol::HypPol)` — when `pol`cone` is assigned, reconstruct vertices from `Rays(pol`cone)` via inverse Lorentz lift instead of the `cluster()`/`RationalPoints(Qbar)` scheme path.

**Runtime:** ~2.4s (Test C dominates; Tests A, B, D are fast)

**What it covers:**

- **Test A** — cl(Q,[-1,-3]) FD[1] via cone short-circuit: calls `cone(pol)` to force `pol`cone` assignment, then calls `vertices(pol)`. Asserts all returned elements are `SpcHypCliffElt` or `SetCspCliffElt` and count > 0.
- **Test B** — Q(i) FD[1] via cone short-circuit: same pattern for the Gaussian integer order.
- **Test C** — `meet(FD[1], FD[2])` result: calls `vertices` on the cone-assigned meet polytope. The meet of two adjacent FD cells is their shared face; may have 0 or more vertices. Tests that the cone path is exercised without error.
- **Test D** — vertex count == cone ray count for cl(Q,[-1,-3]) FD[1]: asserts `#verts_check eq #Rays(pol`cone)`, verifying the 1-to-1 correspondence between Lorentz rays (timelike→UHS, null→cusp) and returned vertices.

**Key design note:** All FD-derived cones have irrational-height timelike rays (`is_rational_height` returns false), so the short-circuit fires but immediately falls back to the scheme path. The cone path in `elt(H, r)` fires only for synthetic rational-height cones (not produced by the current FD workflow). This is by design — the short-circuit is future-proofing for Sub-issue A.5.

**Gotchas / known issues:**
- Irrational-height timelike rays (all FD rays): short-circuit detects `all_rational_height = false` and silently falls back to the scheme path. Until Sub-issue A.5 (`lorentz_matrix`) or Taylor's ray-line ∩ hyperboloid workaround lands, the cone path for FD-derived polytopes is a no-op at the `elt(H, r)` step.
- The `all_rational_height` early-exit means the cone branch is exercised only for its null-ray (cusp) handling and the rational-height check; it doesn't short-circuit the full scheme path for real FD data.
- No `.sig` file edits in the branch; intrinsic signatures are unchanged.

**Cross-refs:**
- `magma/package-polyhedra.mag` — `vertices(pol::HypPol)` cone short-circuit (new block before the scheme path)
- `magma/package-cusp.mag` — `is_rational_height(r::TorLatElt, cl::CliffAlg) -> BoolElt`
- `test-sub-issue-A1-caching.mag` — `hyppolt_cone` and `cone_ray`
- `test-322-defect-from-scratch.mag`, `demo-cone-first-refactor-01.mag` — gate tests
- `.claude/plans/sub-issue-B-cone-respec.md` — Sub-issue B architecture context
