# test-151-mre-hurwitz-level8-hecke — reproduction log

Issue: hecke#151. Bug bead: he-531c. Reproduce-polecat: he-iywm.2.

## Verdict

**REPRODUCES** at stage S2.

## Run

- Host: Taylors-MacBook-Pro
- Date: 2026-06-25
- Magma: V2.29-2
- Invocation: `perl -e 'alarm 600; exec @ARGV' magma test-151-mre-hurwitz-level8-hecke.mag`
- Wall budget: 600s. Process SIGALRMed at the budget; no further output emitted.

## Stage timing

| Stage | What | Wall | CPU | Outcome |
|---|---|---|---|---|
| S1 | `clifford_bianchi_group(Hurwitz)` (order label `3.1_1.m64.1.2.1.4.2.1.1`) | 29.59s | 11.28s | OK |
| S2 | `Gamma0_fp(SL2O, diag(8, 1))` on Hurwitz | >570s | — | **HANG** (no output before SIGALRM) |
| S3–S7 | Not reached. | — | — | — |

## Implication

The nontermination claim in hecke#151 holds. The hang lives **upstream** of
`hecke_matrices_for_p` — `Gamma0_fp` for the level-8 Hurwitz subgroup
(`D = diag(8, 1)`) never returns. This is consistent with the closure-plan
in he-531c (`conjugate_intersection -> RightTransversal` index blow-up
candidate) and with the family of related Hurwitz-Manin reports
(`magma/test/test-300-modular-symbols-crash-hurwitz.mag`).

The diagonal Hecke commutativity check ([T_3, T_5] on PGamma0_8) cannot be
exercised by this MRE until the upstream subgroup construction completes.

## Next steps (not in scope for this bead)

- Localize within `Gamma0_fp` — instrument or use a smaller level-2/level-4
  Hurwitz control to bracket the threshold.
- Cross-check against the `magma/test/test-300-modular-symbols-crash-hurwitz.mag`
  family — same order, smaller D's may already reproduce.
- See related bead he-dga (Hurwitz Gamma_0(12) — distinct artifact, level 12
  Cremona-minus lifts) and he-i9gt (Hurwitz CBMF compute cohort).
