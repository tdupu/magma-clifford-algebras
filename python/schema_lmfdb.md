## LMFDB Schema for Clifford-Bianchi Data

This file documents the **target** database schema — what we want in the LMFDB
eventually. It differs from `magma/schema.md` (which describes the current Magma
serialization format) in a few deliberate ways noted below.

The corresponding SQL is in `db_schema_lmfdb.sql`. The `lmfdb` PostgreSQL schema
is populated from the `staging` schema via `db_migrate.py::promote_to_lmfdb()`.

---

### Design decisions vs `schema.md`

| Decision | Reason |
|---|---|
| `order` column renamed to `order_label` | `order` is a SQL reserved word; `order_label` is unambiguous |
| Order labels will change (issue #164) | Current labels are hash-based; new labels will be lattice-based (LMFDB convention). The `lmfdb` schema will be repopulated once #164 resolves. |
| `betti_numbers` added to `clifford_sl2` | Planned for issue #98; nullable until computed |
| `modular_symbols_labels` added to `clifford_subgroups` | List of eigenform labels for modular symbols associated to this subgroup (issue #98); nullable; stored as jsonb array of text |

---

### `lmfdb.clifford_orders`

One row per Clifford order O. Matches `LMFDBCliffOrd` type.

| Column | Type | Notes |
|---|---|---|
| label | text PK | `<dim>.<form_label>.<disc_prefix><abs_disc>.<hash>` (hash-based now; lattice-based after #164) |
| basis | jsonb | `[[numerator_list, denominator], ...]` |
| clifford_algebra | jsonb | Upper-triangular Gram matrix, row by row |
| dimension | integer | Dimension of the Clifford algebra |
| discriminant | integer | Discriminant of the order |
| is_maximal | boolean | |
| is_norm_euclidean | boolean | |
| is_star_invariant | boolean | Invariant under bar involution |
| timing | text | CPU seconds as string; `" "` if not recorded |

---

### `lmfdb.clifford_sl2`

One row per SL₂(O) group. Matches `LMFDBGrpSL2Cliff` type.

| Column | Type | Notes |
|---|---|---|
| label | text PK | Same as order label |
| order_label | text FK→clifford_orders | The underlying order |
| matrix_generators | jsonb | List of 2×2 Clifford-algebra matrices |
| matrix_to_fpgroup | jsonb | Dictionary: matrix keys → FP-group word sequences |
| relations | jsonb | FP-group relations as integer sequences |
| timing | text | |
| betti_numbers | jsonb | **(aspirational, issue #98)** Betti numbers; null until computed |

---

### `lmfdb.clifford_gamma0`

One row per Γ₀(α) ⊂ SL₂(O). Matches `LMFDBGrpSL2CliffGamma0` type.

| Column | Type | Notes |
|---|---|---|
| label | text PK | `<order_label>.<defining_element_label>` |
| order_label | text FK→clifford_orders | |
| abelianization | jsonb | Invariant factors of abelianization |
| defining_element | jsonb | The matrix α as a 2×2 Clifford-algebra matrix |
| defining_element_label | text | Base-62 hash of α |
| fp_coset_representatives | jsonb | Right cosets as FP-group word sequences |
| fp_generators | jsonb | Generators as FP-group word sequences |
| index | integer | [SL₂(O) : Γ₀(α)] |
| level_norm | integer | Pseudodeterminant of α |
| matrix_coset_representatives | jsonb | Right cosets as Clifford-algebra matrices |
| matrix_generators | jsonb | Generators as Clifford-algebra matrices |
| rank | integer | Torsion-free rank of abelianization |
| relations | jsonb | FP-group relations |
| timing | text | |

---

### `lmfdb.clifford_subgroups`

One row per finite-index subgroup. Matches `LMFDBPSL2GrpCliffSub` type.

| Column | Type | Notes |
|---|---|---|
| label | text PK | `<order_label>.<index>.<base62_hash>` |
| order_label | text FK→clifford_orders | |
| abelian_rank | integer | Free rank of abelianization |
| cusp_representatives | jsonb | Serialized cusps |
| generators_fp | jsonb | Schreier generators as FP-group word lists |
| generators_matrix | jsonb | Generators as Clifford-algebra matrices |
| homological_rank | integer | From `relative_h1` |
| index | integer | [SL₂(O) : Σ] |
| known_conjugate_intersection | jsonb | `[sigma_label, jsonify(alpha)]` or `[]` |
| known_gamma0_level | text | `SaveJsonb(alpha)` or `""` |
| known_level_pdet | jsonb | `[numerator, denominator]` of pdet(alpha) |
| low_index_number | integer | Position in `LowIndexSubgroups` output |
| manin_rank | integer | Torsion-free rank of Manin symbols |
| num_cusps | integer | Number of cusps |
| relations | jsonb | FP-group relations |
| right_transversal_fp | jsonb | Right transversal as FP-group word lists |
| right_transversal_matrix | jsonb | Right transversal as Clifford-algebra matrices |
| timing | text | |
| torsion | jsonb | Torsion invariants of abelianization |
| modular_symbols_labels | jsonb | **(aspirational, issue #98)** List of eigenform labels; null until computed |

---

### Future tables (not yet implemented)

- `lmfdb.clifford_modular_symbols` — eigenforms; see issue #98
