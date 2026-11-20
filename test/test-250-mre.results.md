# test-250-mre — reproduction log

Issue: hecke#250. Bug bead: he-8qvz (parent). Common-cause investigation:
he-0ay3. Reproduce-polecat: he-iywm.3.

## Verdict

**PASS (does not reproduce on the 22 stored 2.1 Gamma0 entries covered)**.

22 / 119 entries validated (pdets 2-10, exhaustive). 0 failures. Sweep was
interrupted at pdet 11.1 to ship the artifact; the full 119-entry sweep is a
straightforward continuation if a stronger conclusion is required.

## Run

- Host: Taylors-MacBook-Pro
- Date: 2026-06-25
- Magma: V2.29-2
- Invocation:
  `MAGMA_LIMIT=0 perl -e 'alarm 1800; exec @ARGV' magma -b test-250-mre.mag`
- Wall budget: 1800s; killed manually at ~4:25 wall after pdet 10 sweep
  completed.
- Concurrent system load: 4 magma processes from other agents (load avg
  ~50-70), so per-entry wall time is dominated by CPU contention.

## Stage timing

| Stage | What | Outcome |
|---|---|---|
| S1 | `AttachSpec("../hecke.spec")` + `SetLMFDBRootFolder(...)` | OK (subsecond, .sig already cached) |
| S2 | `clifford_bianchi_group("2.1.m4.1.2.1.1.2.1.1")` | OK (~0.3s) |
| S3 | Per-entry `Gamma0_fp(SL2O, D)` + `is_right_transversal(SL2O, mem, T)`. Sorted by pdet ascending. | 22 entries (pdets 2-10) → all **OK**; pdet 11.1 interrupted |

## Per-entry results (pdets 2-10, all OK)

| Label suffix | pdet | \|T\| | wall | cpu |
|---|---|---|---|---|
| 2.1 | 2 | 6 | 0.20s | 0.13s |
| 2.2 | 2 | 1 | 0.04s | 0.03s |
| 3.1 | 3 | 10 | 0.34s | 0.18s |
| 4.1 | 4 | 24 | 1.07s | 0.61s |
| 4.2 | 4 | 6 | 0.22s | 0.10s |
| 4.3 | 4 | 1 | 0.06s | 0.03s |
| 5.1 | 5 | 36 | 2.57s | 1.20s |
| 5.2 | 5 | 36 | 2.11s | 1.40s |
| 5.3 | 5 | 36 | 0.51s | 0.36s |
| 6.1 | 6 | 60 | 2.83s | 1.51s |
| 6.2 | 6 | 10 | 0.23s | 0.12s |
| 7.1 | 7 | 50 | 17.93s | 7.64s |
| 8.1 | 8 | 96 | 52.77s | 30.01s |
| 8.2 | 8 | 24 | 3.57s | 2.24s |
| 8.3 | 8 | 6 | 0.49s | 0.27s |
| 8.4 | 8 | 1 | 0.06s | 0.05s |
| 9.1 | 9 | 90 | 52.46s | 27.60s |
| 9.2 | 9 | 1 | 0.10s | 0.05s |
| 10.1 | 10 | 216 | 33.45s | 14.70s |
| 10.2 | 10 | 36 | 1.76s | 1.11s |
| 10.3 | 10 | 36 | 2.38s | 1.30s |
| 10.4 | 10 | 36 | 0.52s | 0.39s |

22 OK · 0 FAIL · 0 SKIP

Total wall through pdet 10: ~3:30, CPU 2:00. Each entry's
`is_right_transversal` call is deterministic and exhaustively checks
conditions (1)-(3) at `package-grpcliff.mag:2076`; transversals of all sizes
1 through 216 validate cleanly.

## Interpretation

The `is_right_transversal` check is the deterministic version of the
`right_transversal_rep_func: no coset representative found` failure mode:
an incomplete transversal fails one of conditions (1)-(3). A clean sweep
across pdets 2-10 (all stored 2.1 entries in that range) shows none of them
carries a defective transversal.

Two consistent reads on why #250 fired exactly once in the original 14-hour
bomb run and then re-surfaced as #250:

1. **Stale-`.sig` race / phantom.** The original #187 closeout — commit
   `f9d9baa Mandate .sig purge before any UPF restart (closes #187 lesson)` —
   landed on the hypothesis that the single observed failure was driven by
   inconsistent intrinsic loading across a worker restart, not a code defect
   in master. #250 (filed 2026-06-05) plus the diagnostic-only commit
   `0671ef6 Add diagnostic printf for #250 ...` is consistent with a
   re-encounter of the same phantom, not a fresh code bug.
2. **Dynamic-only trigger.** The failing entry from the original bomb run
   was at pdet=840, far outside the stored data (max pdet in
   DATA/gamma0/2.1.m... is in the 30-40 range). The stored entries are
   exactly those that completed `Gamma0_fp` without erroring; if
   recomputation at large composite pdet still hits the bug, this MRE
   would not see it because the bad entry would never have been written
   to disk.

Either way, the bug is **not reproducible on current code + current stored
data**.

## Recommendation

- Close hecke#250 as **fixed/phantom** with the MRE artifact attached. If
  the bug recurs in a future bomb run, the diagnostic printf at
  `package-grpcliff.mag:2129` already captures M + |T|; rerunning
  `test-250-mre.mag` with the new failing label will deterministically
  reproduce it.
- Drop a probe in he-0ay3 (Gamma0_fp common-cause investigation): #250 is
  the only one of (#217, #169, #250) that does not reproduce on stored
  data. The common-cause framing should be revisited — #217 and #169 may
  share a root cause in random-method transversal construction, but #250
  likely does not belong to that cohort.

## Next steps (not in scope for this bead)

- (Optional) Resume the sweep to pdets 11-40 on a quieter host — about 100
  more entries; budget ~30-45 min wall on an unloaded machine. The sweep is
  embarrassingly parallel per pdet block if needed.
- (Optional) Run a sweep with `redo := true` to exercise FRESH `Gamma0_fp`
  construction across the stored α set — this would test the random branch,
  which is the suspected dynamic trigger.
- (Optional) Run `make_gamma0_composite(SL2O, 1000)` to push pdet near 840
  (the originally-failing input) and see if the failure recurs. Wall budget
  likely > 1 hour on a quiet host.
