# Fast Abelianization Hecke Batch

This folder contains thin drivers for the promoted stored-transversal
abelianization Hecke path.

## Standard Route

Use `hecke_operator_gamma0_fast_stored_delta(SL2O, D, p)` for each good rational
prime `p`, where `D` is the canonical Gamma0 defining matrix and `p` does not
divide `pdet(D)`.

The intrinsic uses:

- the stored right transversal for `Gamma0(D)`,
- the stored right transversal for `Gamma0(diag(1,p))`,
- `gamma0_presentation_from_stored_transversal`,
- `relative_transversal_from_stored_delta`,
- direct transfer on the torsion-free abelianization.

It avoids Manin symbols, Magma `meet`, formal-subgroup Todd-Coxeter
enumeration, and `right_transversal_matrices(..., G1_test)` for the relative
intersection.

For routine queue work, use the dispatch step:

```bash
bash magma/scripts/dispatch-add.sh --step hecke-gamma0-ab "<gamma0_label>"
bash magma/scripts/dispatch-add.sh --step hecke-gamma0-ab "*"
```

This writes `LMFDBGamma0HeckePacket` records under
`DATA/hecke_gamma0_abelianization/<order_label>/<gamma0_label>`. The one-off
batch below is retained for auditability and comparison with the earlier CBMF
write experiment.

## Drivers

Run from this directory:

```bash
FAST_AB_DRY_RUN=1 magma store-cbmf-ab-hecke-positive-hom-rank-01.mag
FAST_AB_NO_WRITE=1 FAST_AB_LIMIT=1 FAST_AB_PRIMES_ONLY=2 magma store-cbmf-ab-hecke-positive-hom-rank-01.mag
magma store-cbmf-ab-hecke-positive-hom-rank-01.mag
```

The batch driver writes operational logs to `../logs/`, so the existing importer
continues to find them:

- `../logs/fast-ab-cbmf-positive-hom-rank-01.tsv`
- `../logs/fast-ab-cbmf-positive-hom-rank-01-errors.tsv`
- `../logs/fast-ab-cbmf-positive-hom-rank-01-matrices.tsv`

When writes are enabled, the driver runs:

```bash
python3 ../../../scripts/import-fast-ab-hecke-logs.py --quiet
python3 ../../../scripts/gen-tables.py
```

This updates `DATA/hecke_gamma0_abelianization/` and the CBMF-facing symbol
tables from the logs.

## Regression

The promoted route is checked by:

```bash
cd ../../../test
magma test-fast-ab-hecke-stored-delta-3.1_3-7.1.mag
```

That test verifies the known `T_2`, `T_3`, and `T_5` matrices on
`3.1_3.m144.48.24.1.9.3.1.1.7.1`.
