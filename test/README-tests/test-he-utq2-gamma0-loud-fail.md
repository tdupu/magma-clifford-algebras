# test-he-utq2-gamma0-loud-fail.mag

**Purpose:** Verifies that `Gamma0_fp` dispatch loud-fails instead of falling through
silently when called with `method := "from_disc"` (documented-but-not-implemented) or an
unknown method string, and that the default `method := "rs_fp"` still succeeds.

**Runtime:** ~2s (3 assertions; requires SL₂(O) data for the Gaussian order
`2.1.m4.1.2.1.1.2.1.1`)

**What it covers:**

- **(1) `method := "from_disc"`** — `from_disc` is listed in the `Gamma0_fp` intrinsic
  header as a valid method name but is not yet implemented (he-utq2 / he-mrry sub-A).
  Previously this fell into the catch-all `else` branch and produced a confusing
  "gamma0fp_dict undefined" error at the `data := PSL2O\`gamma0fp_dict[alpha]` line; now it
  raises a named error immediately:
  `"Gamma0_fp: method 'from_disc' is documented but not yet implemented. Use 'rs_fp'
  (default) or 'rs_mat'."`.

- **(2) Unknown method string** — Any unrecognized method string (e.g. `"garbage"`)
  previously fell through to the same opaque dict-miss error. Now raises a loud, named
  error:
  `"Gamma0_fp: unknown method '<name>'. Valid: 'rs_fp' (default), 'rs_mat' ('from_disc'
  is documented but not yet implemented; 'random' is deprecated per GH#169)."`.

- **(3) Default `method := "rs_fp"` still works** — Confirms the normal code path is
  unbroken: `Gamma0_fp` returns an `FP` group and populates `SL2O\`gamma0fp_dict`.

**Context — `"random"` deprecation and `load_Gamma0_fp` guard (he-azh3 / GH#169):**

`method := "random"` (Todd-Coxeter without storing a right transversal) is deprecated. It
was the only method previously available but it never populated `matrix_coset_representatives`
in the on-disk record. Two loud-fail guards now block the corruption from propagating:

- **Dispatch side** (`Gamma0_fp` in `package-grpcliff.mag`): calling
  `Gamma0_fp(SL2O, alpha : method := "random")` now errors immediately, citing GH#169 and
  directing the caller to `"rs_fp"` (default) or `"rs_mat"`.
- **Load side** (`load_Gamma0_fp` in `package-LMFDB.mag`): if a legacy on-disk record has
  an empty `matrix_coset_representatives` (written by an old `"random"` run), loading it
  now errors:
  `"load_Gamma0_fp: stored matrix_coset_representatives is empty for alpha_can — this is a
  legacy-shape disk record written by the deprecated Gamma0_fp method=\"random\" branch
  (he-azh3, GH#169). Refusing to populate gamma0fp_dict with an empty
  right_transversal_matrix. Recompute the on-disk record with Gamma0_fp
  method:=\"rs_fp\" (default) or method:=\"rs_mat\" and re-write_lmfdb_gamma0 before
  retrying load_Gamma0_fp."`.
  This blocks the empty transversal from silently propagating into `gamma0fp_dict`, which
  previously triggered `modular_symbols` #170 fast-path degeneration and segfaults on
  large-index subgroups (#158).

**Run from `magma/test/`:**

```bash
cd magma/test
magma test-he-utq2-gamma0-loud-fail.mag
```

**Gotchas:**

- Requires SL₂(O) data (`magma/DATA/sl2/2.1` + `magma/DATA/orders/2.1.m4.1.2.1.1.2.1.1`).
  See `sl2-data-fixture-setup.md` if the test fails with "Cannot load SL2O".
- Uses Magma's `try … catch … end try` idiom to assert that errors are raised and that
  the message contains the expected key phrase (e.g. `"from_disc"`, `"unknown method"`).

**Cross-refs:**

- `magma/package-grpcliff.mag` — `Gamma0_fp` dispatch (loud-fail branches for `"from_disc"`,
  `"random"`, unknown methods, and post-dispatch dict invariant)
- `magma/package-LMFDB.mag` — `load_Gamma0_fp` (empty `matrix_coset_representatives` guard)
- `magma/test/README-tests/sl2-data-fixture-setup.md` — fixture setup for tests requiring
  SL₂(O) data
- GH#169 — original bug report for the silent `"random"` fallback
- `he-utq2` — bead tracking the `from_disc` / unknown-method loud-fail
- `he-azh3` — bead tracking the `"random"` deprecation and `load_Gamma0_fp` empty-guard
