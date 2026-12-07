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
4. Name clashes with Magma built-ins (19 names). Where the meanings agree,
   use Magma's. Where they differ, keep ours under a distinct name. Known
   or suspected differences: `Norm` (Magma's is the algebra norm, ours is
   x·x̄ — callers already use `ReducedNorm`), `Star`, `GramMatrix`,
   `InnerProduct` (form conventions), `Extend`, `Name`/`AssignNames`.
   Full list: `'eq'`, `'in'`, `AssignNames`, `BaseRing`, `CloseVectors`,
   `DiagonalMatrix`, `Dimension`, `Eltseq`, `Extend`, `GramMatrix`,
   `IdentityMatrix`, `InnerProduct`, `IsCoercible`, `Matrix`, `Name`,
   `Norm`, `NumberOfNames`, `ScalarMatrix`, `Star`.
5. Element caches (`IsVec`, `IsScalar`, `InCliffordGroup`,
   `LeftUnimodularPairs`, `RightUnimodularPairs`, …): cheap ones become
   functions; expensive ones go in an associative array on the algebra.
6. Field access: `x`Elt` → `x` (62 uses), `cl`Alg` → `cl` (29 uses).
7. The three custom coercions become explicit calls: from an order element
   (`CliffOrdElt`), from a cusp (`SetCspCliffElt`), and from a smaller
   Clifford algebra into an extension (`IsExtension`).
8. Gate: the full test suite (`test/run-all.sh`) with the same pass list
   as the baseline run of 2026-12-06 (303 pass; test-23 passes alone).
