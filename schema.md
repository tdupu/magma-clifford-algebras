
## Orders

The Magma type is `LMFDBCliffOrd`. Stored in `DATA/orders/<dim>.<form_label>`.

**Storage:** One file per Clifford algebra (e.g. `DATA/orders/2.1`). The file contains **one line per order**, with all orders for that algebra appended to the same file. Each line is a complete serialized object.

Attributes are saved in alphabetical order, `|`-separated (pipe-delimited).

| Column           | Type    | Example                                                                           | Notes                                                                                     |
| ---------------- | ------- | --------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| basis            | jsonb   | `[[<num_list>, den], ...]`                                                        | Each basis element is `[numerator_list, denominator]`                                     |
| clifford_algebra | jsonb   | `[[1,0],[1]]`                                                                     | Upper-triangular Gram matrix of the quadratic form, stored row by row (diagonal + upper)  |
| dimension        | integer | 4                                                                                 | Dimension of the Clifford algebra (= number of vectors + 1)                               |
| discriminant     | integer | -64                                                                               | Discriminant of the order                                                                 |
| is_maximal       | boolean | t                                                                                 | **DEPRECATED / DO NOT USE DOWNSTREAM.** All pre-#196 entries were computed by `get_maximal_orders_old` with `p=2` hardcoded, so `is_maximal=t` means *2-maximal*, not genuinely maximal. A bulk correction will be applied at LMFDB beta (issue #199). Until then treat this column as unreliable. |
| is_norm_euclidean| boolean | t                                                                                 | Whether the order is norm-Euclidean                                                       |
| is_star_invariant| boolean | t                                                                                 | Whether the order is invariant under the bar involution                                   |
| label            | text    | `2.m1.m4.4.4.1.16.4.1.1`                                                          | `<dim>.<form_label>.<disc_prefix><abs_disc>.<vec_det>.<vec_lvl>.<vec_cls>.<ord_det>.<ord_lvl>.<ord_cls>.<N>` (LMFDB); legacy format was `<dim>.<form_label>.<disc_prefix><abs_disc>.<hash_base62>` |
| timing           | text    | `0.5`                                                                             | CPU time (seconds) to compute; stored as string; `" "` if not recorded                   |

**Not implemented (commented out):** `clifford_unit_group_generators`, `clifford_unit_vectors`, `clifford_vector_basis`, `clifford_vector_lattice`, `conjugates`, `is_euclidean`.

---

## Clifford Bianchi Groups

The Magma type is `LMFDBGrpSL2Cliff`. Represents SL₂(O) for an order O. Stored in `DATA/sl2/<dim>.<form_label>`.

**Storage:** One file per Clifford algebra (e.g. `DATA/sl2/2.1`). The file contains **one line per group**, with all SL₂(O) groups for that algebra appended to the same file. Each line is a complete serialized object.

| Column                    | Type  | Example                         | Notes                                                        |
| ------------------------- | ----- | ------------------------------- | ------------------------------------------------------------ |
| label                     | text    | `2.m1.m4.4.4.1.16.4.1.1`        | Same as the order label (LMFDB format)                       |
| matrix_generators         | jsonb   | `[[[num_list, den], ...], ...]` | List of 2×2 matrices with Clifford-algebra entries, each entry as `[num_list, den]` |
| matrix_to_fpgroup         | jsonb   | `[[mat_json, word_seq], ...]`   | Dictionary mapping matrix keys to FP-group word sequences (as integer lists) |
| order                     | text    | `2.m1.m4.4.4.1.16.4.1.1`        | Label of the underlying order (LMFDB format)                 |
| relations                 | jsonb   | `[[3,3,3,3], ...]`              | Relations of the FP group as integer sequences (generators indexed ±1, ±2, …) |
| timing                    | text    | `12.3`                          | CPU time (seconds); stored as string                         |
| abelian_rank              | integer | `0`                             | Torsion-free rank of abelianization; `Multiplicity(AQInvariants(fp_group(PSL2O)), 0)` |
| cusp_representatives      | jsonb   | `[[[0,0],[0,0]], ...]`          | Serialized cusp representatives; encoded via `jsonify_cusp_sequence(cusps(PSL2O, fp_group(PSL2O)))` |
| homological_rank          | integer | `0`                             | `manin_rank - (num_cusps - 1)`; equals `abelian_rank` when the rank formula holds |
| manin_rank                | integer | `0`                             | `TorsionFreeRank` of the torsion-free Manin symbol module; `TorsionFreeRank(manin_symbols_tf(modular_symbols(fp_group, PSL2O)))` |
| num_cusps                 | integer | `1`                             | Number of cusps of PSL₂(O)\Hⁿ |
| torsion                   | jsonb   | `[6]`                           | Non-zero invariant factors of abelianization; empty list `[]` if torsion-free |
| fundamental_domain        | jsonb   | `\N`                            | **Deferred (issue #164).** PSL₂(O) fundamental domain cells as HypPolt Lorentz ray lists; each ray is a rational vector of length `dim(H)+1` |
| fundamental_domain_infty  | jsonb | `\N`                            | **Deferred (issue #164).** Stab(∞) fundamental domain cells as TorPol inequality lists |
| side_pair                 | jsonb | `\N`                            | **Deferred (issue #164).** PSL₂(O) side pairings as `[[matrix_json, [src_facet_idx, tgt_facet_idx]], ...]` over a globally-indexed facet list |
| side_pair_infty           | jsonb | `\N`                            | **Deferred (issue #164).** Stab(∞) side pairings as `[[cell_json, matrix_json, cell_json], ...]` triples |
| betti_numbers             | jsonb | `\N`                            | **Deferred (issue #164).** Rational Betti numbers of PSL₂(O)\Hⁿ* (Satake compactification); `[b_0, b_1, ..., b_n]` |
| volume                    | text  | `\N`                            | **Deferred (issue #164).** Hyperbolic covolume of PSL₂(O); stored as string for exact rational or decimal representation |

---

## Gamma0 Subgroups

The Magma type is `LMFDBGrpSL2CliffGamma0`. Represents Γ₀(α) ⊂ SL₂(O).

**Storage (current v2 scheme):** One file per object at `DATA/gamma0/<order_label>/<gamma0_label>` (e.g. `DATA/gamma0/2.1.m4.vtir6/2.1.m4.vtir6.2LXCx`). Each file contains exactly **one line** — the complete serialized object.

**Storage (old scheme, deprecated):** All Γ₀ objects for a given order were appended as multiple lines to `DATA/gamma0/<order_label>`, one line per object.

| Column                       | Type    | Example                   | Notes                                                                                                  |
| ---------------------------- | ------- | ------------------------- | ------------------------------------------------------------------------------------------------------ |
| abelianization               | jsonb   | `[2, 0]`                  | Invariant factors of the abelianization of Γ₀(α); `[0]` indicates a free factor                       |
| defining_element             | jsonb   | `[[[num_list,den], ...]]` | The matrix α defining Γ₀(α), as a 2×2 Clifford-algebra matrix                                         |
| defining_element_label       | text    | `vtir6`                   | Base-62 hash of the defining matrix                                                                    |
| fp_coset_representatives     | jsonb   | `[[1,2,-1], ...]`         | Right coset representatives as integer sequences in the ambient SL₂(O) FP group                       |
| fp_generators                | jsonb   | `[[1,3], ...]`            | **TRASH FIELD — do not use for downstream computation.** Historically: generators of Γ₀(α) as integer sequences in the ambient SL₂(O) FP group. Known to be inconsistent with `matrix_generators` for some entries (e.g. composite-pdet Case B under the pre-#189 code path). The field is still written by the bomb for backwards compatibility but should not be trusted. Consumers needing FP-word generators must reconstruct from `matrix_generators` via `matrix_to_fp_element(SL2O, m : group := "psl2")`. |
| index                        | integer | 6                         | Index [SL₂(O) : Γ₀(α)]                                                                                |
| label                        | text    | `2.m1.m4.4.4.1.16.4.1.1.2LXCx` | `<order_label_lmfdb>.<defining_element_hash>` (`create_lmfdb_object` uses the LMFDB order label) |
| level_norm                   | integer | 4                         | The pseudodeterminant of α (or its inverse); loosely the "level" |
| matrix_coset_representatives | jsonb   | `[[[num_list,den], ...]]` | Coset representatives as 2×2 Clifford-algebra matrices                                                 |
| matrix_generators            | jsonb   | `[[[num_list,den], ...]]` | Generators of Γ₀(α) as 2×2 Clifford-algebra matrices                                                  |
| order                        | text    | `2.m1.m4.4.4.1.16.4.1.1` | Label of the underlying order O (LMFDB format)                                                         |
| rank                         | integer | 1                         | Torsion-free rank of the abelianization of Γ₀(α)                                                      |
| relations                    | jsonb   | `[[3,-2,1], ...]`         | Relations of Γ₀(α) as FP group words (integer sequences)                                              |
| timing                       | text    | `5.2`                     | CPU time (seconds) to compute Γ₀(α); stored as string                                                 |

**Note:** The schema originally had a `torsion` column. This is now stored as `abelianization` (full invariant factors) with the free part recoverable from `rank`.

---

## Low Index Subgroups

The Magma type is `LMFDBPSL2GrpCliffSub`. Unified type replacing `LMFDBGrpSL2CliffGamma0`. Groups must be in Schreier form (via `schreier_present_sub`) before labeling or serialization.

**Storage:** One file per subgroup at `DATA/subgroups/<order_label>/<subgroup_label>.txt`. Each file contains exactly **one line** — the complete serialized object.

| Column                       | Type    | Example                                                | Notes                                                                                          |
| ---------------------------- | ------- | ------------------------------------------------------ | ---------------------------------------------------------------------------------------------- |
| abelian_rank                 | integer | `1`                                                    | Free rank of abelianization (`Multiplicity(AQInvariants, 0)`)                                 |
| coset_table                  | text    | `"1,3,2;1,2,3"`                                        | Canonical minimized coset-action tuple; see `jsonify_coset_table` in `package-LMFDB.mag`      |
| cusp_representatives         | jsonb   | `[[[0,0,0,0],1],[[0,1,2,0],2],...]`                   | Serialized cusps via `jsonify_cusp_sequence`; ∞ encoded as `[[0...],[0...]]`                  |
| generators_fp                | jsonb   | `[[1,2,-1],[3]]`                                       | Schreier generators as word lists in `fp_group(PSL2O)`                                        |
| generators_matrix            | jsonb   | `[[[...],[...]],...]`                                  | Clifford 2×2 matrices for each generator                                                       |
| homological_rank             | integer | `1`                                                    | From `relative_h1(PSL2O, Image(incl))`                                                        |
| index                        | integer | `6`                                                    | `Index(psl2, Image(incl))`                                                                     |
| involutions                  | jsonb   | `["adj","xy*adj"]`                                     | Names of contravariant involutions preserving this subgroup; subset of `["adj","x*adj","y*adj","z*adj","xy*adj","xz*adj","yz*adj","xyz*adj"]` (x=cartan_involution, y=prime, z=tprime); computed by `get_invariant_involutions(PSL2O, PSigma, gen_mats)` in `package-LMFDB.mag` |
| known_conjugate_intersection | jsonb   | `["2.1.m4.vtir6.2.aB3","[[...]]"]`                    | `[sigma_label, jsonify(alpha)]` or `[]` if not a known CI                                     |
| known_gamma0_level           | text    | `"[[...]]"`                                            | `SaveJsonb(jsonify_matrix(alpha))` or `""` if not a known Gamma0                              |
| known_level_pdet             | jsonb   | `[2,1]`                                                | `[numerator, denominator]` of `pdet(alpha)`; `[0,1]` if not a Gamma0                          |
| label                        | text    | `2.1.m4.1.2.1.1.2.1.1.6.2e3-1.a`                      | `<order_label>.<index>.<prelabel>.<ordinal>`; see label scheme below                           |
| low_index_number             | integer | `0`                                                    | Position in `LowIndexSubgroups` output; `0` if unknown                                        |
| manin_rank                   | integer | `2`                                                    | `TorsionFreeRank(manin_symbols_tf(MS))`                                                        |
| num_cusps                    | integer | `3`                                                    | `#cusps(PSL2O, Image(incl))`                                                                   |
| order                        | text    | `2.1.m4.1.2.1.1.2.1.1`                                | Label of the underlying Clifford order O (LMFDB format)                                        |
| prelabel                     | text    | `"2e3-1"`                                              | Cycle-structure pre-label; see `get_prelabel` in `package-LMFDB.mag`                          |
| provisional_ordinals         | jsonb   | `["a"]`                                                | List of ordinal letters assigned to this subgroup in its (index, prelabel) bucket             |
| relations                    | jsonb   | `[[1,2,-1,-2]]`                                        | FP relations via `jsonify_relations(pres)`                                                     |
| right_transversal_fp         | jsonb   | `[[],[1],[-2],...]`                                    | Right transversal as word lists in `fp_group(PSL2O)`                                          |
| right_transversal_matrix     | jsonb   | `[[[...],[...]],...]`                                  | Clifford 2×2 matrices for each transversal element                                             |
| timing                       | text    | `"12.3s"`                                              | Wall-clock timing; `" "` if not recorded                                                       |
| torsion                      | jsonb   | `[2,3]`                                                | Torsion invariants of abelianization (integers > 0)                                            |
| modular_symbols_labels       | jsonb   | `["2.1.m4.1.2.1.1.2.1.1.6.2e3-1.a.eig1"]`             | Labels of modular forms (eigenspaces) attached to this subgroup; `[]` if not yet computed      |

**Label scheme:** `<order_label>.<index>.<prelabel>.<ordinal>`

- **prelabel** (`get_prelabel` in `package-LMFDB.mag` ~line 1801): cycle-structure string for the coset action of the ambient generators on cosets of H. Each generator maps to a string of the form `{len}e{count}` (e.g., `2e3` = three 2-cycles), fixed points omitted; generators joined by `-`; identical consecutive entries run-length encoded. Conjugacy-invariant. Example: `2e3-1` means g₁ has three 2-cycles (and fixes the rest), g₂ acts as the identity.
- **ordinal** (letter `a`, `b`, ..., `aa`, `ab`, ...): disambiguates subgroups in the same `(index, prelabel)` bucket. Assigned in `coset_table` sort order within the bucket (see `assign_provisional_ordinals` in `package-LMFDB.mag` ~line 1875).
- **coset_table** (`jsonify_coset_table` in `package-LMFDB.mag` ~line 1868): canonical (greedy-minimized) coset-action tuple encoded as a comma-separated one-line string with `;` between generators. Two conjugate subgroups produce identical `coset_table` strings. Computed by `minimize_coset_tuple` → `canonical_tuple_string` (Adam's algorithm, `package-LMFDB.mag` ~lines 1503–1839).
- **provisional_ordinals**: list of all ordinals that have ever been assigned to this subgroup (across relabeling runs). Usually `["a"]`; grows if the bucket is re-sorted.

---

## Modular Forms (CBMF Γ₀ Eigenforms)

The Magma type is `LMFDBCBMFGamma0Eigenform`. Represents a Hecke eigenform (cusp or Eisenstein) on a Γ₀(α) subgroup. One object per eigenspace. Implemented in issue #202; label assignment in issues #200–#201; column registration in #205; schema wire-up in #206.

**Storage:** One file per eigenform at `DATA/cbmf_gamma0_eigenforms/<order_label>/<eigenform_label>` (e.g. `DATA/cbmf_gamma0_eigenforms/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1-2.1-a`). Each file contains exactly **one line** — the complete serialized object.

| Column                   | Type    | Example                               | Notes                                                                                                                                           |
| ------------------------ | ------- | ------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| hecke_eigs               | jsonb   | `[[2],[-2],[6]]`                      | Hecke eigenvalue coefficient vectors, one per prime in `hecke_primes`; each sub-list gives coefficients over the Hecke field basis                |
| hecke_eigs_dict          | jsonb   | `{"\"2.1\"": [2,-2,6]}`              | Map from SNF-label string to flat eigenvalue coefficient vector                                                                                  |
| hecke_field_label        | text    | `""`                                  | LMFDB label of the Hecke eigenvalue field; empty string when the field is Q                                                                     |
| hecke_field_poly         | jsonb   | `[0,1]`                               | Minimal polynomial of the Hecke field generator over Q as integer coefficient list `[a₀, a₁, ..., aₙ]`; `[0,1]` (i.e. x) means the field is Q  |
| hecke_galois_group_label | text    | `""`                                  | LMFDB label of the Galois group of the Hecke field; empty string when the field is Q                                                            |
| hecke_primes             | jsonb   | `[2,3,5]`                             | List of Hecke prime norms (pseudodeterminants) used to compute eigenvalues                                                                      |
| hecke_ring_index         | integer | `1`                                   | Index of the Hecke ring in the full ring of integers of the Hecke field                                                                         |
| label                    | text    | `2.1.m4.1.2.1.1.2.1.1-2.1-a`         | `<subgroup_label>-<suffix>` where suffix is `a/b/.../z/aa/...` for cusp forms and `e1/e2/...` for Eisenstein forms                              |
| lmfdb_associated_objects | jsonb   | `[]`                                  | List of associated LMFDB object labels; empty until cross-links are resolved                                                                    |
| order                    | text    | `2.1.m4.1.2.1.1.2.1.1`               | Label of the underlying Clifford order O (LMFDB format)                                                                                         |
| timing                   | text    | `0.5`                                 | CPU time (seconds) to compute; stored as string; `" "` if not recorded                                                                         |

**Label scheme:** `<subgroup_label>-<suffix>` where `<subgroup_label>` is the full `LMFDBPSL2GrpCliffSub` label and `<suffix>` is assigned by `assign_eigenform_suffixes` (bijective base-26 for cusp forms, `e1/e2/...` for Eisenstein).

---

## Modular Forms (CBMF Sub-Eigenforms)

The Magma type is `LMFDBCBMFSubEigenform`. Represents a Hecke eigenform (cusp or Eisenstein) on a low-index subgroup Σ ≤ PSL₂(O) (not necessarily a Γ₀ subgroup). One object per eigenspace. Scaffolded in issues #208–#209; column registration in #211; schema wire-up in #212.

**Storage:** One file per eigenform at `DATA/cbmf_sub_eigenforms/<order_label>/<eigenform_label>` (e.g. `DATA/cbmf_sub_eigenforms/2.1.m4.1.2.1.1.2.1.1/2.1.m4.1.2.1.1.2.1.1-2.1-a`). Each file contains exactly **one line** — the complete serialized object.

| Column                   | Type    | Example                               | Notes                                                                                                                                           |
| ------------------------ | ------- | ------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| hecke_eigs               | jsonb   | `[[2],[-2],[6]]`                      | Hecke eigenvalue coefficient vectors, one per prime in `hecke_primes`; each sub-list gives coefficients over the Hecke field basis                |
| hecke_eigs_dict          | jsonb   | `{"\"2.1\"": [2,-2,6]}`              | Map from SNF-label string to flat eigenvalue coefficient vector                                                                                  |
| hecke_field_label        | text    | `""`                                  | LMFDB label of the Hecke eigenvalue field; empty string when the field is Q                                                                     |
| hecke_field_poly         | jsonb   | `[0,1]`                               | Minimal polynomial of the Hecke field generator over Q as integer coefficient list `[a₀, a₁, ..., aₙ]`; `[0,1]` (i.e. x) means the field is Q  |
| hecke_galois_group_label | text    | `""`                                  | LMFDB label of the Galois group of the Hecke field; empty string when the field is Q                                                            |
| hecke_primes             | jsonb   | `[2,3,5]`                             | List of Hecke prime norms (pseudodeterminants) used to compute eigenvalues                                                                      |
| hecke_ring_index         | integer | `1`                                   | Index of the Hecke ring in the full ring of integers of the Hecke field                                                                         |
| label                    | text    | `2.1.m4.1.2.1.1.2.1.1-2.1-a`         | `<subgroup_label>-<suffix>` where suffix is `a/b/.../z/aa/...` for cusp forms and `e1/e2/...` for Eisenstein forms                              |
| lmfdb_associated_objects | jsonb   | `[]`                                  | List of associated LMFDB object labels; empty until cross-links are resolved                                                                    |
| order                    | text    | `2.1.m4.1.2.1.1.2.1.1`               | Label of the underlying Clifford order O (LMFDB format)                                                                                         |
| timing                   | text    | `0.5`                                 | CPU time (seconds) to compute; stored as string; `" "` if not recorded                                                                         |

**Label scheme:** `<subgroup_label>-<suffix>` where `<subgroup_label>` is the full `LMFDBPSL2GrpCliffSub` label and `<suffix>` is assigned by `assign_eigenform_suffixes` (bijective base-26 for cusp forms, `e1/e2/...` for Eisenstein).

---

## Hecke Packets (Γ₀ Abelianization)

The Magma type is `LMFDBGamma0HeckePacket`. It records Hecke operators on the
torsion-free abelianization of Γ₀(α), computed by the fast stored-transversal
route. This is a Hecke-module packet record, not a scalar CBMF eigenform record;
non-split eigenspaces are recorded with their dimensions instead of being forced
into `DATA/cbmf_gamma0_eigenforms/`.

**Storage:** One file per Γ₀(α) at `DATA/hecke_gamma0_abelianization/<order_label>/<gamma0_label>`.
Legacy `.json` checkpoint files may coexist in the same directory; the flat
files are the LMFDB object format.

| Column                   | Type    | Notes |
| ------------------------ | ------- | ----- |
| ab_rank                  | integer | Torsion-free rank of the Γ₀(α) abelianization |
| charpolys                | jsonb   | List of `{prime, coefficients}` records; rational coefficients are `[num, den]` |
| common_eigenspace_dims   | jsonb   | Dimensions from `CommonEigenspaces` for the computed Hecke operators |
| eigenpackets             | jsonb   | List of `{dimension, hecke_eigs}` records; eigenvalues align with `hecke_primes` |
| gamma0_label             | text    | The Γ₀(α) label; equal to `label` for this type |
| hecke_prime_bound        | integer | Prime bound used to derive the good primes unless explicitly overridden |
| hecke_primes             | jsonb   | Good rational primes used, i.e. primes not dividing `pdet` |
| index                    | integer | Index `[SL₂(O):Γ₀(α)]` |
| label                    | text    | The Γ₀(α) label |
| operator_metadata        | jsonb   | Per-prime metadata `{prime, seconds, relative_degree, ambient_delta_degree}` |
| operators                | jsonb   | Per-prime Hecke matrices on abelianization, entries encoded as `[num, den]` |
| order                    | text    | Label of the underlying Clifford order O |
| pdet                     | integer | Pseudodeterminant of α |
| status                   | text    | `split` or `not_split_p_le_<bound>` |
| timing                   | text    | Timing summary string |

The dispatcher step is `hecke-gamma0-ab`. It calls
`hecke_operator_gamma0_fast_stored_delta`, using stored right transversals for
the base Γ₀ and for Γ₀(diag(1,p)).

---

## Order SNFs (LMFDB type, #301)

**Status: package-side type + IO + dispatcher integration merged (PR1 @ `3fd580b`, PR2 @ `8c67318`).** Full database wiring (db_schema_staging.sql, db_schema_lmfdb.sql, db_load.py, db_migrate.py) is intentionally deferred to the promotion PR. Dispatcher (`dispatch-enum.mag`) uses this cache layer as of PR2.

The Magma type is `LMFDBOrderSnfs`. It wraps the two `AssociativeArray`s returned by `snfs_up_to(O, pdet_max)` (`snfs_by_det` keyed by pdet, `snf_collisions` keyed by canonical SNF) in a jsonify-based serialization that natively handles half-integer Hurwitz entries (#304). One file per order (latest `pdet_max`).

**Storage:** `DATA/order_snfs/<order_label>` — single line, `|`-delimited per `LMFDBOrderSnfs_ATTRS`.

| Column          | Type    | Notes                                                                                                                          |
| --------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------ |
| label           | text    | The order's LMFDB label (equal to `get_label(O)`)                                                                              |
| pdet_max        | integer | Pseudodeterminant bound used to populate this record                                                                            |
| snf_collisions  | jsonb   | Serialized `snf_collisions` AssocArray (D → SeqEnum<6-tup>); list of `[jsonify_matrix(D), [[m1,…,m6], …]]` entries              |
| snfs_by_det     | jsonb   | Serialized `snfs_by_det` AssocArray (pdet → SeqEnum[AlgMatElt]); list of `[pdet_int, [jsonify_matrix(M), …]]` entries           |
| timing          | text    | Wall time string                                                                                                                |

**Label scheme:** `label = get_label(O)` exactly. One record per order at the active `pdet_max`. If later policy wants per-(order, pdet_max) granularity in the storage path, the layout extends to `DATA/order_snfs/<order_label>/<pdet_max>`; for now, a single record is sufficient.

**Remaining promotion gates** (see issue #301):
- `make-orders.mag` integration to populate at order-creation time
- Full `update-schema` invocation wiring db_schema_staging.sql, db_schema_lmfdb.sql, db_load.py, db_migrate.py
- Migration script for existing `DATA/snfs/<order>.<pdet_max>` legacy cache files (`magma/make/one-offs/migrate-order-snfs-301.mag`)

---

## Label Scheme

### Clifford Algebra
`<dim>.<form_label>` where `form_label` encodes the diagonal entries of the Gram matrix in base 62.

### Lattice sublabels (helpers used inside order labels)
`get_label0(L::Lat)` → `<det>.<level>.<class_number>`
`get_label(L::Lat)`  → `<rank>.<det>.<level>.<class_number>`

Both require an integral lattice. Use `lmfdb_make_integral` (private helper in `package-LMFDB.mag`) to scale a rational Gram matrix to integers before calling.

### Order label
`<dim>.<form_label>.<disc_prefix><abs_disc>.<vec_det>.<vec_lvl>.<vec_cls>.<ord_det>.<ord_lvl>.<ord_cls>.<N>`
- `vec_*`: `get_label0` of the integral vector lattice `vec(O : integral := true)`
- `ord_*`: `get_label0` of `lmfdb_make_integral(lattice(O))`
- `N`: 1-based index among maximal orders of the same algebra with the same prefix, sorted lex by basis coordinates

(Legacy hash-form order labels — the old `method := "legacy-01"` scheme — were removed in #252.)

### SNF matrix label
`get_label(O::CliffOrd, alpha::AlgMatElt)` → `<pdet>.<index>`
- `pdet` = pseudo-determinant of the diagonal matrix α (positive integer)
- `index` = 1-based position among `snf_reps(O, pdet)` sorted lex by basis coordinates

### Gamma0 label (new LMFDB intrinsic)
`get_label(PSL2O::GrpPSL2Cliff, alpha::AlgMatElt)` → `<order_lmfdb>.<pdet>.<index>`

### Low-index subgroup label
`<order_label>.<index>.<base62_hash>` (6 dot-components) — see `get_subgroup_label`.

### Base-62 encoding
Digits `0–9`, then `a–z`, then `A–Z`.



**Notes:**
- Old Gamma0 labels (`<order_label>.<matrix_hash>`) and low-index labels with base62 hash are no longer used.
- `is_finite_index_label` and `low_index_subgroup_label` intrinsics have been removed.
- Legacy `data-legacy-01/` subgroups have 19 fields (missing `coset_table`, `prelabel`, `provisional_ordinals`); use `relabel-subgroups-01.mag` to migrate.

## Database Pipeline Workflow

Data flows from Magma computation → flat files → PostgreSQL staging → LMFDB schema. The Python scripts in `magma/python/` implement each step. See `README.md` for setup instructions (PostgreSQL, psycopg2, Homebrew).

```
Magma make scripts
       │
       ▼
DATA/orders/<dim.form>          DATA/subgroups/<ord_label>/*.txt
DATA/sl2/<dim.form>             DATA/gamma0/<ord_label>/<gamma0_label>
       │                               │
       ▼                               ▼
 db_load.py --data-root ../DATA
       │
       ├─→ staging.orders_src
       ├─→ staging.sl2_src
       ├─→ staging.gamma0_src
       └─→ staging.subgroups_local   (or subgroups_upf for UPF server data)
                               │
                               ▼
               db_migrate.py --action populate_ledger
                               │  writes migration.ledger rows (status='pending')
                               ▼
               db_migrate.py --action promote_to_lmfdb
                               │  SELECT DISTINCT ON (label) from staging → INSERT lmfdb.*
                               │  respects FK order: orders → sl2 → gamma0 → subgroups
                               ▼
               lmfdb.clifford_orders
               lmfdb.clifford_sl2
               lmfdb.clifford_gamma0
               lmfdb.clifford_subgroups
```

### Column format

All flat files use the psycodict convention: pipe-delimited (`|`), `\N` for NULL, `t`/`f` for boolean. Columns appear in alphabetical order of the `*_ATTRS` list in `package-LMFDB.mag`. The column named `order` in Magma is stored as `order_label_old` in staging (SQL reserved word) and as `order_label` in the lmfdb schema.

### Skills

- `/textfile-to-database` — run the full load → ledger → promote pipeline
- `/database-to-lmfdb-object` — restore an LMFDB wrapper object from the lmfdb schema
- `/database-to-magma` — restore a native Magma object from the lmfdb schema
