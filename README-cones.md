# Cone-Based Polyhedral Architecture

> *Status: post Sub-issue A + A.1 + POCs 01–06 (2026-06-17). For the background math see `latex/notes/hyperboloid.tex`.*

---

## 1. Conceptual: ray ↔ Bianchi correspondence

Every point of hyperbolic space or its boundary corresponds to a ray in a Lorentz cone:

| Bianchi type | Magma type | Ray type | Lorentz norm |
|---|---|---|---|
| Cusp (ideal boundary point) | `SetCspCliffElt` | Null ray, `⟨r,r⟩_Q = 0` | `lorentz_vector` |
| Finite UHS point | `SpcHypCliffElt` | Timelike, `⟨r,r⟩_Q = -1` | `lorentz_vector` |
| Convex polytope | `HypPolt` | Positive hull of its vertex rays | `hyppolt_cone` |

**Positive hull vs linear span.** `Cone(rays)` in Magma constructs the *positive hull* — the set of all non-negative linear combinations of the given rays. This is the correct model: a convex hyperbolic polytope P corresponds to the cone C(P) = {λr : λ ≥ 0, r corresponds to a point of P}, not a linear subspace. See §Convex Cones in `hyperboloid.tex` for the bijection proof.

**Lift formulas** (§UHS Bijection in `hyperboloid.tex`):
- Finite UHS point (u, t) with u ∈ Vec(O), t > 0:
  ```
  r = ((Q(u)+t²+1)/(2t),  u₀/t, u₁/t, ..., u_d/t,  (Q(u)+t²-1)/(2t))
  ```
  satisfies ⟨r,r⟩_Q = -1.
- Finite cusp u₀ ∈ Vec(K):
  ```
  r = (Q(u₀)+1,  2u₀,  2u₁, ..., 2u_d,  Q(u₀)-1)
  ```
  satisfies ⟨r,r⟩_Q = 0.
- Infinity cusp: `r = (1, 0, ..., 0, 1)`.

All coordinates are rational. The ambient dimension is `d+3` where `d = #squares(cl)` (number of non-scalar Clifford generators).

---

## 2. The four cached attributes (Sub-issue A.1)

Lorentz vectors and toric-lattice objects are computed once and cached on the Magma types. Never call the underlying computation twice.

### `SpcHypCliffElt::lorentz_vector` (A.1.a)

```magma
declare attributes SpcHypCliffElt: ..., lorentz_vector, cone_ray;
```

- **What's cached**: the unit timelike vector in `R^(d+3)` as a `ModTupFldElt[FldRat]`.
- **Intrinsic**: `lorentz_vector(pt :: SpcHypCliffElt) -> ModTupFldElt`
- **When populated**: first call to `lorentz_vector(pt)`.
- **Norm invariant**: `⟨v,v⟩_Q = -1` always (verified by test).

### `SetCspCliffElt::lorentz_ray` (A.1.b)

```magma
declare attributes SetCspCliffElt: ..., lorentz_ray, cone_ray;
```

- **What's cached**: the unnormalized null ray in `R^(d+3)` as a `ModTupFldElt[FldRat]`.
  Named `lorentz_ray` (not `lorentz_vector`) to distinguish: cusps are **rays** (unnormalized), UHS points are **unit vectors** (normalized to the hyperboloid).
- **Intrinsic**: `lorentz_vector(cusp :: SetCspCliffElt) -> ModTupFldElt`
  (Yes, the intrinsic name is `lorentz_vector` for both — the attribute names differ.)
- **When populated**: first call to `lorentz_vector(cusp)`.

### `SpcHypCliff::toric_lattice` (A.1, A.2)

```magma
declare attributes SpcHypCliff: ..., toric_lattice;
```

- **What's cached**: `ToricLattice(d+3)` — the ambient toric lattice for cone rays.
- **Intrinsic**: `toric_lattice(H :: SpcHypCliff) -> TorLat`
- **When populated**: first call to `toric_lattice(H)` or `cone_ray(pt)` for a point of H.

### `HypPolt::cone` (A.1.c)

```magma
declare attributes HypPolt: ..., cone;
```

- **What's cached**: the `TorCon` (Magma toric cone) spanned by the Lorentz rays of the polytope's finite vertices.
- **Intrinsic**: `hyppolt_cone(P :: HypPolt) -> TorCon`
- **When populated**: first call to `hyppolt_cone(P)`.
- **Invalidation**: `HypPolt` has no mutators after construction (vertices are set once in `polytope(pol::HypPol)`). No invalidation logic is needed.

---

## 3. Conventions

### `Cone()` input: `TorLatElt`, not int-seq

**Per Taylor's call (2026-06-17).** Build cones from `TorLatElt` elements, not `SeqEnum[SeqEnum[RngIntElt]]`.

```magma
// CORRECT
L := toric_lattice(H);          // ToricLattice(d+3)
r := cone_ray(pt);              // TorLatElt — already cached
C := Cone([r1, r2, r3, r4]);    // SeqEnum[TorLatElt]

// WRONG (POC-01/02 used this; it works but is not the production convention)
C := Cone([[4, 0, 0, 0], [6, 2, 0, 1], ...]);  // SeqEnum[SeqEnum[RngIntElt]]
```

The `cone_ray` intrinsic handles the rational→integer conversion:
```magma
intrinsic cone_ray(pt :: SpcHypCliffElt) -> TorLatElt
// Scales lorentz_vector(pt) by LCM of denominators, returns L ! [int ...].
```

### `Faces(C, dim-1)` for facets, NOT `Facets(C)`

**Per trans's POC-03 finding.** `Facets(C)` may hang or not be defined for `TorCon` objects built from `TorLatElt` input. Use `Faces(C, Dimension(C)-1)` everywhere.

```magma
// CORRECT
facets := Faces(C, Dimension(C) - 1);

// WRONG — can hang on structured R^5 cones (cusp's POC-01 finding)
facets := Facets(C);   // do not use
```

### `cone_ray(elt) -> TorLatElt`

The canonical adapter from Bianchi types to Cone input:

```magma
// For a finite UHS point:
r := cone_ray(pt :: SpcHypCliffElt) -> TorLatElt

// For a cusp:
r := cone_ray(cusp :: SetCspCliffElt) -> TorLatElt
```

Both are cached on the object's `cone_ray` attribute.

### Recovering a Bianchi point from a ray

Use `elt(H, u_seq cat [t])`, not `H ! (u_seq cat [t])`. The `!` coercion on `SpcHypCliff` silently produces an empty list in some contexts (discovered in POC-05 debugging).

```magma
// CORRECT
pt2 := elt(H, u_seq cat [t]);

// WRONG — silent failure in certain Magma versions
pt2 := H ! (u_seq cat [t]);
```

The height recovery for a **normalized** Lorentz vector (norm = -1) is rational:
```magma
delta := r[1] - r[d+3];    // = 1/t for normalized v
t     := Q!(1) / delta;    // rational; no Sqrt needed
u_seq := [r[k+1] / delta : k in [1..d+1]];
```

### Cone `meet` is geometric intersection

**Confirmed by `test-cones-meet-mre-01.mag`.** `C1 meet C2` in Magma TorCon returns the set-theoretic intersection of the two cones (as a polyhedral cone). This is the correct model for `HypPol` meet.

### Pointed cones

`TorCon` has no `IsPointed` predicate. Detect pointedness with:
```magma
Cneg := Cone([-r : r in Rays(C)]);
pointed := Dimension(C meet Cneg) eq 0;
```

---

## 4. Known gaps / gotchas

### `vertices(::HypPol):1097` misses non-∞ ideal cusps

`vertices(pol :: HypPol)` only returns finite vertices (UHS points). Ideal cusps other than ∞ are not returned. Consequence: `hyppolt_cone(P)` builds a cone from finite vertices only.

- **Sub-issues B and C** (meet, facets) handle all-finite polytopes.
- **Sub-issue D** added `extremal_rays(P :: HypPol) -> SeqEnum[TorLatElt]` (merged at `375177e`) that includes ideal cusps via the null-ray representation. This closes the gap.
- **Workaround (pre-375177e)**: for ideal polytopes, pass `SetCspCliffElt` objects directly to `cone_ray` and construct the cone manually (see §Worked examples below and test-cones-poc-06).

### `Facets()` can hang on structured R^5 cones

Cusp's POC-01 found that `Facets(C)` on certain R^5 cones (Hurwitz-ambient dimension) takes extremely long or hangs. `Faces(C, n-1)` is fast and reliable. **Do not use `Facets` anywhere in production code.**

### Standalone cusps get a fresh `ToricLattice` per call

`cone_ray(cusp :: SetCspCliffElt)` checks whether `Parent(cusp)` has an assigned `hyperbolic_space`. If not (e.g., a standalone `SetCspCliff` constructed without calling `hyperbolic_space(cl)`), it creates a fresh `ToricLattice(d+3)` for that cusp. Rays from this path and rays from `toric_lattice(H)` are in different lattice objects — `meet` between the resulting cones may behave unexpectedly.

**Avoidance (via `375177e`)**: prefer `extremal_rays(::HypPol)` over manual `cone_ray(::SetCspCliffElt)` on standalone cusps — `extremal_rays` goes through `hyppol_cone` and consumes a shared `toric_lattice(H)` end-to-end. **Workaround if you must call `cone_ray` directly**: ensure `hyperbolic_space(cl)` was assigned first (then `cone_ray` picks up `toric_lattice(H)` instead of creating a fresh one).

### Test-author gotchas

Small footguns trans hit while writing the POC test suite (`test-cones-poc-03-lorentz-rays.mag`, `test-cones-meet-mre-01.mag`). All have one-line fixes — listed here so the next author doesn't rediscover them.

**`empty_polyhedron(H)` returns "all of H", not the empty set.** The name is a misnomer: `empty_polyhedron(H)` constructs a `HypPol` with zero halfspaces, which Magma treats as the full hyperbolic space. The right predicate for "this `HypPol` is all of H" is `is_full(P)`, not `is_empty(P)`.

```magma
P := empty_polyhedron(H);
is_full(P);    // true  — P is all of H
is_empty(P);   // false — there is no Magma sense in which P is empty
```

**`lorentz_vector(pt)` returns `ModTupFldElt`, not `TorLatElt`.** Magma's `Cone()` takes `SeqEnum[TorLatElt]` (or `SeqEnum[SeqEnum[RngIntElt]]`), so passing `lorentz_vector(pt)` directly will fail with "Bad argument types". Use `cone_ray(pt)` instead — it does the LCM-scaling and lattice coercion internally:

```magma
v := lorentz_vector(pt);    // ModTupFldElt over FldRat
r := cone_ray(pt);          // TorLatElt — what Cone() wants
C := Cone([cone_ray(p) : p in pts]);

// If you really need the manual path (e.g. building a ray off a custom vector):
lcm  := LCM([Denominator(x) : x in Eltseq(v)]);
r_manual := L ! [Integers() ! (lcm * x) : x in Eltseq(v)];   // same as what cone_ray does
```

**`Determinant` on a 2×2 matrix with `CliffAlg` entries returns `AlgClffElt`, not rational.** Even when the determinant is integer-valued (e.g. an SL₂ matrix has determinant 1), the result is wrapped in the Clifford algebra. Note also that Magma's `Matrix` constructor doesn't accept the `CliffAlg` wrapper directly — extract the underlying `AlgClff` via `get_algebra(cl)` first:

```magma
cl     := clifford_algebra(Q, [-1]);
cl_mag := get_algebra(cl);
M2     := MatrixAlgebra(cl_mag, 2);
M      := M2 ! [cl_mag!1, cl_mag!0, cl_mag!0, cl_mag!1];   // identity in M_2(AlgClff)
det_cl := Determinant(M);                                   // AlgClffElt
det_q  := Rationals() ! det_cl;                             // FldRatElt — what most callers want
assert det_q eq 1;
```

---

## 5. POC test files as worked examples

Files live under `magma/test/` (paths with `README-tests/` are in `magma/test/README-tests/`). The Location column names the worktree for not-yet-merged files; `master` means the file is in-tree:

| File | Location | What it demonstrates |
|---|---|---|
| `test-cones-poc-01-handbook.mag` | `cusp-poc-01-02` | Magma TorCon basics: `Cone()`, `Rays()`, `Faces()`, `Dimension()`, `HilbertBasis()`, `Dual()`, pointed-ness test, timing at Hurwitz scale |
| `test-cones-poc-02-meet-and-faces.mag` | `cusp-poc-01-02` | `C1 meet C2`, `C1 subset C2`, degenerate meet (= {0}), structured M-matrix cone |
| `test-cones-poc-03-lorentz-rays.mag` | `trans-poc-03` | 4D PSL₂(ℤ[i]) cusp cones from `lorentz_vector` (Sub-issue A API); `Faces(C, 2)` vs `Facets(C)` comparison |
| `test-cones-meet-mre-01.mag` | `trans-poc-03` | Confirms `meet` IS geometric intersection (cell-by-cell MRE for Taylor) |
| `test-cones-poc-05-ray-roundtrip.mag` | `pink-poc-05-06` | `cone_ray` ↔ `SpcHypCliffElt`/`SetCspCliffElt` round-trips; Gaussian/Q(√-7)/Hurwitz; reverse-map recovery formulas |
| `test-cones-poc-06-hyppolt-to-cone.mag` | `pink-poc-05-06` | `HypPolt` → `TorCon` via `hyppolt_cone`; ideal-cusp gap documented; `Faces(C, n-1)` for facet count |
| `test-sub-issue-A1-caching.mag` | `pink-A1` | Attribute caching verification: `assigned` reflection, second-call idempotence, `TorLatElt` type checks |
| `README-tests/test-hyppol-cone-from-halfspaces.mag` | `master` | `cone(P :: HypPol)`: lazy halfspace-built `TorCon` for FD cells (no `RationalPoints` call); halfspace path vs vertex path agreement on Q(i); Hurwitz cell (irrational heights) via halfspaces alone; `meet`-eager cone cache + `hyppol_cone` alias |
| `README-tests/test-halfspace-to-cone.mag` | `master` | `halfspace_to_cone` (private helper for `cone(::HypHs)`): sign-invariance `cone(f,+1) = cone(-f,-1)` (#288); direct coefficient extraction `n = sgn·(const+λ, b, λ−const)` agrees with center/radius construction; Möbius pullback consistency under `S = [[0,-1],[1,0]]` including `S^4 = I` |
| `README-tests/test-hyppolt-cone-meet.mag` | `master` | Cone-primary `meet(::HypPolt, ::HypPolt)` across Q(i), Hurwitz, cl(-1,-3), Q(√-7): eager `cone` on meet, no `vertices`; meet cone ⊂ each parent; idempotency; chained meets on cone-only `HypPolt` |
| `README-tests/test-cone-first-refactor-golden.mag` | `master` | Structural pins of the cone-first refactor across Q(i), Q(√-7), Hurwitz: FD shape, `hyppolt_cone` dims/rays, facets ↔ `Faces(C, dim-1)` ↔ `extremal_rays` oracle, cache invariance, group-action sanity |
| `README-tests/test-41-facets-on-FD.mag` | `master` | Cone-first `facets(::HypPolt)` on production FDs (Q(i) + Hurwitz) — the algebraic-height path that crashed pre-Reading-D |
| `README-tests/test-45-lorentz-cones.mag` | `master` | `README.md §Lorentz Cones` examples verbatim: `cone(::HypPol)`, `meet`/`subset`/`is_empty` (#109), `extremal_rays`, cone-first `facets` (#118, #153) |

---

## 6. Where to look in `hyperboloid.tex`

`latex/notes/hyperboloid.tex` is the mathematical companion to this architecture. Relevant sections:

| Need | Section in hyperboloid.tex |
|---|---|
| UHS ↔ hyperboloid lift formula | §UHS Bijection |
| Lorentz form convention (weighted, timelike-negative) | §Hyperboloid (§1 Convention) |
| Null rays for cusps | §UHS Bijection and Cusps |
| Cone bijection (polyhedral) | §Convex Cones |
| Simplex ↔ simplicial cone | §Simplices |
| Triangulation from Lorentz centroid | §Triangulation |
| Dihedral angles from Gram cofactors | §Dihedral Angles |
| Volume: Schläfli + Milnor-Lobachevsky | §Volume |

---

## Quick reference: from a cusp to a cone

```magma
AttachSpec("hecke.spec");
SetVerbose("Clifford", 0);

cl  := clifford_algebra(Q, [-1]);   // Gaussian: one generator i
H   := hyperbolic_space(cl);
C_  := cusps(cl);
i_g := get_I(cl)[1];               // generator i

// 1. Get a cusp
c := cusp(C_, cl!1 + i_g);   // the cusp 1+i ∈ Vec(Z[i])

// 2. Its Lorentz null ray (cached FldRat vector)
v := lorentz_vector(c);       // [3, 2, 2, 1]  (= (Q(1+i)+1, 2, 2, Q(1+i)-1))

// 3. Its TorLatElt cone ray (integer-scaled, cached)
r := cone_ray(c);             // L![3, 2, 2, 1]  (integers, same here since no denominators)

// 4. Build a cone from {∞, 0, 1, i} null rays
ideal_cusps := [infinity(C_), cusp(C_, cl!0), cusp(C_, cl!1), cusp(C_, i_g)];
ideal_cone := Cone([cone_ray(c) : c in ideal_cusps]);
printf "dim=%o, #rays=%o, #facets=%o\n",
    Dimension(ideal_cone), #Rays(ideal_cone), #Faces(ideal_cone, 3);
// → dim=4, #rays=4, #facets=4  (step-7 dihedral angles come from the Gram cofactor matrix)

// Quick simpliciality check: a Magma TorCon is simplicial iff #rays = dim.
IsSimplicial(ideal_cone);     // true  — regular ideal tetrahedron
```
