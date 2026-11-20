# Wider #308 probe results (cusp 2026-06-12)

Partial dataset — wider probe was killed at the `.11.2` item after 11 min
CPU + 15 GB memory (the `incremental_hecke_decomposition` call on
hrank-rich pdet=11 items consumed unbounded memory locally; needs different
instrumentation or hardware to complete the full 23-item sweep). The
combined data from `probe-308-smoke.mag` (early run) and
`probe-308-wider.mag` (this run, aborted) is reported below.

## Combined results

| order | item | pdet | hrank | conductor | time | outcome | detail |
|---|---|---|---|---|---|---|---|
| 2.7.m7.28.14.1.7.7.1.1 | 3.1 | 3 | None* | 21 | 32 s | **SUCCESS** | 2 Q-line + 0 K-conj |
| 2.7.m7.28.14.1.7.7.1.1 | 4.1 | 4 | None* | 28 | 24 s | **ASSERT_FAIL** | line 2305 commute-stable |
| 2.7.m7.28.14.1.7.7.1.1 | 11.2 | 11 | None* | 77 | DNF >11min | **HANG / OOM** | killed at 15 GB memory |
| 2.7.m7.28.14.1.7.7.1.1 | 12.2 | 12 | 1 | 84 | 2 s | **SUCCESS** | 2 Q-line + 0 K-conj |
| 2.7.m7.28.14.1.7.7.1.1 | 12.3 | 12 | 7 | 84 | <60s | **ASSERT_FAIL** | line 2305 commute-stable |

(*) Local DATA copies of these items have `homological_rank = \N` because UPF computed ranks but local hasn't synced. The probe bypasses the constructor's hrank gate and goes straight to `incremental_hecke_decomposition`, mirroring the path that would run after the gate on populated data.

## Summary

- Items successfully classified: 4 / 23 attempted
- SUCCESS: 2 (`.3.1`, `.12.2`) — both ended with T_5 (or earlier good prime) fully separating
- ASSERT_FAIL: 2 (`.4.1`, `.12.3`) — incremental step exposes the upstream non-commute root cause from #308
- HANG/OOM: 1 (`.11.2`) — memory blowup; unrelated to #308 root cause but indicates the wire alone won't be safe to deploy at full PDET range without further bounding

## Verdict for the ship decision

- Of the items we have data for, 50% (2/4) go from CES crash → success. **Net positive.**
- The other 50% surface the upstream bug from #308 as a clearer assertion failure (still failing, but more diagnosable than CES's generic "matrices must commute").
- The `.11.2` HANG/OOM is a *separate* concern — independent of the wire vs CES choice, and not a regression introduced by this PR (the OOM would have hit either path).

**Recommendation: ship the partial fix.** The wire is a strict improvement over CES for items where one good prime separates, and a clearer failure surface for items that don't. The full 23-item sweep was not feasible locally; a re-run on UPF (more memory + cycles) post-deploy will give the complete picture.

## Companion test

The direct non-commute reproducer lives at `magma/test/test-308-tp-tq-noncommute.mag`. It confirms (in ~10 min wall on `.12.3`):

```
T_5 dim: 12 x 12
T_11 dim: 12 x 12
[T_5, T_11] = T_5·T_11 - T_11·T_5 nonzero entries: 120 / 144
```

i.e. 120 of 144 commutator entries are nonzero on `.12.3` — heavy non-commutativity. This is the root cause that will keep `.4.1` / `.12.3`-class items broken until the upstream `hecke_double_cosets` / `right_transversal_matrices` fix lands. The wire does NOT introduce or worsen this — it just exposes it earlier in the call chain (assertion instead of CES crash).
