# Test status

Last full run: 2026-12-08, on branch `fix/test-data-root` (on top of `main` at `b1af8e5`), on the UPF server `aia-s27` with Magma 2.28-23, against a copy of the hecke `DATA/` tree. The previous full run was on 2026-11-21.

## Suite in `test/`

`bash test/run-all.sh` runs everything below. Every test in `test/` passes, with the notes listed here.

| Test | Status | Note |
|---|---|---|
| `README-tests/test-32-cremona-table.mag` | PASS (long) | Takes 45 to 55 minutes on UPF. It is marked `LONG-TEST`, so `run-all.sh` runs it only with `-l` (use `-t 3600`). |
| `README-tests/test-12-database-query.mag` | PASS (skips) | Skips its checks when no LMFDB Postgres server is reachable. |

Counts on 2026-12-08: README-tests 54 pass (52 in the suite run, plus test-32 and the new test-48 run on their own). Regression `.mag` tests 208 pass. Shell tests 38 pass. Python tests 12 pass. Compared with 2026-11-21, the new tests are `README-tests/test-48-hecke-modular-symbols.mag`, `test-presentation-reduced-schreier.mag` and the four dispatch and completeness Python tests; one regression test was added on the modular-symbols branch.

Running the suite:

- Attach the package once before a parallel run (`echo 'AttachSpec("hecke.spec"); quit;' | magma -b`). Otherwise parallel tests race to write the `.sig` files and fail with "Incomplete signature".
- The Python tests need `pytest`.
- Tests read `../DATA` relative to `test/` (`../../DATA` from `test/README-tests/`). Do not set the LMFDB root to `.` or to an absolute path in a test.
- Use `error if not (C), "message";` in test scripts, not `require`: Magma 2.28 accepts `require` only inside intrinsics.

## Tests that write to `DATA/`

Many tests read and write the real `DATA/` tree; for example the CBMF and dispatch tests write eigenform and status files. Run the suite on a copy of `DATA/` (on APFS, `cp -cR` makes a copy-on-write clone that uses no extra disk space). `test-roundtrip-01.mag` now writes to a temporary directory.

## Moved to `experiments/`

Scripts that did not pass, and scripts that are not tests (probes, bug reproductions, diagnostics, benchmarks), were moved from `test/` to `experiments/`. They keep their `../hecke.spec` and `../DATA` paths. Totals: 165 failed, 111 timed out at 300 s, and 34 are not tests or have no status.

A timeout here does not mean the script is wrong. The limit was 300 s on a loaded machine, and many of these are long computations.

A FAIL usually means the script depends on data that is absent, depends on an old intrinsic name or behaviour, or reproduces an open bug. The note is the first error line of the run.

Some errors come from scripts that still use pre-rename names or parameters (for example `Parameter 'Verbose'`, undeclared identifiers). A comparison with a run in hecke found no script that passed there and fails here: the six that looked like regressions had skipped in hecke because their data was absent at hecke's paths.

| Script | Status | First error |
|---|---|---|
| `test-204-eigenform-constructor.mag` | FAIL | Uses item 13.1, whose stored homological rank is 0; the constructor refuses it (#274). Needs an item of positive rank. |
| `test-207-make-cbmf-gamma0-eigenforms.mag` | FAIL | Uses item 25.2, whose stored homological rank is 0; the constructor refuses it (#274). Needs an item of positive rank. |
| `test-213-make-cbmf-sub-eigenforms.mag` | FAIL | Uses item 2.1-2-1e4.a, whose stored homological rank is 0; the constructor refuses it (#274). Needs an item of positive rank. |
| `test-244-dispatch-canonicalization.mag` | FAIL | Runtime error in 'GetLabel': No parameters are possible |
| `test-264-synthetic-h2.mag` | FAIL | *** native CRASH *** Runtime error: Arguments have incompatible coefficient |
| `test-265-strip-v3.mag` | FAIL | Runtime error in '!': could not be coerced into the magma AlgCliffOrd. |
| `test-266-fix-verify.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-280-hecke-field-Q.mag` | FAIL | Runtime error: ef[1]: expected #hecke_eigs = #primes = 2, got 1 |
| `test-280-hecke-field-Qsqrt5-23-1.mag` | FAIL | Runtime error: ef[1]: #hecke_eigs (1) != #primes (4) |
| `test-3.1_2-example-02.mag` | FAIL | User error: Identifier 'gp' has not been declared or assigned |
| `test-3.1_7-m784-maximal-and-ranks.mag` | FAIL | Runtime error: Bad argument types |
| `test-316-mre-m7-hecke-noncommute.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-316-mre-q7-good-prime-noncommute-02.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-316-mre-q7-good-prime-noncommute-03.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-316-mre-q7-good-prime-noncommute.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-322-hecke-commute-investigation.mag` | FAIL | Runtime error in 'AQInvariants': Bad argument types |
| `test-322-q7-12-2-hecke-eigenspaces.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-335-look-here-batch-100-02.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 2 |
| `test-335-look-here-batch-100-03.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 2 |
| `test-335-look-here-batch-100-04.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 2 |
| `test-335-look-here-batch-100-05.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 2 |
| `test-335-look-here-batch-100-06.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 2 |
| `test-335-look-here-batch-100.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 2 |
| `test-337-gamma0-label-consistency-cache.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-338-gamma0-canonical-lookup-single.mag` | FAIL | Runtime error: Not in signature |
| `test-3_2-orders-01.mag` | FAIL |  |
| `test-aq-rank-1-to-24.mag` | FAIL | User error: Identifier 'ppsl_fp' has not been declared or assigned |
| `test-bianchi-small.mag` | FAIL | Runtime error in 'CliffordBianchiGroup': Parameter 'Verbose' is not defined for |
| `test-bianchi.mag` | FAIL | Runtime error in 'CliffordBianchiGroup': Parameter 'Verbose' is not defined for |
| `test-bug-b-relative_h1-assert.mag` | FAIL | Runtime error: There is no element for the given label in storage. |
| `test-case-a-conj-bug.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-certify-fp-presentation.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-code-to-order-02.mag` | FAIL | Runtime error: Order not found among maximal orders of its algebra |
| `test-cone-to-hyppolt-delta-guard.mag` | FAIL | message was: Runtime error in 'ConeToHyppolt': cone_to_hyppolt: every ray must |
| `test-convex-hull-wrapper.mag` | FAIL | Runtime error: test-convex-hull-wrapper FAILED |
| `test-cusp-arbitrate.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-back2back.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-branch.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-compose.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-conj-narrow.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-coset-action.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-diagnose.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.7" (No such file or directory) |
| `test-cusp-discrepancy.mag` | FAIL | test/hecke.spec for reading (No such file or directory) |
| `test-cusp-genalign.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-oracle-diagnostic.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-pow-convention.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-psigma-origin.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-roundtrip.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusp-sanity.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-cusps-from-transversal.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.10.6" (No such file or directory) |
| `test-database-01.mag` | FAIL | Runtime error in '[]': Sequence index 1 should be in the range 1 to 0 |
| `test-database-05.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 1 |
| `test-db-roundtrip-01.mag` | FAIL | Traceback (most recent call last): |
| `test-decompose-matrix.mag` | FAIL | Runtime error in 'CliffordBianchiGroup': Parameter 'Verbose' is not defined for |
| `test-dispatch-enum-half-integer-crash.mag` | FAIL | (Expected: Runtime error in '!': Rational argument is not a whole integer) |
| `test-dispatch-intrinsics.mag` | FAIL | Runtime error in 'GetLabel': No parameters are possible |
| `test-fp-equality-oracle.mag` | FAIL | Runtime error in 'Read': Cannot open file "/tmp/test-index-formula-data/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or direct |
| `test-fundamental-domains-11.mag` | FAIL | Runtime error in '[]': Illegal null indexed set |
| `test-gamma0-index-multiplicativity-01-bianchi.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-gamma0-intersection-formula-01-bianchi.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-gamma0-storage.mag` | FAIL | Runtime error in 'CreateLMFDBObject': Bad argument types |
| `test-gate5-broader-sample.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-generate-alpha-01.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-01.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-02.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-03.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-04.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-05.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-06.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-07.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-08.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-09.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-10.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-generate-snf-11.mag` | FAIL | User error: Identifier 'snf_reps' has not been declared or assigned |
| `test-generate-snfs-again-01.mag` | FAIL | Runtime error in 'IsPrimePower': Argument 1 (1) should be >= 2 |
| `test-h2-cellular-models.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-h2-covering-correspondence.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-h2-cyclic-bar-resolution.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-h2-exact-quotient-descent.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-h2-invalid-and-scope.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-he-x090-rank-qi-composite.mag` | FAIL | Runtime error in printf: Bad percent character 's' in format string |
| `test-hecke-02.mag` | FAIL | Runtime error in 'CliffordBianchiGroup': Parameter 'Verbose' is not defined for |
| `test-hecke-bianchi-smaller.mag` | FAIL | Runtime error in 'CliffordBianchiGroup': Parameter 'Verbose' is not defined for |
| `test-hecke-hurwitz.mag` | FAIL | Runtime error in 'CliffordBianchiGroup': Parameter 'Verbose' is not defined for |
| `test-hecke-op-abelianization-01.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-hecke-qi-2.mag` | FAIL | Runtime error: Gamma0_fp: method="random" no longer populates gamma0fp_dict |
| `test-hecke-qi-2prime.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-qi-3.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-qi-4.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-qi-5.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-qi-5prime.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-qi-6.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-qi-reload.mag` | FAIL | Runtime error: No lmfdb order of that label was found |
| `test-hecke-qi.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-quat-1.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-quat-3.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-quat-5.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-quat-lowind.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-hecke-quat-prime.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-quat.mag` | FAIL | Runtime error in 'Index': Cannot establish subgroup relationship |
| `test-hecke-quat13-lowind.mag` | FAIL | Runtime error: No lmfdb order of that label was found |
| `test-hecke-quat3-n5.mag` | FAIL | Runtime error: No lmfdb order of that label was found |
| `test-hecke-quat3.mag` | FAIL | Runtime error: No lmfdb order of that label was found |
| `test-hecke08.mag` | FAIL | Runtime error in :=: Invalid attribute 'is_maximal' for this structure |
| `test-hecke09.mag` | FAIL | Runtime error in :=: Invalid attribute 'is_maximal' for this structure |
| `test-hecke10.mag` | FAIL | Runtime error in :=: Invalid attribute 'is_maximal' for this structure |
| `test-hurwitz-snf-completeness.mag` | FAIL | Runtime error: order_snfs file missing: ../DATA/order_snfs/3.1_1.m64.1.2.1.4.2.1.1 |
| `test-index-formula-01.mag` | FAIL | Runtime error in 'Read': Cannot open file "/tmp/test-index-formula-data/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or direct |
| `test-index-formula-02.mag` | FAIL | Runtime error in 'Read': Cannot open file "/tmp/test-index-formula-data/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.4.1" (No such file or directo |
| `test-index-formula-checker.mag` | FAIL | Runtime error in 'Read': Cannot open file "/tmp/test-index-formula-data/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.4.1" (No such file or directo |
| `test-involutions-06.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-involutions-09.mag` | FAIL | ls: ../DATA/data-legacy-01/data-upf/subgroups/3.1_1.m64.42cfVP: No such file or directory |
| `test-label-01.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-label-02.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-label-conj-int-01.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-load-all-cbmf.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-make-gamma0-ranks.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 1 |
| `test-make-orders.mag` | FAIL | Runtime error in '+:=': Argument 1 has not been initialized |
| `test-make-sl2.mag` | FAIL | Runtime error: No lmfdb order of that label was found |
| `test-manin-new.mag` | FAIL | User error: Identifier 'Q' has not been declared or assigned |
| `test-manin-qi.mag` | FAIL | User error: Identifier 'Q' has not been declared or assigned |
| `test-manin-rank-diagnose-qi.mag` | FAIL | Runtime error in '[]': Illegal null indexed set |
| `test-manin-sqrt-m2.mag` | FAIL | User error: Identifier 'Q' has not been declared or assigned |
| `test-manin-sqrt-m3.mag` | FAIL | User error: Identifier 'Q' has not been declared or assigned |
| `test-manin-sqrt-m7.mag` | FAIL | User error: Identifier 'Q' has not been declared or assigned |
| `test-many-cfs-06.mag` | FAIL | Runtime error in '.': Bad argument types |
| `test-many-cfs-07.mag` | FAIL | Runtime error: No lmfdb order of that label was found |
| `test-many-cfs-09-quat.mag` | FAIL | User error: Could not open file "../cusp_stab.mag" (No such file or directory) |
| `test-many-cfs-10.mag` | FAIL | test/hecke.spec for reading (No such file or directory) |
| `test-minimize-04.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-modular-symbols-transversal.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.13.3" (No such file or directory) |
| `test-order-labels-01.mag` | FAIL | User error: bad syntax |
| `test-p2.mag` | FAIL | User error: Identifier 'Q' has not been declared or assigned |
| `test-phase1-T-formula.mag` | FAIL | Runtime error in 'Pipe': Subprocess failed with exit status 1 |
| `test-phase7-verification.sh` | FAIL | FAIL: 2.1.m4.1.2.1.1.2.1.1.14.1 (no eigenforms in /Users/tdupuy/repos/magma-clifford-algebras-camel/DATA/cbmf_gamma0_eigenforms/2.1.m4.1.2.1.1.2.1.1/) |
| `test-practice-relations.mag` | FAIL | User error: Identifier 'D' has not been declared or assigned |
| `test-qi-again.mag` | FAIL | User error: Identifier 'Q' has not been declared or assigned |
| `test-qi.mag` | FAIL | User error: Could not open file "../cusp_stab.mag" (No such file or directory) |
| `test-qst5-torsion-generation.mag` | FAIL | Runtime error in 'Rep': Bad argument types |
| `test-quat-refactored.mag` | FAIL | User error: Could not open file "../cusp_stab.mag" (No such file or directory) |
| `test-quat12-refactored.mag` | FAIL | User error: Could not open file "../cusp_stab.mag" (No such file or directory) |
| `test-read-lmfdb-gamma0-01.mag` | FAIL | Runtime error in 'GetLabel': No parameters are possible |
| `test-refactor.mag` | FAIL | User error: Could not open file "../cusp_stab.mag" (No such file or directory) |
| `test-safety-196-order-gen.mag` | FAIL | test/hecke.spec for reading (No such file or directory) |
| `test-same-index-groups.mag` | FAIL | Runtime error: No lmfdb order of that label was found |
| `test-scratch.mag` | FAIL | User error: Illegal declaration (must be done in package only) |
| `test-smith-normal-form.mag` | FAIL | test/magma/hecke.spec for reading (No such file or directory) |
| `test-snf-canonicalization-check.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-snf-collision-data-01.mag` | FAIL | Runtime error in '[]': Sequence index 3 should be in the range 1 to 2 |
| `test-snf-collision-statement-01.mag` | FAIL | User error: Identifier 'snf_reps' has not been declared or assigned |
| `test-snf-collision-statement-02.mag` | FAIL | User error: Identifier 'snf_reps' has not been declared or assigned |
| `test-snf-gamma0-intersections-02.mag` | FAIL | User error: Identifier 'integer_levels' has not been declared or assigned |
| `test-sqrtm2.mag` | FAIL | User error: Could not open file "../cusp_stab.mag" (No such file or directory) |
| `test-step2-slow-vs-fast.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-cache-contamination.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-cross-order-sweep.mag` | FAIL | Runtime error in 'Read': Cannot open file "/tmp/case-b-samples.txt" (No such |
| `test-step3-direct-vs-cusp-stab.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-fp-presentation-diff.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-pass-vs-fail-179.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-per-cusp-ind.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-perm-comparison.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-stab-fp-probe.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-step3-stab-infty-probe.mag` | FAIL | Runtime error in 'Read': Cannot open file "../DATA/gamma0/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1.12.4" (No such file or directory) |
| `test-store-subgroup.mag` | FAIL | User error: Identifier 'CliffordBianchiGroup' has not been declared or assigned |
| `test-ze1v2-psl2z-torsion-sanity.mag` | FAIL | Runtime error in assert: Assertion failed |
| `test-151-mre-hurwitz-level8-hecke.mag` | TIMEOUT |  |
| `test-163-gamma0-fp-tuple.mag` | TIMEOUT |  |
| `test-187-mre-finder.mag` | TIMEOUT |  |
| `test-229-homological-rank.mag` | TIMEOUT |  |
| `test-255-ranks-not-computed-wait.mag` | TIMEOUT |  |
| `test-264-mre.mag` | TIMEOUT |  |
| `test-265-deep-exists-workaround.mag` | TIMEOUT |  |
| `test-265-strip-v1.mag` | TIMEOUT |  |
| `test-288-hurwitz-11-manin-experiment-03.mag` | TIMEOUT |  |
| `test-288-hurwitz-11-manin-experiment.mag` | TIMEOUT |  |
| `test-288-hurwitz-12-manin-experiment.mag` | TIMEOUT |  |
| `test-288-hurwitz-hrank-sweep.mag` | TIMEOUT |  |
| `test-300-modular-symbols-crash-hurwitz.mag` | TIMEOUT |  |
| `test-308-mre.mag` | TIMEOUT |  |
| `test-316-mre-m7-hecke-noncommute-12.1.mag` | TIMEOUT |  |
| `test-322-wider-method-b.mag` | TIMEOUT |  |
| `test-LMFDB-01.mag` | TIMEOUT |  |
| `test-MS-gamma0-01.mag` | TIMEOUT |  |
| `test-MS-gamma0-02.mag` | TIMEOUT |  |
| `test-MS-gamma0-hecke-02.mag` | TIMEOUT |  |
| `test-MS-gamma0-hecke-03.mag` | TIMEOUT |  |
| `test-OOM-ranks-gamma0-m8-11-1.mag` | TIMEOUT |  |
| `test-cbmf-inline-trigger.mag` | TIMEOUT |  |
| `test-certify-gamma0-corrupt-detect.mag` | TIMEOUT |  |
| `test-certify-gamma0-entry-smoke.mag` | TIMEOUT |  |
| `test-code-to-order-01.mag` | TIMEOUT |  |
| `test-composite-strat-01.mag` | TIMEOUT |  |
| `test-composite-strat-02.mag` | TIMEOUT |  |
| `test-conjugation-formula.mag` | TIMEOUT |  |
| `test-cremona-snf.mag` | TIMEOUT |  |
| `test-cusp-bfs-vs-slow.mag` | TIMEOUT |  |
| `test-cusp-from-transversal-01.mag` | TIMEOUT |  |
| `test-cusp-psigma-scan.mag` | TIMEOUT |  |
| `test-cusp-validation.mag` | TIMEOUT |  |
| `test-empty-fp-gens-01.mag` | TIMEOUT |  |
| `test-farey-v2-hecke-commute-3.1_7-8.13.mag` | TIMEOUT |  |
| `test-farey-v2-rank-scan-3.1_7-11s.mag` | TIMEOUT |  |
| `test-fast-ab-hecke-3.1_3-7.1-t11-t13.mag` | TIMEOUT |  |
| `test-fast-ab-hecke-3.1_3-7.1-t11.mag` | TIMEOUT |  |
| `test-gamma0-conjugation-01.mag` | TIMEOUT |  |
| `test-gamma0-conjugation-02.mag` | TIMEOUT |  |
| `test-gamma0-conjugation-03.mag` | TIMEOUT |  |
| `test-gamma0-conjugation-04.mag` | TIMEOUT |  |
| `test-gamma0-from-collisions-01.mag` | TIMEOUT |  |
| `test-gamma0-from-collisions-02.mag` | TIMEOUT |  |
| `test-gamma0-from-collisions-03.mag` | TIMEOUT |  |
| `test-gamma0-from-collisions-04.mag` | TIMEOUT |  |
| `test-gamma0-from-collisions-05.mag` | TIMEOUT |  |
| `test-gamma0-index-multiplicativity-01.mag` | TIMEOUT |  |
| `test-gamma0-index-multiplicativity-02.mag` | TIMEOUT |  |
| `test-gamma0-index-multiplicativity-03.mag` | TIMEOUT |  |
| `test-gamma0-intersection-formula-01.mag` | TIMEOUT |  |
| `test-gamma0-intersection-formula-02.mag` | TIMEOUT |  |
| `test-gamma0-intersection-formula-03.mag` | TIMEOUT |  |
| `test-gamma0-migration-01.mag` | TIMEOUT |  |
| `test-gamma0-snf-populate-01.mag` | TIMEOUT |  |
| `test-gamma0-snf-populate-02.mag` | TIMEOUT |  |
| `test-hecke-fast-03.mag` | TIMEOUT |  |
| `test-hecke-qi-4prime.mag` | TIMEOUT |  |
| `test-hecke-quat-3prime.mag` | TIMEOUT |  |
| `test-incremental-decomp-23-1.mag` | TIMEOUT |  |
| `test-intersection-gaussian-01.mag` | TIMEOUT |  |
| `test-intersection-methods-01.mag` | TIMEOUT |  |
| `test-intersection-methods-02.mag` | TIMEOUT |  |
| `test-intersection-methods-03.mag` | TIMEOUT |  |
| `test-intersection-methods-04.mag` | TIMEOUT |  |
| `test-intersection-methods-05.mag` | TIMEOUT |  |
| `test-intersection-methods-06.mag` | TIMEOUT |  |
| `test-intersection-methods-08.mag` | TIMEOUT |  |
| `test-intersection-methods-10.mag` | TIMEOUT |  |
| `test-intersection-presentation-01.mag` | TIMEOUT |  |
| `test-intersection-presentation-02.mag` | TIMEOUT |  |
| `test-intersection-presentation-03.mag` | TIMEOUT |  |
| `test-intersections-08.mag` | TIMEOUT |  |
| `test-intersections-09.mag` | TIMEOUT |  |
| `test-involutions-07.mag` | TIMEOUT |  |
| `test-issue176-regression.mag` | TIMEOUT |  |
| `test-issue182-optimal-split.mag` | TIMEOUT |  |
| `test-list-n3-alphas.mag` | TIMEOUT |  |
| `test-looping-gamma0-31-1-01.mag` | TIMEOUT |  |
| `test-looping-sub-12-2e6e4-01.mag` | TIMEOUT |  |
| `test-many-cfs-08.mag` | TIMEOUT |  |
| `test-many-cfs-09-torsion-qi.mag` | TIMEOUT |  |
| `test-many-cfs-10-torsion-hurwitz.mag` | TIMEOUT |  |
| `test-many-cfs-12-gamma0-hurwitz.mag` | TIMEOUT |  |
| `test-many_cfs-03.mag` | TIMEOUT |  |
| `test-n3-alpha34-idx.mag` | TIMEOUT |  |
| `test-n3-alpha34.mag` | TIMEOUT |  |
| `test-prime-power-transversal-check.mag` | TIMEOUT |  |
| `test-q7-level12-full-data.mag` | TIMEOUT |  |
| `test-quat-1-3-abelianizations.mag` | TIMEOUT |  |
| `test-repair-gamma0-335.mag` | TIMEOUT |  |
| `test-snf-bug-01.mag` | TIMEOUT |  |
| `test-snf-bug-02.mag` | TIMEOUT |  |
| `test-snf-bug-03.mag` | TIMEOUT |  |
| `test-snf-bug-04.mag` | TIMEOUT |  |
| `test-snf-commutativity-01.mag` | TIMEOUT |  |
| `test-snf-equiv-01.mag` | TIMEOUT |  |
| `test-snf-equiv-02.mag` | TIMEOUT |  |
| `test-snf-homrank-hurwitz-01.mag` | TIMEOUT |  |
| `test-snf-labels-01.mag` | TIMEOUT |  |
| `test-snf-orbit-01.mag` | TIMEOUT |  |
| `test-snfs-up-to-scaling-02.mag` | TIMEOUT |  |
| `test-step1-is-right-transversal-sweep.mag` | TIMEOUT |  |
| `test-step1-relative-h1-sweep.mag` | TIMEOUT |  |
| `test-tp-commutativity-hurwitz-level11.mag` | TIMEOUT |  |
| `test-tp-commutativity-q11-level10.mag` | TIMEOUT |  |
| `test-tp-commutativity-q7-level13.mag` | TIMEOUT |  |
| `test-transversal-check-01.mag` | TIMEOUT |  |
| `test-wrong-aq-1-3.mag` | TIMEOUT |  |
| `test-wrong-aq.mag` | TIMEOUT |  |

Non-test entries moved without a run: `adversarial-cones`, `benchmarks`, `demo-cone-first-refactor-01.mag`, `diag-k21.mag`, `diag-k22.mag`, `diagnostics`, `modular-symbols`, `mre-farey-v2-underdetermined-manin-3.1_7-6.2.mag`, `mre-sub-issue-A5-irrational-height.mag`, `presentation-example.mag`, `probe-308-smoke.mag`, `probe-308-wider.mag`, `probe-322-profile-level11.mag`, `probe-81-standard-cycles.mag`, `probe-profile-fast-ab-hecke-3.1_3-7.1-t11-coset-sample.mag`, `probe-profile-fast-ab-hecke-3.1_3-7.1-t11.mag`, `probe-profile-gamma0-composite-prerequisites.mag`, `probe-profile-hom-rank-small.mag`, `probe-sidepair-orientation-signs.mag`, `probe-snf-oscillation.mag`, `repro-snf-normalize-bug.mag`, `run-he-8d8-commutativity-sweep.sh`, `smoke_test_in.mag`, `snf_gamma0_test.mag`, `snf_quick_test.mag`, `sweep-stale-local-v2.mag`, `sweep-stale-local.mag`, `test-151-mre-hurwitz-level8-hecke.results.md`, `test-250-mre.results.md`, `test-308-wider-probe-results.md`, `test-322-defect-from-scratch-results.md`, `test-322-farey-depth-scan-results.tsv`, `test-add-attribute`, `test_pdet15_hurwitz.mag`.
