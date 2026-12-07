# Magma-style audit of the public API

Date: 2026-12-06. Branch `feat/magma-style-modsym`, cut from
`feat/camelcase-intrinsics` (`0e73eb1`). Written by an AI agent
(Claude Opus 5.5, Claude Code) for Taylor. This is a proposal. No names
have been changed.

Goal (Taylor, 2026-12-06): the package is for inclusion in Magma, so
every name and call should follow Magma's existing style, and the calls
should match those for classical and Bianchi modular forms.

## 1. Scope: what ships to Magma

The branch holds all of hecke's `magma/` code: 19 packages, 1060
intrinsic declarations, 713 distinct names. The Phase 1 boundary table
(`hecke:origin/feat/243-phase1-harness`, `docs/243/boundary-closure.csv`)
sorts these names:

| Destination | Names |
|---|---:|
| MOVE (ships) | 326 |
| SPLIT (Clifford overloads ship, hecke overloads stay) | 13 |
| DUP (small utility copied to both sides) | 4 |
| STAY (hecke only) | 337 |

Packages that stay in hecke: `IO`, `LMFDB`, `database`, `textfiles`,
`make`, `certify`, `legacy-stubs`. These hold the LMFDB types, the
`Load*`/`Save*`/`Write*`/`Read*` intrinsics and the dispatch tools. None
of them belongs in Magma, so they are outside this audit.

**Decision 1: modular symbols — decided 2026-12-06: they ship.** Taylor:
"Yes, ship them." This replaces the Phase 1 placement of
`package-modular-symbols.mag` in STAY. Background: in the Phase 1 table only 15 names from
`package-modular-symbols.mag` ship. Magma's classical (`ModSym`) and
Bianchi (`ModFrmBianchi`) classes are exactly the modular-symbols layer,
so for inclusion in Magma, `ModSymCliff`, its Hecke operators and the
spaces below ship too. That package currently calls
`System` once and reads LMFDB data in 3 places, so it needs those parts
split out.

**Python removed (2026-12-06).** `SOCPMax` in `package-polyhedra.mag` was
the only Python call (`System("python magma/python/optimize.py ...")`, the
deprecated SOCP path). It had no callers. Taylor: "Delete that call to
python." The intrinsic and `python/optimize.py` are deleted.

**Decision 7: caching — decided 2026-12-06: the storage layer ships,
restyled as a Magma database.** Taylor: "We definitely want to cache stuff
like magma does with certain databases. Some of these computations will be
useless if we don't. So just make it look like that as much as possible."
This replaces the Phase 1 placement of the LMFDB/IO layer in STAY. Magma's
pattern (`CremonaDatabase()`, `SmallGroupDatabase()`): a constructor
returns a database object of type `DB`; it is queried with intrinsics such
as `EllipticCurve(D, label)`, `EllipticCurves(D, N)`, `#D`,
`ConductorRange(D)`; the data files live under `GetLibraryRoot()`. The
design of the Clifford-Bianchi database (constructor, query intrinsics,
where computed results are written) is still to be proposed. The hecke-only
parts (dispatch, Postgres, LMFDB website export) stay in hecke.

## 2. Type names

Magma names a type by category first, then qualifier: `AlgClff`,
`AlgQuatOrd`, `GrpPSL2`, `SpcHyp`, `SetCsp`, `ModSym`, `ModFrmBianchi`,
`TorPol`, `ModCpx`. Elements add `Elt`.

| Current | Status | Proposal |
|---|---|---|
| `GrpPSL2Cliff[GrpPSL2CliffElt]` | fits (`GrpPSL2`) | keep |
| `SpcHypCliff[SpcHypCliffElt]` | fits (`SpcHyp`) | keep |
| `SetCspCliff[SetCspCliffElt]` | fits (`SetCsp`) | keep |
| `ModSymCliff[ModSymCliffElt]` | fits (`ModSym`, as `ModFrmBianchi`) | keep |
| `CliffOrd[CliffOrdElt]` | qualifier first | `AlgClffOrd[AlgClffOrdElt]` (as `AlgQuatOrd`) |
| `CliffAlg[CliffAlgElt]` | qualifier first; wraps Magma's `AlgClff` | **Decision 2**: use `AlgClff` itself, or name the wrapper with the `Alg` prefix |
| `Cliff2x2` | not a Magma pattern | **Decision 3**: e.g. `AlgMatClffElt` |
| `HypPol`, `HypPolt`, `PolComp`, `HypFundDom` | not Magma patterns | **Decision 4**: names in the `SpcHyp`/`TorPol` family |
| `RatChainComplex`, `RatCohQuot`, `RatCohMap` | Magma has `ModCpx` | **Decision 5**: build on `ModCpx`, or rename into its family |

Stays in hecke, no change needed for Magma: `LMFDB*` types (including
`LMFDBPSL2GrpCliffSub` → `LMFDBGrpPSL2CliffSub` if renamed anyway),
`DB0`, `NoneType`.

## 3. Intrinsic names in the shipping set

Counts are over the 339 shipping names on this branch.

| Issue | Count | Magma style | Examples |
|---|---:|---|---|
| `Get` prefix | 42 | accessors are plain nouns (`Level(M)`, `BaseRing(R)`) | `GetCusps` → `Cusps`, `GetMaximalOrders` → `MaximalOrders` |
| Alias pairs or triples with the same meaning | 12 families | one name per operation | `CliffAlgebra` / `GetCliffAlgebra` / `GetCliffordAlgebra` |
| Old, test or variant versions | 6 | not in the shipped package | `GetMaximalOrdersOld`, `FundamentalDomainInftyOld`, `GetOrderCoordinatesFast`, `Gamma0FPTest` |
| Abbreviations | 25 | full words (`Matrix`, `Vector`) | `ThetaMat`, `AdjMat`, `VecBasis`, `MatToPsl2quo` |
| Trailing digits | 4 | descriptive names | `GetLabel0`, `IsBad0`, `ConesAction2` |

The involution family (`PrimeMat`, `SigmaThetaAdjMat` and 14 more) needs
one naming scheme chosen together, not 16 separate renames.

## 4. Modular symbols: match `ModSym` and `ModFrmBianchi`

| Operation | Classical `ModSym` | Bianchi `ModFrmBianchi` | Ours now | Proposal |
|---|---|---|---|---|
| Space | `ModularSymbols(N, k, sign)` | `BianchiCuspForms(F, N)` | `ModularSymbols(PSigma, SL2O)` | keep; check argument order |
| Total rank | `Dimension(M)` | `Dimension(M)` | `Rank(MS)` | `Dimension(MS)` |
| Cuspidal part, b₁(X) | `CuspidalSubspace(M)` | the space is cuspidal | `RelativeH1(SL2O, PSigma)`, 2nd value | `CuspidalSubspace(MS)` (kernel of the boundary map) |
| Eisenstein part | `EisensteinSubspace(M)` | — | — | `EisensteinSubspace(MS)` |
| Cusps | `Cusps(M)` | `NumberOfCusps(M)` | `Cusps(MS)` | add `NumberOfCusps(MS)` |
| Hecke | `HeckeOperator(M, n)` | `HeckeOperator(M, p)` | `HeckeMatrix(MS, alpha)` | `HeckeOperator(MS, alpha)` |
| Eigen-decomposition | `NewformDecomposition(M)` | `Eigenforms(M)` | `HeckeEigenspaces(MS)` | **Decision 6** |
| New part | `NewSubspace(M)` | `NewSubspace(M)` | — | later |

`RelativeH1(SL2O, PSigma)` has no Magma counterpart, because it works
from the group without a symbols space. It keeps its name.

Then the rank formula reads like the classical one:
`Dimension(MS) = Dimension(CuspidalSubspace(MS)) + NumberOfCusps(MS) - 1`.

## 5. Already in Magma style

- Intrinsics, optional parameters and attributes are CamelCase
  (`feat/camelcase-intrinsics`).
- Names that clash with Magma builtins were already changed
  (`CliffAlgebra`, `ReducedNorm`, `ModularSymbol`, and others).

## 6. Order of work

1. Taylor decides 1–6 above.
2. Remove old, test and variant intrinsics. Collapse aliases.
3. Rename types and `Get*` accessors, expand abbreviations. Each step is
   a separate commit and runs the mapping script on every caller.
4. Add the `ModSymCliff` API in section 4, with tests that compare it
   with the existing values (`Rank`, `RelativeH1`, cusp counts).
5. Separate what ships from what stays, following the boundary table.
6. Rewrite the README tests against the final names.

## 7. Decisions recorded 2026-12-06 (Taylor)

| # | Decision |
|---|---|
| 1 | Modular symbols ship. |
| 2 | `CliffAlg`: test whether its attributes (including the per-element ones) can live on Magma's `AlgClff`, so the wrapper can be dropped. Decide after the test. **Test result (2026-12-06):** attributes declared on `AlgClff` work; they persist and are reachable as `Parent(x)`. Attributes on elements are refused ("Can only declare attributes for structures"), so the 9 `CliffAlgElt` caches (`IsVec`, `IsScalar`, `InCliffordGroup`, `LeftUnimodularPairs`, `RightUnimodularPairs`, …) must become functions or an associative array on the algebra. |
| 3 (done) | `Cliff2x2` and its 16 intrinsics deleted, with `scripts/stabilizer.mag`. |
| 3 | Delete `Cliff2x2` ("never used"); use `AlgMatElt`. |
| 4 | Hyperbolic types join the `SpcHyp` family: `SpcHypPol`, `SpcHypPolt`, `SpcHypCpx`, `SpcHypFundDom`. |
| 5 | Rebuild the cohomology package on Magma's `ModCpx`; drop `RatChainComplex`, `RatCohQuot`, `RatCohMap`. |
| 6 | Eigenspace decomposition is `Decomposition(MS, bound)`, returning subspaces; `NewformDecomposition` once `NewSubspace` exists. |
| 7 | The storage layer ships, styled as a Magma database (`DB`). Design still to be proposed. |

Known defect (Taylor, 2026-12-06): the Manin symbols still do not get
enough relations, so the Manin rank can be too large. The modular
symbols obtained from abelianizations (`RelativeH1`) are reliable.
`CuspidalSubspace`, `Dimension` and `BoundaryMap` are built on the Manin
module and inherit this defect until it is fixed.
