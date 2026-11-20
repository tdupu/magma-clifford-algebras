-- Staging schema: one table per data source, preserving provenance.
-- Migration ledger: tracks relabeling and enrichment status.
--
-- Column 'order' from Magma serialization is renamed 'order_label_old' here
-- because (a) 'order' is a SQL reserved word and (b) labels may change during
-- migration (see issue #164).

CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS migration;

-- ── orders ───────────────────────────────────────────────────────────────────
-- Source: DATA/orders/<alg_label> (multi-line; one LMFDBCliffOrd per line)
-- Column order matches LMFDBCliffOrd_ATTRS (alphabetical, package-LMFDB.mag:30)

CREATE TABLE IF NOT EXISTS staging.orders_src (
    basis              jsonb,
    clifford_algebra   jsonb,
    dimension          integer,
    discriminant       integer,
    is_maximal         boolean,
    is_norm_euclidean  boolean,
    is_star_invariant  boolean,
    label              text,
    label_old          text,
    timing             text,
    -- provenance
    source             text,
    source_path        text
);

-- ── sl2 ──────────────────────────────────────────────────────────────────────
-- Source: DATA/sl2/<alg_label> (multi-line; one LMFDBGrpSL2Cliff per line)
-- Column order matches LMFDBGrpSL2Cliff_ATTRS (alphabetical, package-LMFDB.mag:41)

CREATE TABLE IF NOT EXISTS staging.sl2_src (
    abelian_rank               integer,
    betti_numbers              jsonb,
    cusp_representatives       jsonb,
    fundamental_domain         jsonb,
    fundamental_domain_infty   jsonb,
    homological_rank           integer,
    label                      text,
    manin_rank                 integer,
    matrix_generators          jsonb,
    matrix_to_fpgroup          jsonb,
    num_cusps                  integer,
    order_label_old            text,   -- serialized as 'order' in Magma
    relations                  jsonb,
    side_pair                  jsonb,
    side_pair_infty            jsonb,
    timing                     text,
    torsion                    jsonb,
    volume                     text,
    -- provenance
    source                     text,
    source_path                text
);

-- ── gamma0 ───────────────────────────────────────────────────────────────────
-- Source: DATA/gamma0/<ord_label>/<gamma0_label> (one file per object)
-- Column order matches LMFDBGrpSL2CliffGamma0_ATTRS (alphabetical, package-LMFDB.mag:91)

CREATE TABLE IF NOT EXISTS staging.gamma0_src (
    abelianization              jsonb,
    defining_element            jsonb,
    defining_element_label      text,
    fp_coset_representatives    jsonb,
    fp_generators               jsonb,
    homological_rank            integer,
    index                       integer,
    label                       text,
    level_norm                  integer,
    manin_rank                  integer,
    matrix_coset_representatives jsonb,
    matrix_generators           jsonb,
    num_cusps                   integer,
    order_label_old             text,   -- serialized as 'order' in Magma
    rank                        integer,
    relations                   jsonb,
    timing                      text,
    -- provenance
    source                      text,
    source_path                 text
);

-- ── subgroups (local DATA/) ───────────────────────────────────────────────────
-- Source: DATA/subgroups/<ord_label>/*.txt (one file per object)
-- Column order matches LMFDBPSL2GrpCliffSub_ATTRS (alphabetical, package-LMFDB.mag:132)

CREATE TABLE IF NOT EXISTS staging.subgroups_local (
    abelian_rank                  integer,
    coset_table                   text,
    cusp_representatives          jsonb,
    generators_fp                 jsonb,
    generators_matrix             jsonb,
    homological_rank              integer,
    index                         integer,
    involutions                   jsonb,
    known_conjugate_intersection  jsonb,
    modular_symbols_labels        jsonb,
    known_gamma0_level            text,
    known_level_pdet              jsonb,
    label                         text,
    low_index_number              integer,
    manin_rank                    integer,
    num_cusps                     integer,
    order_label_old               text,   -- serialized as 'order' in Magma
    prelabel                      text,
    provisional_ordinals          jsonb,
    relations                     jsonb,
    right_transversal_fp          jsonb,
    right_transversal_matrix      jsonb,
    timing                        text,
    torsion                       jsonb,
    -- provenance
    source                        text,
    source_path                   text
);

-- ── subgroups (UPF server data/) ─────────────────────────────────────────────
-- Source: data-upf/subgroups/<ord_label>/*.txt
-- Same structure as subgroups_local; kept separate to preserve source identity.

CREATE TABLE IF NOT EXISTS staging.subgroups_upf (
    LIKE staging.subgroups_local INCLUDING ALL
);

-- ── cbmf_gamma0_eigenforms ───────────────────────────────────────────────────
-- Source: DATA/cbmf_gamma0_eigenforms/<ord_label>/<eigenform_label> (one file per object)
-- Column order matches LMFDBCBMFGamma0Eigenform_ATTRS (alphabetical, package-LMFDB.mag)

CREATE TABLE IF NOT EXISTS staging.cbmf_gamma0_eigenforms_src (
    hecke_eigs                 jsonb,
    hecke_eigs_dict            jsonb,
    hecke_field_label          text,
    hecke_field_poly           jsonb,
    hecke_galois_group_label   text,
    hecke_primes               jsonb,
    hecke_ring_index           integer,
    label                      text,
    lmfdb_associated_objects   jsonb,
    order_label_old            text,   -- serialized as 'order' in Magma
    timing                     text,
    -- provenance
    source                     text,
    source_path                text
);

-- ── cbmf_sub_eigenforms ──────────────────────────────────────────────────────
-- Source: DATA/cbmf_sub_eigenforms/<ord_label>/<eigenform_label> (one file per object)
-- Column order matches LMFDBCBMFSubEigenform_ATTRS (alphabetical, package-LMFDB.mag)

CREATE TABLE IF NOT EXISTS staging.cbmf_sub_eigenforms_src (
    hecke_eigs                 jsonb,
    hecke_eigs_dict            jsonb,
    hecke_field_label          text,
    hecke_field_poly           jsonb,
    hecke_galois_group_label   text,
    hecke_primes               jsonb,
    hecke_ring_index           integer,
    label                      text,
    lmfdb_associated_objects   jsonb,
    order_label_old            text,   -- serialized as 'order' in Magma
    timing                     text,
    -- provenance
    source                     text,
    source_path                text
);

-- ── gamma0_hecke_packets ───────────────────────────────────────────────────
-- Source: DATA/hecke_gamma0_abelianization/<ord_label>/<gamma0_label> (one file per object)
-- Column order matches LMFDBGamma0HeckePacket_ATTRS (alphabetical, package-LMFDB.mag)

CREATE TABLE IF NOT EXISTS staging.gamma0_hecke_packets_src (
    ab_rank                    integer,
    charpolys                  jsonb,
    common_eigenspace_dims     jsonb,
    eigenpackets               jsonb,
    gamma0_label               text,
    hecke_prime_bound          integer,
    hecke_primes               jsonb,
    index                      integer,
    label                      text,
    operator_metadata          jsonb,
    operators                  jsonb,
    order_label_old            text,   -- serialized as 'order' in Magma
    pdet                       integer,
    status                     text,
    timing                     text,
    -- provenance
    source                     text,
    source_path                text
);

-- ── migration ledger ─────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS migration.ledger (
    id               serial PRIMARY KEY,
    object_type      text,        -- 'order' | 'sl2' | 'gamma0' | 'subgroup'
    source           text,        -- 'local_orders' | 'local_sl2' | 'local_gamma0'
                                  --   | 'local_subgroups' | 'upf_subgroups'
    source_path      text,
    old_label        text,
    new_label        text,
    status           text DEFAULT 'pending',  -- pending | relabeled | enriched | error
    needs_recompute  text[],
    error            text,
    created_at       timestamptz DEFAULT now(),
    updated_at       timestamptz DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ledger_object_type_idx ON migration.ledger (object_type);
CREATE INDEX IF NOT EXISTS ledger_status_idx      ON migration.ledger (status);
CREATE INDEX IF NOT EXISTS ledger_old_label_idx   ON migration.ledger (old_label);

-- ── order label map ───────────────────────────────────────────────────────────
-- Populated by load_label_map() when relabeling gamma0/subgroups computed under
-- the legacy-01 order label scheme.  Not needed for freshly regenerated orders.

CREATE TABLE IF NOT EXISTS staging.order_label_map (
    old_label  text PRIMARY KEY,
    new_label  text NOT NULL
);
