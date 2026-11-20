# test-sl2_data-presentation-144.mag

**Purpose:** MRE (Minimum Reproducible Example) and regression guard for GH#144. Verifies that `fundamental_domain_v2` has been removed from `clifford_bianchi_group`, making the sl2_data assertion-failure unreachable.

**Runtime:** < 1s (no heavy computation — expects an immediate error from the removed method)

**What it covers:**
- Calls `clifford_bianchi_group(O : method := "fundamental_domain_v2")` on `cl(Q,[-1,-1])` (Hurwitz quaternion order)
- Expects an error (`try/catch`): either "Not a valid method" (post-scrub, current) or the historic assertion failure (pre-scrub, documented)
- Asserts `got_expected_error` — the test PASSES only when the method raises an error

**Root cause of GH#144 (historic, for reference):**

`sl2_data()` at `fundamental-domain-functions.mag:474` builds each relation as `[Index(gens, g) : g in rel]`. For `cl(Q,[-1,-1])`, the matrix `[[0,i],[i,0]]` (where `i` is the Clifford pure vector) appeared in the computed relations but was absent from `gens = gens_infty ∪ {S}`. `Index()` returned 0 for the missing element, causing `evaluate_relation` to treat it as the identity, and the assertion at line 484 fired.

**Why closed by scrub (not by targeted fix):**

The `fundamental_domain_v2` method called `sl2_data` with `FD` from `fundamental_domain_infty`, a code path that predated the `"dirichlet"` method and was never production-validated. Taylor's comment at `package-grpcliff.mag` (pre-scrub): *"It isn't used and just confused people."* Removing the method eliminates the bug without patching `sl2_data` internals.

**Cross-refs:**
- GitHub issue #144
- `magma/package-grpcliff.mag` — `fundamental_domain_v2` branch removed (he-iywm.5)
- `magma/scripts/fundamental-domain-functions.mag:484` — the assertion that fired
