# DESIGN: Fast Gamma0 presentation recompute from the stored transversal (hecke#335, he-02wt)

Status: DESIGN ONLY — no code in this document has been run. The follow-on
implementer builds strictly from this spec.

## 0. Problem statement

The #335 sweep (`magma/make/one-offs/make-repair-gamma0-generators.mag`) emits
two lists of items whose generator permutation the solver could NOT recover:

- `logs/recompute-iq-list.txt` (dim-2 orders, labels start `2.`)
- `logs/defer-quaternionic-list.txt` (dim-3 orders, labels start `3.`)

The current fallback is `Gamma0_fp(SL2O, D : redo := true)`, which re-runs the
FULL pipeline. With `redo := true` every fast path is disabled
(`package-grpcliff.mag:1674` and `:1690` both guard with `not redo`, and the
skip at `:1822` requires `not redo`), so the rs_fp branch executes:

1. `coset_table(sl2_quo, test : limit := 10^6)` at `package-grpcliff.mag:1595`
   — Todd-Coxeter-style BFS **re-enumerating the coset transversal**, where
   each membership test (`:1593`) multiplies out an ENTIRE fp word into a
   matrix (`&*[fp_element_to_matrix(...)]`). Word lengths grow with the
   enumeration; this is the dominant >1800s cost.
2. `get_subgroup_label(PSL2O, pres1, incl1)` at `package-grpcliff.mag:1906`
   — Schreier-based, known-expensive (never call inside recompute; see the
   label-design memory note).
3. `presentation(...)` + `Simplify` + `SimplifyLength` — comparatively cheap.

The expensive artifact of step 1 — the right transversal — is **already stored
in every record** as `matrix_coset_representatives`. This design rebuilds ONLY
the presentation (generators + relations) from the stored transversal, never
re-enumerating it and never calling `Gamma0_fp` or `get_subgroup_label`.

## 1. Stored-record inventory (what we have on disk)

Record type `LMFDBGrpSL2CliffGamma0` (`package-LMFDB.mag:56-104`), 17
pipe-separated fields in sorted attr order (all 1152 local records are
17-field; the 14-field legacy shape is handled by `load_lmfdb_gamma0`
`package-LMFDB.mag:375-394` but none exist locally):

`abelianization | defining_element | defining_element_label |
fp_coset_representatives | fp_generators | homological_rank | index | label |
level_norm | manin_rank | matrix_coset_representatives | matrix_generators |
num_cusps | order | rank | relations | timing`

Confirmed identifications (Q4 of the brief):

- **`matrix_coset_representatives` IS the cached transversal.**
  `create_lmfdb_object(SL2O, alpha)` at `package-LMFDB.mag:2619-2631` sets
  `reps_mat := SL2O`gamma0fp_dict[alpha]["right_transversal_matrix"]` and
  serializes it via `jsonify_matrix_list`. `load_Gamma0_fp`
  (`package-LMFDB.mag:2901`) dejsonifies `matrix_coset_representatives` back
  into `d_entry["right_transversal_matrix"]`. Same object, JSON round trip.
- Every writer path stores the transversal with the **identity matrix in
  position 1**: rs_fp path (`transversal := [<g.0,[]>]` seed,
  `package-magma-fixes.mag:141`), Case A conjugation (`L^-1 * I * L = I`,
  `package-grpcliff.mag:1688`), Case B (`T3 := [mat_gens[1]^0]`,
  `package-grpcliff.mag:2184`). The design still asserts this (§3 step 2).
- `index` field = `#T` (`package-LMFDB.mag:2621`).
- `defining_element` = jsonified alpha, parse with
  `dejsonify_matrix(cl_mag, g0`defining_element)` then coerce into
  `MatrixAlgebra(cl_mag, 2)` — exactly the pattern at
  `package-certify.mag:2192-2193`.
- `fp_generators` / `relations` load as plain nested integer sequences
  (`LoadAttr`, used directly by `_gamma0_from_record`,
  `package-certify.mag:373-384`); `matrix_generators` /
  `matrix_coset_representatives` are jsonb needing
  `dejsonify_matrix_list(cl_mag, ...)`.

## 2. The fast path — exact call sequence (Q1, Q2)

This is precisely the production **Case B pipeline** of `Gamma0_fp`
(`package-grpcliff.mag:1770-1801`), minus the intersection step, with the
stored transversal substituted for `T3`. Every intrinsic below already exists.

Let `SL2O` be the loaded `clifford_bianchi_group(order_label)`, `label` the
item, `fpath := get_lmfdb_gamma0_path(O) * label`.

```
// (a) READ — exact file, no label re-resolution
g0   := read_lmfdb_gamma0(fpath : single := true)[1];     // package-LMFDB.mag:525
D    := M2 ! [Dg[i][j] : i,j] where Dg := dejsonify_matrix(cl_mag, g0`defining_element);
T    := dejsonify_matrix_list(cl_mag, g0`matrix_coset_representatives);
n    := g0`index;   assert #T eq n;

// (b) MEMBERSHIP TEST (matrix level) — Q2
mem0 := Gamma0_mat_test(SL2O, D);                          // package-grpcliff.mag:1956
//   func<m | forall{r : r in Eltseq(D^-1*m*D) | r in ord}>
//   NOTE (§5): for large n use the optimized inline variant, which hoists D^-1.

// (c) COSET TABLE FROM THE STORED TRANSVERSAL — the step that replaces TC
ct := coset_table(SL2O, D, T);                             // package-grpcliff.mag:2159
//   = coset_table(SL2O, right_transversal_rep_func(SL2O, D, T), T)   (:2146-2163)
//   ct[j](i) = k  <=>  T[i] * mat_gens[j] * T[k]^-1 in Gamma0(D).
//   ng := #matrix_generators(SL2O) permutations; NO enumeration — T is given.
//   For large n substitute the optimized local builder of §5 (same output).

// (d) SCHREIER TRANSVERSAL WORDS + PATHS — purely combinatorial, zero tests
tv := intersection_transversal_paths(SL2O, ct, n);         // package-grpcliff.mag:2223
//   BFS on the coset graph rooted at coset 1; returns [<sl2 word, path>].
//   Despite the name it only needs (ct, n) — nothing intersection-specific.

// (e) REIDEMEISTER-SCHREIER ON THE KNOWN TABLE — the fast presentation
sl2    := sl2_fp(SL2O);                                    // package-grpcliff.mag:1550
mem_fp := func<w | mem0(fp_element_to_matrix(SL2O, w))>;   // word-level test for (f)
H, H_to_sl2, _ := presentation(sl2, ct, tv, mem_fp);       // package-magma-fixes.mag:338
//   #ct = ng, so presentation() appends inverse rows itself (:358).

// (f) SIMPLIFY — verbatim from Case B, package-grpcliff.mag:1788-1800
sg, sgto := Simplify(H);
lg, lgto := SimplifyLength(sg);
incl_imgs := [H_to_sl2(sgto(lgto(lg.i))) : i in [1..Ngens(lg)]];   // indexed! (:1797)
incl      := hom<lg -> sl2 | incl_imgs>;
gmats     := [fp_element_to_matrix(SL2O, incl(lg.i)) : i in [1..Ngens(lg)]];
```

Why (c) is cheap where `redo` is catastrophic: the `redo` path's test
(`package-grpcliff.mag:1593`) evaluates a growing **fp word** into a matrix on
every probe during enumeration; here every probe is a constant-cost 2x2
Clifford-matrix product against an already-known list. No Todd-Coxeter, no
transversal discovery, no `get_subgroup_label`.

Validity of (d)'s positive-generators-only BFS: each `ct[j]` is a permutation
of a finite set, so the semigroup it generates equals the group it generates
(inverse = positive power); the orbit of 1 under positive edges covers all n
cosets. This is the same guarantee Case B production relies on.

## 3. Assertions during the build (cheap, all mandatory)

1. `assert #T eq g0`index;`
2. `assert mem0(T[1]);` — coset 1 must be the subgroup coset (root of tv and
   of `presentation`'s `rewrite`). If it fails, find the unique `p` with
   `mem0(T[p])` and swap `T[1] <-> T[p]` **in memory only** (disk field
   untouched; the presentation does not depend on T's stored order).
3. `assert #matrix_generators(SL2O) eq Ngens(sl2);` and
   `assert forall{j : j in [1..Ngens(sl2)] | matrix_generators(SL2O)[j] eq fp_element_to_matrix(SL2O, sl2.j)};`
   — pins the `ct`-column ↔ `sl2.j` correspondence that (d)/(e) assume
   (production Case B assumes the same). If this ever fails, build `ct` from
   `gen_mats := [fp_element_to_matrix(SL2O, sl2.j) : j]` with the §5 local
   builder instead of `matrix_generators(SL2O)`.
4. `assert IsSatisfied(Relations(sl2), ct);` — ct is a genuine G-action
   (same check as `package-grpcliff.mag:1596`, O(#rels * n), cheap).
5. Implicit: `Sn ! row` inside `coset_table` fails on non-bijective rows, and
   `right_transversal_rep_func` errors if some product has no representative —
   together these certify T is a genuine right transversal without running the
   O(n^2) `is_right_transversal` pre-check (skip it; optionally spot-check
   cond1 on ~10% of pairs per the spot-check heuristic for the first item
   processed per order).
6. `presentation()`'s internal asserts (`package-magma-fixes.mag:365,379`)
   check every Schreier generator lies in the subgroup and the trivial-gen
   bookkeeping is consistent — leave them on.
7. Invariant cross-checks after (f):
   `A := AbelianQuotient(lg);`
   `assert Invariants(A) eq [Integers()!x : x in g0`abelianization];`
   `assert TorsionFreeRank(A) eq g0`rank;`
   These are presentation-independent group invariants computed from the
   ORIGINAL (pre-bug) group object at write time
   (`package-LMFDB.mag:2610-2612`), so they are trustworthy ground truth.

## 4. Index-order guarantee and the write path (Q3, Q4)

**Q3 — is `presentation()` index-aligned?** Yes, by construction:
`pres := quo<FreeGroup(#schreier_gens) | ...>` (`package-magma-fixes.mag:407`)
makes `pres.i` correspond to `schreier_gens[i]`, and
`pres_to_h := hom<pres -> G | schreier_gens>` (`:410`) maps `pres.i` to
`schreier_gens[i]` (a hom built from a SeqEnum is index-aligned).
`Relations(pres)` are words in `pres.i`. The alignment survives
`Simplify`/`SimplifyLength` **only if every downstream extraction iterates
`lg.i, i in [1..Ngens(lg)]`** — which is exactly what step (f) does, copied
verbatim from the already-#335-hardened Case B code
(`package-grpcliff.mag:1796-1800`). `Generators(...)` must not appear
anywhere in the implementation (grep the finished script for `Generators(`
as a review gate; the only acceptable hits are comments).

**Serialization** — mutate the in-hand record (same pattern as
`repair_gamma0_generators` steps 6-7, `package-certify.mag:2216-2224`), never
`create_lmfdb_object` (it re-derives `label` via `get_gamma0_label`, which for
label-drifted records (he-rujz) can address the SIBLING file, and it reads
from `gamma0fp_dict` which we are not populating):

```
g0`fp_generators     := [Eltseq(sl2 ! incl(lg.i)) : i in [1..Ngens(lg)]];
g0`relations         := [Eltseq(LHS(r)*RHS(r)^-1)  : r in Relations(lg)];
g0`matrix_generators := jsonify_matrix_list(cl_mag, gmats);
// gmats := [fp_element_to_matrix(SL2O, incl(lg.i)) : i in [1..Ngens(lg)]]  (step f)
write_lmfdb_gamma0(g0 : overwrite := true, timing := g0`timing);
```

- `fp_generators` / `relations` are assigned as plain nested int sequences —
  the same shapes `create_lmfdb_object` writes (`package-LMFDB.mag:2603,2609`)
  and `load_lmfdb_gamma0` reads back.
- `matrix_generators` gets `jsonify_matrix_list` (matching
  `package-certify.mag:2221`). Do NOT call `SaveJsonb` yourself — `SaveAttr`
  encodes during `SaveLMFDBObject` (double-encoding corrupted DATA once,
  issue #174).
- **Untouched fields**: `abelianization`, `defining_element`,
  `defining_element_label`, `fp_coset_representatives`, `homological_rank`,
  `index`, `label`, `level_norm`, `manin_rank`,
  `matrix_coset_representatives`, `num_cusps`, `order`, `rank`. They ride
  along in `g0` unmodified; `SaveLMFDBObject` (`package-IO.mag:390-414`)
  serializes attribute-by-attribute in sorted order and is order-preserving on
  sequences — it cannot re-permute generator lists (no set-hash iteration
  anywhere in the save path; the #335 bug lived in the *construction* of the
  lists, which we now do with `lg.i`).
- `write_lmfdb_gamma0` v2 (`package-LMFDB.mag:758-776`) writes to
  `get_lmfdb_gamma0_path(X)` = `DATA/gamma0/<X`order>/<X`label>` — the
  record's OWN stored label, so no drift; atomic tmp+mv via `print_file`
  (`:667-680`).
- Pass `timing := g0`timing` explicitly: the default `timing := " "` clobbers
  the stored compute-time string (`Y`timing := timing` at `:763`).
- After the write, evict stale cache entries exactly like
  `package-certify.mag:2229-2238`: `Remove(~SL2O`gamma0fp_dict, alpha_can)`
  and `Remove(~SL2O`gamma0fp_dict, D)` where
  `alpha_can, _, _ := smith_normal_form_canonical(D, O)`.

## 5. Optimized local ct builder (required for quaternionic, recommended everywhere)

The stock chain `coset_table(SL2O, D, T)` →
`right_transversal_rep_func(SL2O, Gamma0_mat_test(SL2O, D), T)` is correct but
has three per-probe inefficiencies that matter at n^2 scale
(total probes ≈ n^2 * ng / 2):

- `Gamma0_mat_test`'s closure recomputes `alpha^-1` on EVERY call
  (`package-grpcliff.mag:1960`);
- `right_transversal_rep_func`'s scan recomputes `B^-1` for every candidate
  (`package-grpcliff.mag:2129`);
- `coset_table` then re-finds the returned matrix's position with
  `Index(T, ...)` — a second O(n) scan of matrix equalities
  (`package-grpcliff.mag:2155`).

The implementer writes ONE local function in the one-off script (not a package
change) with identical output contract to `coset_table(SL2O, D, T)`:

```
function build_ct_from_transversal(SL2O, D, T)   // returns SeqEnum[GrpPermElt], len ng
    ord      := clifford_order(SL2O);
    mat_gens := matrix_generators(SL2O);          // after §3 assert 3
    n  := #T;  ng := #mat_gens;  Sn := SymmetricGroup(n);
    Dinv  := D^-1;
    Right := [T[k]^-1 * D : k in [1..n]];         // n inversions+mults, ONCE
    rows := [];
    for j in [1..ng] do
        row := [Integers() | 0 : i in [1..n]];
        for i in [1..n] do
            left := Dinv * T[i] * mat_gens[j];    // 2 mults, once per (i,j)
            for k in [1..n] do                    // scan: 1 mult + integrality
                X := left * Right[k];             //   per candidate
                ok := true;
                for r in Eltseq(X) do             // early exit on first
                    if not r in ord then ok := false; break; end if;   // non-integral entry
                end for;
                if ok then row[i] := k; break; end if;
            end for;
            error if row[i] eq 0, "stored transversal invalid at", i, j;
        end for;
        Append(~rows, Sn ! row);
    end for;
    return rows;
end function;
```

(Identity `mem0(T[i]*g_j*T[k]^-1)` ⟺ `D^-1 T[i] g_j T[k]^-1 D` integral
⟺ `(D^-1 T[i] g_j) * (T[k]^-1 D)` integral — pure refactoring of the same
predicate, no math change. Use a manual for-loop, not `exists{...}`, per the
issue-#265 crash note at `package-magma-fixes.mag:236-244`.)

Cross-validation requirement: on ONE small item (n ≤ ~200), assert
`build_ct_from_transversal(SL2O, D, T) eq coset_table(SL2O, D, T)` before
trusting the local builder for the sweep.

Similarly, for n > ~10^4, replace `mem_fp`'s use of `fp_element_to_matrix`
with a local uncached word→matrix product over precomputed
`gen_mats`/`gen_inv_mats`: `fp_element_to_matrix` memoizes EVERY queried word
in `PSL2O`sl2quo_to_mat` (`package-grpcliff.mag:1163-1173`), and
`presentation()` tests ~n*2ng ≈ 500K distinct Schreier words at n=30720 —
hundreds of MB of pointless cache.

## 6. Verification after write (Q5)

Run BOTH certifiers against the freshly written file:

1. `certify_gamma0_stored_matrix_presentation(SL2O, label)`
   (`package-certify.mag:664`) — expected pass condition:
   `is_clean eq true`, `nfail eq 0`, `npass eq #Relations(lg)` (every stored
   relator evaluates to +-I directly on the stored matrix list, in stored
   order).
2. `certify_gamma0_presentation(SL2O, label)` (`package-certify.mag:437`) —
   expected `is_clean eq true`, `nfail eq 0`. This one rebuilds
   `quo<F|relations>` + inclusion from the record and checks relators through
   the indexed `incl(gamma0.i)` matrices — i.e. it certifies the
   fp_generators/relations/matrix_generators triple is mutually consistent in
   index order.

Both must pass or the driver hard-errors before moving to the next item
(mirror the belt-and-suspenders gate at
`make-repair-gamma0-generators.mag:325-328`). Plus the §3.7 abelianization
asserts BEFORE writing — a wrong-subgroup presentation (e.g. bad transversal)
is caught pre-write, not post-write.

Note the certifiers do NOT check the group equals Gamma0(D) — that is
guaranteed structurally: §3 asserts 2/4/5 certify (T, ct) is the genuine coset
action of Gamma0(D) on Gamma0(D)\SL2(O), and Reidemeister-Schreier on a
genuine coset table presents exactly the stabilizer of coset 1 = Gamma0(D).
The §3.7 invariant match is an independent end-to-end witness.

## 7. Quaternionic verdict (Q6)

**The same path works — nothing in §2 is dimension-specific.** The Case B
pipeline it copies already runs in production on dim-3 orders
(`intersection_data` + `presentation` over quaternionic Clifford matrices).

Cost model: the ct rebuild dominates at ≈ n^2 * ng / 2 probes, each one
2x2-Clifford-matrix multiply + early-exit integrality (§5). Local data
(`DATA/gamma0/`): dim-2 max index 6240 (2.3 order); dim-3 max 30720
(`3.1_1...24.1`), next 25600, 18720, 17568, 16000, ... with ng = 8 for 3.1_1.

- dim-2 worst (n = 6240, ng ≈ 4-5): ~5*10^7 probes — minutes. The whole
  recompute-iq bucket is a same-day single run.
- dim-3 worst (n = 30720, ng = 8): ~3.8*10^9 probes at an estimated 2-10 us
  each — roughly **2-10 hours** for the single worst item, under an hour for
  n ≤ 12000. `presentation` + `Simplify` at n = 30720 already ran inside the
  original rs_fp computes that produced these records, so that stage is known
  feasible (minutes-to-tens-of-minutes).

So yes: the defer-quaternionic bucket can be eliminated. The ~9-day fear
priced in the FULL redo (word-valued Todd-Coxeter + `get_subgroup_label`),
neither of which this path executes. Driver should process items sorted by
stored `index` ascending, with a per-item wall-clock print so any outlier is
visible; items are independent → trivially parallelizable per label on UPF if
wanted. (Implementer must instrument the first quaternionic item with phase
timings — ct / tv / presentation / Simplify — and report; if the per-probe
constant comes out >> 10 us, escalate rather than letting the sweep run
blind.)

## 8. TRAPS — how an implementer accidentally goes slow or wrong (Q7)

| # | Trap | Avoidance in this design |
|---|------|--------------------------|
| T1 | Calling `Gamma0_fp(... : redo := true)` (or at all) | Never called. `redo` disables Case A/B (`:1674,:1690,:1822`) and forces full TC + `get_subgroup_label`. §2 uses only `coset_table(SL2O,D,T)` / `presentation`. |
| T2 | Calling `load_Gamma0_fp` to get the record | It re-resolves via `smith_normal_form_canonical` + label lookup (`package-LMFDB.mag:2876,2883`) — label-drifted records (he-rujz) resolve to the SIBLING file. §2(a) reads the exact `fpath`. |
| T3 | Calling `get_subgroup_label` / touching `psl2_sub_to_label` | The rs_fp branch does (`:1906`); our path never does. |
| T4 | Using `create_lmfdb_object(SL2O, alpha)` for the write | Requires `gamma0fp_dict[alpha]`, re-derives `label` (drift risk), and its empty-T fallback calls `RightTransversal` (Magma TC, can fail/hang). §4 mutates the read record instead. |
| T5 | `Generators(lg)` / `Generators(sl2)` anywhere | The original #335 bug. Only `lg.i` / `sl2.i` indexed loops (§4); grep-gate the script for `Generators(` before running. |
| T6 | Rebuilding tv words with `matrix_to_sl2_fp_element` or `canonical_cosets` | Produces non-Schreier (non-prefix-closed) transversal words → `presentation`'s assert at `package-magma-fixes.mag:379` fails (or silently wrong triv bookkeeping). tv must come from `intersection_transversal_paths` (BFS over ct ⇒ Schreier by construction). |
| T7 | Feeding `presentation` an fp-membership test (`x in subgrp`) | Triggers Magma-internal coset enumeration. `mem_fp` must be the matrix-level test (§2(e)), as in Case B `:1779-1780`. |
| T8 | Discarding the stored T and calling `matrix_ct_bfs` (`package-magma-fixes.mag:262`) or `right_transversal_matrices` (`:222`) | Correct but re-enumerates the transversal (the thing Taylor said not to redo) and is strictly slower than §5 (extra inversions, no precomputation). Only legitimate if a stored T fails §3's validity asserts — then stop and report, don't silently re-enumerate. |
| T9 | Per-probe inversions at n^2 scale | Stock `Gamma0_mat_test` + `right_transversal_rep_func` recompute `alpha^-1`/`B^-1` per call and `coset_table` adds an `Index(T,...)` rescan. §5 hoists all inversions; mandatory for dim-3. |
| T10 | `exists{...}` over Clifford-matrix closures in the scan loop | Magma `(eval):1` crash after ~27K invocations (issue #265, note at `package-magma-fixes.mag:236-244`). Manual for-loop with break. |
| T11 | Assuming `T[1]` is the identity without checking | §3 assert 2 + in-memory swap. Never reorder the on-disk field. |
| T12 | `SaveJsonb` on attribute assignment | Double encoding (issue #174). Assign plain seqs / `jsonify_matrix_list` output only (§4). |
| T13 | Default `timing` kwarg clobbering the stored timing | Pass `timing := g0`timing` (§4). |
| T14 | Recomputing/overwriting invariant fields (`num_cusps`, `homological_rank`, `manin_rank`, `abelianization`, `rank`, `index`, transversal fields) | Only 3 fields are assigned (§4); invariants are asserted, not assigned. |
| T15 | `Image(incl)` / `sub<sl2 | h>` for validation | Magma-internal RS/enumeration, expensive at n=30720 (the rs_fp branch pays this in `gamma0 := sub<...>` + `Image` asserts). Use §3.4 `IsSatisfied` + §3.7 invariants instead. |
| T16 | Forgetting cache eviction after write | Stale `gamma0fp_dict` entries mask the repair for downstream `load_Gamma0_fp` consumers; copy `package-certify.mag:2229-2238`. |
| T17 | Skipping the clean-check on list items | The sweep's `MAX_NG_FOR_SOLVER` routing sends CLEAN high-ng items to the lists too (`make-repair-gamma0-generators.mag:233-243`). Driver first runs `certify_gamma0_stored_matrix_presentation(... : fail_fast := true)`; if clean, log `SKIP_CLEAN` and move on (recompute would be harmless but wasteful). |
| T18 | fp-cache bloat via `fp_element_to_matrix` inside `mem_fp` at huge n | §5 last paragraph: local uncached word→matrix for n > ~10^4. |

## 9. Driver script spec (one-off)

New file `magma/make/one-offs/make-recompute-gamma0-from-transversal.mag`
(run from `magma/make/one-offs/`, `AttachSpec("../../hecke.spec")`,
`SetLMFDBRootFolder("../../")`), mirroring the conventions of
`make-repair-gamma0-generators.mag`:

- Input: `LIST_FILE` env var (default `logs/recompute-iq-list.txt`); one item
  label per line; order label = item label minus trailing `.<a>.<b>`
  (equivalently: the unique `DATA/gamma0/<order>/` directory containing the
  file — resolve by scanning order dirs for the file, which sidesteps
  label-parsing edge cases).
- Gates: `DRY_RUN=1` (build + §3 asserts + §6-style in-memory relator check,
  no write), backup gate identical to the repair sweep
  (`I_HAVE_A_BACKUP=1` or existing `BACKUP_DIR`), `RESUME_FROM=<label>`.
- Group items by order; load `clifford_bianchi_group(order_label)` once per
  order; process items sorted by stored `index` ascending.
- Per item: SKIP_CLEAN check (T17) → §2 build (§5 builder) → §3 asserts →
  §4 write → §6 certify (both) → cache evict → log
  `RECOMPUTED label=... n=... ng_old=... ng_new=... seconds=...` to stdout +
  `logs/make-recompute-gamma0-from-transversal.log`.
- Any assert/certify failure: hard-error naming the label (abort policy
  consistent with he-66vr); do NOT fall back to `Gamma0_fp`.
- Note: ng may legitimately change (fresh Simplify run) — that is fine; only
  invariants must match.

## 10. Executive summary

Stored `matrix_coset_representatives` = the cached right transversal
(`gamma0fp_dict[alpha]["right_transversal_matrix"]`, JSON round trip proven at
`package-LMFDB.mag:2619/2901`). Recompute = read record →
`Gamma0_mat_test(SL2O, D)` → `coset_table(SL2O, D, T)` (ct from KNOWN T; use
the §5 hoisted-inversion local builder) → `intersection_transversal_paths`
(Schreier words, zero membership tests) → `presentation(sl2, ct, tv, mem_fp)`
(`package-magma-fixes.mag:338`, index-aligned by construction) → `Simplify` +
`SimplifyLength` → serialize with `lg.i` indexed loops ONLY → mutate 3 fields
of the in-hand record → `write_lmfdb_gamma0(g0 : overwrite := true, timing :=
g0`timing)` → evict dict → certify x2. Never `Gamma0_fp`, never
`load_Gamma0_fp`, never `get_subgroup_label`, never `Generators()`.
Quaternionic: same path; worst local item (n=30720, ng=8) ≈ 2-10 h dominated
by the O(n^2·ng/2) ct scan — the defer bucket dies.
