# Plan: drop the CliffAlg wrapper (decision 2)

Date: 2026-12-06. Taylor approved dropping the wrapper ("Yes, drop
wrapper") after the attribute test. Written by an AI agent (Claude Opus
5.5, Claude Code).

## What Magma allows (tested 2026-12-06)

- `declare attributes AlgClff: ...` works. Attributes set in a package
  intrinsic persist and are reachable from elements as `Parent(x)`.
- Attributes on elements are refused: "Can only declare attributes for
  structures".
- A package intrinsic `IsCoercible(C::AlgClff, x)` is ignored by `C ! x`
  ("Illegal coercion"). Coercion into a built-in `AlgClff` cannot be
  extended.
- Printing does not change: `Print(x::CliffAlgElt)` already printed the
  underlying `AlgClffElt`.
- A package intrinsic with the same name and signature as a built-in
  replaces the built-in for every caller (tested with `Norm` and `Name`).
  So the package must not define intrinsics on `AlgClff`/`AlgClffElt`
  whose names Magma already uses there, or it changes Magma's own
  behaviour.
- Two `CliffordAlgebra(F)` calls on the same form give incomparable
  algebras: `C1 eq C2` and `C1.2 + C2.2` fail with "Arguments have no
  covering structure", and `C1 ! C2.2` is refused. The wrapper hides this
  today by doing mixed arithmetic itself. Without it, the constructor must
  return one cached instance per (base ring, squares), stored as an
  attribute of the base ring, and arithmetic between an algebra and an
  extension of it needs an explicit embedding map.

## Steps

1. Constructors (`CliffAlgebra(...)`) return Magma's `AlgClff`, with the
   current `CliffAlg` attributes declared on `AlgClff`.
2. Replace `CliffAlg` → `AlgClff` and `CliffAlgElt` → `AlgClffElt` in
   all signatures (143 intrinsics in 8 packages).
3. Delete the intrinsics that only forward to Magma (41 arithmetic and
   comparison overloads, `'.'`, `Parent`, `Eltseq`, `Print`, `Hash`,
   `BaseRing`, `Dimension`, `IsCoercible`, `'in'`), and the
   identity-only accessors (`GetAlgebra`, `GetAlgebraElt`, `CliffElt`,
   `MagmaAlgebra`, `GetMagmaElt` on the algebra).
4. Name clashes with Magma built-ins on `AlgClff`/`AlgClffElt` (checked
   2026-12-06; 13 names). Magma already has `'eq'`, `'in'`, `BaseRing`,
   `Dimension`, `Eltseq`, `DiagonalMatrix`, `ScalarMatrix`,
   `IdentityMatrix`, `Matrix`, `Name`, `NumberOfNames`, `InnerProduct` and
   `Norm` there. Where the meanings agree, delete ours and use Magma's.
   Where they differ, keep ours under a distinct name: `Norm` (Magma's is
   the algebra norm, 4 for 1 + e1; ours is x·x̄, 2) becomes `ReducedNorm`
   at its 7 callers; `InnerProduct` (form conventions) is renamed.
   `Star`, `GramMatrix` and `Extend` have no Magma version on `AlgClff`
   and keep their names.
5. Element caches (`IsVec`, `IsScalar`, `InCliffordGroup`,
   `LeftUnimodularPairs`, `RightUnimodularPairs`, …): cheap ones become
   functions; expensive ones go in an associative array on the algebra.
6. Field access: `x`Elt` → `x` (62 uses), `cl`Alg` → `cl` (29 uses).
7. The three custom coercions become explicit calls: from an order element
   (`CliffOrdElt`), from a cusp (`SetCspCliffElt`), and from a smaller
   Clifford algebra into an extension (`IsExtension`).
8. Gate: the full test suite (`test/run-all.sh`) with the same pass list
   as the baseline run of 2026-12-06 (303 pass; test-23 passes alone).

## Progress

**Phase 1 (done 2026-12-06).** `CliffAlgebra(...)` returns Magma's
`AlgClff`, one cached instance per (base ring, squares). The cache is an
attribute `CliffordAlgebras` of the base ring (`FldRat`, `FldNum`,
`RngInt`). The package's data are attributes of the `AlgClff`. Deleted:
72 intrinsics in `package-cliff.mag` (forwarders, arithmetic and
comparison overloads, and the clashing `Name`, `NumberOfNames`,
`AssignNames`, `Norm`, `InnerProduct`, `BaseRing`, `Dimension`,
`Matrix`, `DiagonalMatrix`, `ScalarMatrix`, `IdentityMatrix`, `Hash` on
the wrapper), plus 4 converter overloads elsewhere that would now call
themselves. `C ! x` still works for order elements and cusps through
`'!'(C::AlgClff, x::CliffOrdElt)` and `'!'(C::AlgClff, x::SetCspCliffElt)`.
Behaviour changes:

- In a sequence `[C | ...]`, order elements must be coerced explicitly
  (`C!u`): Magma's sequence constructor does not call package `'!'`.
- An element of a smaller algebra enters an extension only explicitly:
  `cl_big ! Eltseq(cl_big, x)`. Implicit mixed arithmetic is gone.
- Algebras of different forms are compared with `IsIdentical`; `eq` and
  `in` raise "no covering structure".

Test suite: 305 pass, 0 fail, 1 long test skipped (baseline 303 pass;
test-23 passes now, and `test-modsym-space-interface` is new). One test
compared Hecke matrices exactly; it now allows the sign change of basis
vectors that the new element ordering produces.

**Phase 2 (to do).** Remove the transitional identity accessors
(`MagmaAlgebra`, `GetAlgebra`, `GetMagmaAlgebra`, `GetAlgebraElt`,
`GetMagmaElt` on algebra elements, `CliffElt`) and rewrite their callers;
rename the remaining `Get*` accessors with the audit.
