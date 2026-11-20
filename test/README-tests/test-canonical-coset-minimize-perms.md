# test-canonical-coset-minimize-perms.mag

**Purpose:** Canonical README-tier coverage for the `canonical_coset_tuple`
performance fix in `magma/package-LMFDB.mag`. The old brute-force loop
searched the full symmetric group `S_n` for the lex-minimum conjugate
permutation tuple — `O(n!)` and effectively non-terminating at `n >= ~15`
(`|S_20|` is 2.4·10^18). The fix delegates to `minimize_perms`, a
polynomial-time greedy stabilizer-chain algorithm.

**Runtime:** ~1s wall on a developer laptop (no `magma/DATA/`
pre-generation required).

## What it covers

All three invariants are exercised end-to-end through the public
`jsonify_coset_table(::GrpPSL2Cliff, ::GrpFP)` intrinsic, which is the
real production callsite:

- **(A) Correctness at index 4.** With 4 subgroups of `PSL2(Z[i])` at
  index 4 we exhaust all 6 ordered pairs and check
  `IsConjugate(G, H_a, H_b) <=> jsonify_coset_table(H_a) eq jsonify_coset_table(H_b)`.
  Failure on either direction would mean `canonical_coset_tuple` is no
  longer a complete conjugacy invariant.
- **(B) Idempotency.** `jsonify_coset_table` on the same subgroup twice
  must agree. The canonical tuple is the lex-min of its own `S_n` orbit,
  so canonicalizing twice is a fixed point. Failure would expose a
  non-deterministic tiebreak or a stateful mutation in `minimize_perms`.
- **(C) Performance at index 20.** A single `jsonify_coset_table` call on
  a degree-20 subgroup completes in ~0.3s on a developer laptop, well
  under the 60s budget. The old `O(n!)` path did not return.
- **(C') Stress at index 20.** A 4-sample of index-20 subgroups
  re-verifies the conjugacy <=> equal-table predicate — the cohort scale
  at which the original bug surfaced when the canonical-table column was
  built across the LMFDB Bianchi subgroup table.

## Key invariants documented

1. **`canonical_coset_tuple` is a complete `S_n`-conjugacy invariant on
   coset-action tuples.** Two subgroups are conjugate in `G` iff their
   coset-action tuples are simultaneously `S_n`-conjugate, iff their
   `canonical_coset_tuple` outputs are equal, iff their `jsonify_coset_table`
   strings are equal. The lex-minimization picks one representative per
   `S_n` orbit; correctness of the production fix means the polynomial
   greedy algorithm picks the **same** representative as the brute force.
2. **Idempotency on the canonical orbit.** The lex-min is a fixed point —
   `canonical(canonical(perms)) eq canonical(perms)`. This is automatic
   from the orbit-min characterization, but worth pinning as a test
   because a subtle implementation bug (e.g., `minimize_perms` returning
   a non-canonical conjugate when the centralizer chain bottoms out
   early) could break it without breaking the conjugacy invariant.
3. **Polynomial wall time at degree 20.** The polynomial path runs in
   ~0.3s on PSL2(Z[i]). Even with shared-host slowdown the 60s budget
   has ~200x headroom. The contrast with the old O(n!) regime (which did
   not return at n=20) is the substantive content of the fix.

## Why this matters (the production motivation)

`canonical_coset_tuple` sits on the critical path for every entry in the
LMFDB `subgroup_clifford_bianchi` `coset_table` column. The column is
keyed by simultaneous-`S_n`-conjugation orbit of the coset-action tuple
(per `README-database.md`); the canonical tuple is the orbit
representative serialized to string form. Without the perf fix, building
the column over the standard Bianchi cohort hung at the first index-20
subgroup. The fix turns the column build from infeasible (or
heuristically pruned) into a bounded operation.

The fix also unblocks downstream pipelines that key on
`coset_table` — Hecke abelianization, genuine-Hecke operators,
fast-Hecke representative computation — all of which need a stable
identifier for a Bianchi subgroup at index up to 20+ to look up its
canonical record.

## Why PSL2(Z[i]) is sufficient (the fixture choice)

The pathological case for the old brute force is "subgroup at index 20
where the first generator's permutation has cycle structure with a
non-trivial stabilizer." The original brute-force tried to lex-minimize
over the full `S_20` stabilizer of the first permutation; with even
modest stabilizer sizes (~10^4 elements) the inner loop dominated.
PSL2(Z[i]) at index 20 reproduces this regime: 287 subgroups, several
of which have first-generator cycle structures with large `S_n`
stabilizers.

The advantage of PSL2(Z[i]) over the heavier fixture used in
`magma/test/test-canonical-coset-fix.mag` (SL2O for
`2.1.m4.1.2.1.1.2.1.1`) is that PSL2(Z[i]) is constructed live from
`clifford_algebra(Q, [-1])` with no pre-generated `magma/DATA/`
dependency — the test runs in CI without a multi-minute (or longer)
`make-sl2-2.mag` regeneration step. The heavier fixture remains the
canonical regression test for the original failure mode; the README-tier
test here keeps the perf-fix contract documented and exercised in the
inner CI loop.

## Cross-references

- **Production callers** (the consumers protected by this fix):
  `magma/package-LMFDB.mag:jsonify_coset_table` (the public intrinsic),
  `minimize_coset_tuple` and `canonical_tuple_string` (its helpers), and
  every pipeline that writes the `coset_table` column.
- **Heavier regression test:**
  `magma/test/test-canonical-coset-fix.mag` covers the same three
  properties on SL2O for `2.1.m4.1.2.1.1.2.1.1`. Run that test when
  cherry-picking the perf fix into a release branch and the DATA
  fixtures are already present.
- **Prototype tests:** `magma/test/test-minimize-01.mag` through
  `test-minimize-04.mag` exercise an in-test prototype of
  `canonical_coset_tuple` against PSL2(Z[i]) and similar light Bianchi
  groups. They predate the production fix and define their own slow
  reference implementation for comparison; this README-tier test uses
  the production `jsonify_coset_table` directly.
- **Documentation reference:** `README-database.md` describes the
  `coset_table` column and explicitly names `minimize_perms` (line
  ~1503 of `package-LMFDB.mag`) as the canonicalization back-end and
  `canonical_tuple_string` (line ~1823) as the serializer.

## Gotchas / known issues

- **No `magma/DATA/` dependency by design.** Switching the fixture from
  the heavy SL2O cohort to PSL2(Z[i]) was a deliberate choice to keep
  this test in the inner CI loop. If a future regression in
  `minimize_perms` only surfaces on the heavier cohort (e.g., a
  cycle-structure pattern that arises in `2.1.m4.1.2.1.1.2.1.1` but not
  in PSL2(Z[i])), `magma/test/test-canonical-coset-fix.mag` is the
  fallback fixture that exercises it.
- **60s budget over a measured ~0.3s.** The headroom absorbs shared
  Magma hosts (UPF, CI runners under contention) and slower
  generations — both have empirically shown ~30x slowdowns versus a
  quiet laptop. Tightening the budget closer to wall would make the test
  flaky on shared infrastructure without strengthening the perf-fix
  contract; the substantive claim is "polynomial, not factorial",
  not "300ms on x86 macOS".
- **The conjugacy stress at (C') samples 4 of 287 subgroups.** A full
  287-choose-2 sweep is `~41k IsConjugate` calls; the sample exists to
  pin the cohort-scale failure mode without inflating wall time. If a
  regression looks specific to a particular cycle-structure pattern,
  widen the sample (or pivot to `magma/test/test-canonical-coset-fix.mag`)
  rather than tightening the 60s perf budget.
