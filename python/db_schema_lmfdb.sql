-- LMFDB schema: aspirational tables converging toward LMFDB upload.
-- See schema_lmfdb.md for the full column documentation and design rationale.
--
-- These tables are populated by db_migrate.py::promote_to_lmfdb() after
-- relabeling and enrichment in staging/migration schemas.
--
-- Key differences from the current DATA/ serialization (schema.md):
--   - 'order' column renamed to 'order_label' (SQL reserved word; clearer semantics)
--   - betti_numbers added to clifford_sl2 (nullable until computed; issue #98)
--   - modular_symbols_labels added to clifford_subgroups (nullable; issue #98)
--   - order labels will switch to lattice-based scheme when issue #164 resolves

CREATE SCHEMA IF NOT EXISTS lmfdb;

-- ── orders ───────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS lmfdb.clifford_orders (
    label              text PRIMARY KEY,
    basis              jsonb,
    clifford_algebra   jsonb,
    dimension          integer,
    discriminant       integer,
    is_maximal         boolean,
    is_norm_euclidean  boolean,
    is_star_invariant  boolean,
    label_old          text,
    timing             text
);

-- ── sl2 ──────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS lmfdb.clifford_sl2 (
    label                      text PRIMARY KEY,
    order_label                text REFERENCES lmfdb.clifford_orders(label),
    abelian_rank               integer,
    betti_numbers              jsonb,          -- deferred; issue #164
    cusp_representatives       jsonb,
    fundamental_domain         jsonb,          -- deferred; HypPolt Lorentz ray lists
    fundamental_domain_infty   jsonb,          -- deferred; TorPol inequality lists for Stab(∞)
    homological_rank           integer,
    manin_rank                 integer,
    matrix_generators          jsonb,
    matrix_to_fpgroup          jsonb,
    num_cusps                  integer,
    relations                  jsonb,
    side_pair                  jsonb,          -- deferred; [[matrix, [src_facet, tgt_facet]], ...]
    side_pair_infty            jsonb,          -- deferred; [[cell, matrix, cell], ...]
    timing                     text,
    torsion                    jsonb,
    volume                     text            -- deferred; hyperbolic covolume
);

-- ── gamma0 ───────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS lmfdb.clifford_gamma0 (
    label                       text PRIMARY KEY,
    order_label                 text REFERENCES lmfdb.clifford_orders(label),
    abelianization              jsonb,
    defining_element            jsonb,
    defining_element_label      text,
    fp_coset_representatives    jsonb,
    fp_generators               jsonb,
    index                       integer,
    level_norm                  integer,
    matrix_coset_representatives jsonb,
    matrix_generators           jsonb,
    rank                        integer,
    relations                   jsonb,
    timing                      text,
    homological_rank            integer,
    manin_rank                  integer,
    num_cusps                   integer
);

-- ── subgroups ────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS lmfdb.clifford_subgroups (
    label                         text PRIMARY KEY,
    order_label                   text REFERENCES lmfdb.clifford_orders(label),
    abelian_rank                  integer,
    cusp_representatives          jsonb,
    generators_fp                 jsonb,
    generators_matrix             jsonb,
    homological_rank              integer,
    index                         integer,
    involutions                   jsonb,
    known_conjugate_intersection  jsonb,
    known_gamma0_level            text,
    known_level_pdet              jsonb,
    coset_table                   text,
    low_index_number              integer,
    manin_rank                    integer,
    num_cusps                     integer,
    prelabel                      text,
    provisional_ordinals          jsonb,
    relations                     jsonb,
    right_transversal_fp          jsonb,
    right_transversal_matrix      jsonb,
    timing                        text,
    torsion                       jsonb,
    -- aspirational (issue #98); list of modular symbols eigenform labels
    modular_symbols_labels        jsonb
);

CREATE INDEX IF NOT EXISTS cl_subgroups_order_idx ON lmfdb.clifford_subgroups (order_label);
CREATE INDEX IF NOT EXISTS cl_subgroups_index_idx ON lmfdb.clifford_subgroups (index);
CREATE INDEX IF NOT EXISTS cl_sl2_order_idx       ON lmfdb.clifford_sl2 (order_label);
CREATE INDEX IF NOT EXISTS cl_gamma0_order_idx    ON lmfdb.clifford_gamma0 (order_label);

-- ── cbmf_gamma0_eigenforms ────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS lmfdb.clifford_cbmf_gamma0_eigenforms (
    label                      text PRIMARY KEY,
    order_label                text REFERENCES lmfdb.clifford_orders(label),
    hecke_eigs                 jsonb,
    hecke_eigs_dict            jsonb,
    hecke_field_label          text,
    hecke_field_poly           jsonb,
    hecke_galois_group_label   text,
    hecke_primes               jsonb,
    hecke_ring_index           integer,
    lmfdb_associated_objects   jsonb,
    timing                     text
);

CREATE INDEX IF NOT EXISTS cl_cbmf_gamma0_eigenforms_order_idx
    ON lmfdb.clifford_cbmf_gamma0_eigenforms (order_label);

-- ── cbmf_sub_eigenforms ────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS lmfdb.clifford_cbmf_sub_eigenforms (
    label                      text PRIMARY KEY,
    order_label                text REFERENCES lmfdb.clifford_orders(label),
    hecke_eigs                 jsonb,
    hecke_eigs_dict            jsonb,
    hecke_field_label          text,
    hecke_field_poly           jsonb,
    hecke_galois_group_label   text,
    hecke_primes               jsonb,
    hecke_ring_index           integer,
    lmfdb_associated_objects   jsonb,
    timing                     text
);

CREATE INDEX IF NOT EXISTS cl_cbmf_sub_eigenforms_order_idx
    ON lmfdb.clifford_cbmf_sub_eigenforms (order_label);

-- ── gamma0_hecke_packets ─────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS lmfdb.clifford_gamma0_hecke_packets (
    label                      text PRIMARY KEY,
    order_label                text REFERENCES lmfdb.clifford_orders(label),
    gamma0_label               text,
    index                      integer,
    pdet                       integer,
    ab_rank                    integer,
    hecke_primes               jsonb,
    hecke_prime_bound          integer,
    operators                  jsonb,
    charpolys                  jsonb,
    common_eigenspace_dims     jsonb,
    eigenpackets               jsonb,
    operator_metadata          jsonb,
    status                     text,
    timing                     text
);

CREATE INDEX IF NOT EXISTS cl_gamma0_hecke_packets_order_idx
    ON lmfdb.clifford_gamma0_hecke_packets (order_label);

CREATE INDEX IF NOT EXISTS cl_gamma0_hecke_packets_gamma0_idx
    ON lmfdb.clifford_gamma0_hecke_packets (gamma0_label);
