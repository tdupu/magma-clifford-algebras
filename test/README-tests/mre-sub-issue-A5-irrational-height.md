# mre-sub-issue-A5-irrational-height.mag

**Purpose:** MRE documenting the Sub-issue A.5 blocker — `'*'(g::AlgMatElt, P::HypPolt)` Path B fires `require is_rational_height(r, cl)` on FD-derived cone rays whose Lorentz norm is not a perfect square.

**Runtime:** <5s wall (≈1.14s; no DATA/ needed — FD for cl(Q,[-1,-3]) is computed live)

**Status:** RESOLVED (bead he-auo). The `require is_rational_height(r, cl)` guard in `'*'(g, P::HypPolt)` Path B has been removed; irrational-height timelike rays are now lifted over Qbar using the same fallback pattern as `cone_to_hyppolt`. Path B coverage of FD-derived cones now lives in `test-hyppolt-action-cone.mag` (Test G synthetic, Test H FD-sweep on cl(Q,[-1,-3])). The MRE file (`mre-sub-issue-A5-irrational-height.mag` on branch `mre/sub-issue-A5-irrational-height`) is obsolete and should be deleted from any branch it survives on — the guard it asserts is no longer present.

**Author:** creek (02d6b99a), 2026-06-20

**What it covers:**
- Builds `cl(Q, [-1,-3])` (d=2, ambient ℝ^5 Lorentz space)
- Computes `fundamental_domain(O)` fresh; uses `cone(FD[1])` + `cone_to_hyppolt` to get a cone-only `HypPolt` (no `vertices` assigned → forces Path B)
- Uses a **trusted matrix** `g = [[1,1],[0,1]]` (translation by 1; avoids `side_pairing(O)` which returns improper matrices for this algebra — see `fundamental-domain-functions.mag:2163` Taylor's "trash" comment)
- Per-ray analysis: iterates `Rays(P`cone)`, printing norm + guard prediction for each ray
- Ray 1 (`[1,0,0,0,0]`, nrm=-1): `-nrm=1`, `IsSquare(1)=true` → **passes** Path B's guard
- Ray 3 (`[2,1,0,0,0]`, nrm=-3): `-nrm=3`, `IsSquare(3)=false` (√3 irrational) → **fires** `is_rational_height` guard
- Other irrational-norm rays: `[6,*,3,±1,0]` and `[6,±3,3,±1,0]` with -nrm ∈ {15, 24} — all non-square
- `try/catch` around `g * P1_polt`: captures the `require` error, sets `guard_fired := true`
- `assert guard_fired` at line 102 — the MRE passes by asserting the error fires

**Key assertion (line 102):**
```magma
assert guard_fired;
// INVERT after A.5: change to `assert not guard_fired;` + assert correct cone
```

**What this documents:**
The cone-primary group action `'*(g::AlgMatElt, P::HypPolt)'` at `package-polyhedra.mag:1752` has:
- **Path A** (when `P`vertices` is assigned): acts vertex-wise via `cone_ray(g * v)` — not blocked by this issue
- **Path B** (cone-only, typical for FD-derived HypPolt): iterates `Rays(P`cone)`, and for each timelike ray r calls `require is_rational_height(r, cl)` — requires `-⟨r,r⟩_Q` to be a perfect rational square

For FD-derived polytopes, `cone_ray` uses the un-normalized Lorentz lift `v = (Q_u+t²+1, 2u, Q_u+t²-1)` (Reading D fix) which produces integer-coordinate TorLatElt vectors. However, the Lorentz norm of the resulting ray is NOT necessarily a perfect square (e.g., norm -3 for ray [2,1,0,0,0]), so `is_rational_height` returns false even though the coordinates are integers.

**Why side_pairing is not used:**
`side_pairing(O)` for this algebra returns wrong g matrices for some entries (e.g., `diag(-1,1)` is improper — Taylor's "trash" comment at `fundamental-domain-functions.mag:2163`; fixed by `fix/side-pairing-wrapper-bug` / issue #327). Using `side_pairing(O)` in the MRE would conflate the A.5 guard failure with the side_pairing wrapper bug, making it impossible to isolate the A.5 guard cleanly. The trusted translation `[[1,1],[0,1]]` avoids this conflation entirely.

**Path to fix (Sub-issue A.5):**
The lorentz_matrix intrinsic `SL₂(O) → O(1,n+1)` would let Path B act on cone rays directly via matrix multiplication, bypassing `elt(H, r)` reconstruction entirely. Until then, Path B is blocked on FD-derived polytopes.

**Gotchas / known issues:**
- The MRE uses `cl(Q,[-1,-3])` — a dimension-3 Clifford algebra (2 generators). The same blocker affects Q(i) (cl(Q,[-1])) and Hurwitz (cl(3,Q)) FD cells but is documented here for the algebra where it was first precisely measured.
- `cone_to_hyppolt` is required to strip `vertices` from the FD polytope; calling `polytope(pol :: HypPol)` also constructs a cone-only HypPolt if `polytope()` populates `P`cone` without `P`vertices`. Check which path your caller uses.
- Ray numbering in the per-ray printout may shift if `Rays(P`cone)` reorders on different hardware; the norm values (-1, -3, etc.) are invariant.

**Cross-refs:**
- `magma/package-polyhedra.mag:1752` — `'*'(g::AlgMatElt, P::HypPolt)` Path B guard (`require is_rational_height`)
- `magma/package-cusp.mag:1397` — `is_rational_height(r :: TorLatElt, cl :: CliffAlg)` definition
- `magma/package-cusp.mag:1285` — `cone_ray(::SpcHypCliffElt)` — the un-normalized lift (Reading D fix)
- `mre/sub-issue-A5-irrational-height @ 944da4a` — branch carrying this file
- `.claude/plans/reading-e-non-bianchi-cone-ray.md` — background on the rational-height assumption
- `test-hyppolt-action-cone.mag` — positive tests for Path A + Path B on synthetic rational-height rays
- `demo-cone-first-refactor-01.mag:118` — "cone_ray on finite Hurwitz vertices: t = 1/sqrt(N(c)) — irrational height" (the prior claim that tested coordinate integrality only, NOT is_rational_height)
- `mre-sub-issue-A5-irrational-height.mag:AFFECTED_ITEMS` — note that Q(i) (`cl(Q,[-1])`) and Hurwitz (`cl(3,Q)`) are also affected per trans's report; this file documents cl(Q,[-1,-3]) only because that's where the issue was first precisely measured
- `fix/side-pairing-wrapper-bug @ 75f59b9` — the side_pairing wrapper fix that was filed separately (#327) to avoid conflating bugs in this MRE
