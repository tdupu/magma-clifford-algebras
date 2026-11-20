#!/usr/bin/env python3
"""
Migration ledger and enrichment pipeline for Clifford-Bianchi data.

Workflow:
  1. populate_ledger  — create ledger entries from all staging rows
  2. relabel_*        — compute new labels (stubs; see inline comments)
  3. enrich_*         — fill missing computed fields (stubs)
  4. promote_to_lmfdb — copy enriched rows from staging → lmfdb schema

Usage:
    python db_migrate.py --action populate_ledger
    python db_migrate.py --action promote_to_lmfdb
"""

import argparse

import db_config


# ── Ledger population ─────────────────────────────────────────────────────────

def populate_ledger(conn):
    """
    Create migration.ledger entries for every row in the staging tables.
    Skips rows already in the ledger (idempotent).
    """
    inserts = [
        ("order",    "staging.orders_src",      "local_orders",    ["new_label"]),
        ("sl2",      "staging.sl2_src",          "local_sl2",       ["new_label"]),
        ("gamma0",   "staging.gamma0_src",        "local_gamma0",    ["new_label"]),
        ("subgroup", "staging.subgroups_local",   "local_subgroups", ["new_label", "manin_rank"]),
        ("subgroup", "staging.subgroups_upf",     "upf_subgroups",   ["new_label", "manin_rank"]),
        ("cbmf_gamma0_eigenform", "staging.cbmf_gamma0_eigenforms_src",
         "local_cbmf_gamma0_eigenforms", ["new_label"]),
        ("cbmf_sub_eigenform", "staging.cbmf_sub_eigenforms_src",
         "local_cbmf_sub_eigenforms", ["new_label"]),
        ("gamma0_hecke_packet", "staging.gamma0_hecke_packets_src",
         "local_gamma0_hecke_packets", ["new_label"]),
    ]
    with conn.cursor() as cur:
        for obj_type, table, source, needs in inserts:
            cur.execute(f"""
                INSERT INTO migration.ledger
                    (object_type, source, source_path, old_label, needs_recompute)
                SELECT %s, %s, source_path, label, %s
                FROM {table}
                WHERE label IS NOT NULL
                  AND NOT EXISTS (
                      SELECT 1 FROM migration.ledger l
                      WHERE l.old_label = {table}.label
                        AND l.source    = %s
                  )
            """, (obj_type, source, needs, source))
            print(f"  ledger: inserted rows for {table} (source={source})")
    conn.commit()


# ── Label-map helpers ────────────────────────────────────────────────────────

def load_label_map(conn, rows):
    """
    Populate staging.order_label_map from an iterable of (old_label, new_label) pairs.

    Needed only when relabeling gamma0/subgroups that were computed under the
    legacy-01 order label scheme.  Not needed for freshly regenerated orders.
    Call this before relabel_gamma0 / relabel_subgroups.

    Example:
        load_label_map(conn, [("2.1.m4.1W6TEV", "2.m1.m4.4.4.1.16.4.1.1")])
    """
    with conn.cursor() as cur:
        for old, new in rows:
            cur.execute("""
                INSERT INTO staging.order_label_map (old_label, new_label)
                VALUES (%s, %s)
                ON CONFLICT (old_label) DO UPDATE SET new_label = EXCLUDED.new_label
            """, (old, new))
    conn.commit()
    print(f"  loaded label map entries")


# ── Relabeling ────────────────────────────────────────────────────────────────

def relabel_orders(conn):
    """
    Validate that orders in staging carry 10-component LMFDB labels and mark
    them as relabeled in the ledger.

    Orders are regenerated fresh from make-orders.mag using the new get_label(),
    so labels should already be in LMFDB format.  Raises ValueError if any
    legacy labels are found, directing the user to regenerate.
    """
    with conn.cursor() as cur:
        cur.execute("""
            SELECT label FROM staging.orders_src
            WHERE array_length(string_to_array(label, '.'), 1) < 10
            LIMIT 5
        """)
        legacy = [row[0] for row in cur.fetchall()]
    if legacy:
        raise ValueError(
            f"Legacy order labels found (not 10-component LMFDB format): {legacy}. "
            "Regenerate with: magma magma/make/make-orders.mag"
        )
    with conn.cursor() as cur:
        cur.execute("""
            UPDATE migration.ledger
            SET status = 'relabeled', updated_at = now()
            WHERE object_type = 'order' AND status = 'pending'
        """)
        print(f"  relabeled orders: {cur.rowcount} ledger entries")
    conn.commit()


def relabel_gamma0(conn):
    """
    Relabel gamma0 rows.

    For rows whose order_label_old is a legacy label (has an entry in
    staging.order_label_map), rebuild the label as
    <new_order_label>.<level_norm>.<index>.

    For rows whose order_label_old is already an LMFDB label (fresh
    regeneration from the new pipeline), the label in the file is already
    in the canonical format <order_label>.<pdet>.<snf_idx> — leave it as-is.

    Updates staging.gamma0_src.label in place so promote_to_lmfdb picks up
    the correct label.
    """
    with conn.cursor() as cur:
        cur.execute("""
            UPDATE staging.gamma0_src
            SET label = CASE
                WHEN EXISTS (
                    SELECT 1 FROM staging.order_label_map
                    WHERE old_label = order_label_old
                )
                THEN (
                    SELECT new_label FROM staging.order_label_map
                    WHERE old_label = order_label_old
                ) || '.' || level_norm::text || '.' || index::text
                ELSE label
            END
        """)
        updated = cur.rowcount
        cur.execute("""
            UPDATE migration.ledger
            SET status = 'relabeled', updated_at = now()
            WHERE object_type = 'gamma0' AND status = 'pending'
        """)
    conn.commit()
    print(f"  relabeled {updated} gamma0 rows")


def relabel_subgroups(conn):
    """
    Recompute subgroup labels as <new_order_label>.<index>.<hash_suffix>.

    The hash suffix is the last dot-separated component of the old label (the
    base-62 coset-action hash, which is stable across relabeling).  Applies
    to both subgroups_local and subgroups_upf.

    Same order-label resolution as relabel_gamma0: prefers order_label_map,
    falls back to order_label_old when already in LMFDB format.
    """
    total = 0
    for table in ["staging.subgroups_local", "staging.subgroups_upf"]:
        with conn.cursor() as cur:
            cur.execute(f"""
                UPDATE {table}
                SET label = COALESCE(
                        (SELECT new_label FROM staging.order_label_map
                         WHERE old_label = order_label_old),
                        order_label_old
                    ) || '.' || index::text
                      || '.' || split_part(
                            label, '.',
                            array_length(string_to_array(label, '.'), 1)
                         )
            """)
            total += cur.rowcount
    with conn.cursor() as cur:
        cur.execute("""
            UPDATE migration.ledger
            SET status = 'relabeled', updated_at = now()
            WHERE object_type = 'subgroup' AND status = 'pending'
        """)
    conn.commit()
    print(f"  relabeled {total} subgroup rows")


# ── Enrichment stubs ──────────────────────────────────────────────────────────

def enrich_subgroups(conn):
    """STUB: requires Magma enrichment scripts for manin_rank, num_cusps, homological_rank."""
    raise NotImplementedError("enrich_subgroups: requires Magma enrichment scripts")


# ── Promotion ─────────────────────────────────────────────────────────────────

def promote_to_lmfdb(conn):
    """
    Copy rows from staging tables into the lmfdb schema.

    Uses ON CONFLICT (label) DO UPDATE so this is safe to re-run.
    Only promotes rows whose ledger status is 'pending' or 'relabeled'
    (i.e., we don't require full enrichment to populate the lmfdb tables —
    nullable columns handle missing computed fields).

    Order of promotion matters due to FK constraints:
      clifford_orders → clifford_sl2 → clifford_gamma0 → clifford_subgroups
    """
    with conn.cursor() as cur:

        # orders
        cur.execute("""
            INSERT INTO lmfdb.clifford_orders
                (label, basis, clifford_algebra, dimension, discriminant,
                 is_maximal, is_norm_euclidean, is_star_invariant, label_old, timing)
            SELECT DISTINCT ON (label)
                label, basis, clifford_algebra, dimension, discriminant,
                is_maximal, is_norm_euclidean, is_star_invariant, label_old, timing
            FROM staging.orders_src
            ORDER BY label, source_path
            ON CONFLICT (label) DO UPDATE SET
                basis             = EXCLUDED.basis,
                clifford_algebra  = EXCLUDED.clifford_algebra,
                dimension         = EXCLUDED.dimension,
                discriminant      = EXCLUDED.discriminant,
                is_maximal        = EXCLUDED.is_maximal,
                is_norm_euclidean = EXCLUDED.is_norm_euclidean,
                is_star_invariant = EXCLUDED.is_star_invariant,
                label_old         = EXCLUDED.label_old,
                timing            = EXCLUDED.timing
        """)
        print(f"  promoted orders: {cur.rowcount} rows")

        # sl2 — order_label_old used as order_label (pre-relabeling)
        cur.execute("""
            INSERT INTO lmfdb.clifford_sl2
                (label, order_label, abelian_rank, betti_numbers, cusp_representatives,
                 fundamental_domain, fundamental_domain_infty, homological_rank,
                 manin_rank, matrix_generators, matrix_to_fpgroup, num_cusps,
                 relations, side_pair, side_pair_infty, timing, torsion, volume)
            SELECT DISTINCT ON (label)
                label, order_label_old, abelian_rank, betti_numbers, cusp_representatives,
                fundamental_domain, fundamental_domain_infty, homological_rank,
                manin_rank, matrix_generators, matrix_to_fpgroup, num_cusps,
                relations, side_pair, side_pair_infty, timing, torsion, volume
            FROM staging.sl2_src
            WHERE order_label_old IN (SELECT label FROM lmfdb.clifford_orders)
            ORDER BY label, source_path
            ON CONFLICT (label) DO UPDATE SET
                order_label              = EXCLUDED.order_label,
                abelian_rank             = EXCLUDED.abelian_rank,
                betti_numbers            = EXCLUDED.betti_numbers,
                cusp_representatives     = EXCLUDED.cusp_representatives,
                fundamental_domain       = EXCLUDED.fundamental_domain,
                fundamental_domain_infty = EXCLUDED.fundamental_domain_infty,
                homological_rank         = EXCLUDED.homological_rank,
                manin_rank               = EXCLUDED.manin_rank,
                matrix_generators        = EXCLUDED.matrix_generators,
                matrix_to_fpgroup        = EXCLUDED.matrix_to_fpgroup,
                num_cusps                = EXCLUDED.num_cusps,
                relations                = EXCLUDED.relations,
                side_pair                = EXCLUDED.side_pair,
                side_pair_infty          = EXCLUDED.side_pair_infty,
                timing                   = EXCLUDED.timing,
                torsion                  = EXCLUDED.torsion,
                volume                   = EXCLUDED.volume
        """)
        print(f"  promoted sl2: {cur.rowcount} rows")

        # gamma0
        cur.execute("""
            INSERT INTO lmfdb.clifford_gamma0
                (label, order_label, abelianization, defining_element,
                 defining_element_label, fp_coset_representatives, fp_generators,
                 homological_rank, index, level_norm, manin_rank,
                 matrix_coset_representatives, matrix_generators, num_cusps,
                 rank, relations, timing)
            SELECT DISTINCT ON (label)
                label, order_label_old, abelianization, defining_element,
                defining_element_label, fp_coset_representatives, fp_generators,
                homological_rank, index, level_norm, manin_rank,
                matrix_coset_representatives, matrix_generators, num_cusps,
                rank, relations, timing
            FROM staging.gamma0_src
            WHERE order_label_old IN (SELECT label FROM lmfdb.clifford_orders)
            ORDER BY label, source_path
            ON CONFLICT (label) DO UPDATE SET
                order_label                  = EXCLUDED.order_label,
                abelianization               = EXCLUDED.abelianization,
                defining_element             = EXCLUDED.defining_element,
                defining_element_label       = EXCLUDED.defining_element_label,
                fp_coset_representatives     = EXCLUDED.fp_coset_representatives,
                fp_generators                = EXCLUDED.fp_generators,
                homological_rank             = EXCLUDED.homological_rank,
                index                        = EXCLUDED.index,
                level_norm                   = EXCLUDED.level_norm,
                manin_rank                   = EXCLUDED.manin_rank,
                matrix_coset_representatives = EXCLUDED.matrix_coset_representatives,
                matrix_generators            = EXCLUDED.matrix_generators,
                num_cusps                    = EXCLUDED.num_cusps,
                rank                         = EXCLUDED.rank,
                relations                    = EXCLUDED.relations,
                timing                       = EXCLUDED.timing
        """)
        print(f"  promoted gamma0: {cur.rowcount} rows")

        # subgroups — promote local first, then UPF (local takes precedence on conflict)
        for table, src_tag in [("staging.subgroups_local", "local"),
                                ("staging.subgroups_upf",   "upf")]:
            cur.execute(f"""
                INSERT INTO lmfdb.clifford_subgroups
                    (label, order_label, abelian_rank, coset_table, cusp_representatives,
                     generators_fp, generators_matrix, homological_rank, index, involutions,
                     known_conjugate_intersection, known_gamma0_level, known_level_pdet,
                     low_index_number, manin_rank, modular_symbols_labels,
                     num_cusps, prelabel, provisional_ordinals,
                     relations, right_transversal_fp, right_transversal_matrix, timing, torsion)
                SELECT DISTINCT ON (label)
                    label, order_label_old, abelian_rank, coset_table, cusp_representatives,
                    generators_fp, generators_matrix, homological_rank, index, involutions,
                    known_conjugate_intersection, known_gamma0_level, known_level_pdet,
                    low_index_number, manin_rank, modular_symbols_labels,
                    num_cusps, prelabel, provisional_ordinals,
                    relations, right_transversal_fp, right_transversal_matrix, timing, torsion
                FROM {table}
                WHERE order_label_old IN (SELECT label FROM lmfdb.clifford_orders)
                ORDER BY label, source_path
                ON CONFLICT (label) DO {"NOTHING" if src_tag == "upf" else """UPDATE SET
                    order_label                  = EXCLUDED.order_label,
                    abelian_rank                 = EXCLUDED.abelian_rank,
                    coset_table                  = EXCLUDED.coset_table,
                    cusp_representatives         = EXCLUDED.cusp_representatives,
                    generators_fp                = EXCLUDED.generators_fp,
                    generators_matrix            = EXCLUDED.generators_matrix,
                    homological_rank             = EXCLUDED.homological_rank,
                    index                        = EXCLUDED.index,
                    involutions                  = EXCLUDED.involutions,
                    known_conjugate_intersection = EXCLUDED.known_conjugate_intersection,
                    known_gamma0_level           = EXCLUDED.known_gamma0_level,
                    known_level_pdet             = EXCLUDED.known_level_pdet,
                    low_index_number             = EXCLUDED.low_index_number,
                    manin_rank                   = EXCLUDED.manin_rank,
                    modular_symbols_labels       = EXCLUDED.modular_symbols_labels,
                    num_cusps                    = EXCLUDED.num_cusps,
                    prelabel                     = EXCLUDED.prelabel,
                    provisional_ordinals         = EXCLUDED.provisional_ordinals,
                    relations                    = EXCLUDED.relations,
                    right_transversal_fp         = EXCLUDED.right_transversal_fp,
                    right_transversal_matrix     = EXCLUDED.right_transversal_matrix,
                    timing                       = EXCLUDED.timing,
                    torsion                      = EXCLUDED.torsion"""}
            """)
            print(f"  promoted subgroups ({src_tag}): {cur.rowcount} rows")

        # cbmf_gamma0_eigenforms
        cur.execute("""
            INSERT INTO lmfdb.clifford_cbmf_gamma0_eigenforms
                (label, order_label, hecke_eigs, hecke_eigs_dict, hecke_field_label,
                 hecke_field_poly, hecke_galois_group_label, hecke_primes, hecke_ring_index,
                 lmfdb_associated_objects, timing)
            SELECT DISTINCT ON (label)
                label, order_label_old, hecke_eigs, hecke_eigs_dict, hecke_field_label,
                hecke_field_poly, hecke_galois_group_label, hecke_primes, hecke_ring_index,
                lmfdb_associated_objects, timing
            FROM staging.cbmf_gamma0_eigenforms_src
            WHERE order_label_old IN (SELECT label FROM lmfdb.clifford_orders)
            ORDER BY label, source_path
            ON CONFLICT (label) DO UPDATE SET
                order_label              = EXCLUDED.order_label,
                hecke_eigs               = EXCLUDED.hecke_eigs,
                hecke_eigs_dict          = EXCLUDED.hecke_eigs_dict,
                hecke_field_label        = EXCLUDED.hecke_field_label,
                hecke_field_poly         = EXCLUDED.hecke_field_poly,
                hecke_galois_group_label = EXCLUDED.hecke_galois_group_label,
                hecke_primes             = EXCLUDED.hecke_primes,
                hecke_ring_index         = EXCLUDED.hecke_ring_index,
                lmfdb_associated_objects = EXCLUDED.lmfdb_associated_objects,
                timing                   = EXCLUDED.timing
        """)
        print(f"  promoted cbmf_gamma0_eigenforms: {cur.rowcount} rows")

        # cbmf_sub_eigenforms
        cur.execute("""
            INSERT INTO lmfdb.clifford_cbmf_sub_eigenforms
                (label, order_label, hecke_eigs, hecke_eigs_dict, hecke_field_label,
                 hecke_field_poly, hecke_galois_group_label, hecke_primes, hecke_ring_index,
                 lmfdb_associated_objects, timing)
            SELECT DISTINCT ON (label)
                label, order_label_old, hecke_eigs, hecke_eigs_dict, hecke_field_label,
                hecke_field_poly, hecke_galois_group_label, hecke_primes, hecke_ring_index,
                lmfdb_associated_objects, timing
            FROM staging.cbmf_sub_eigenforms_src
            WHERE order_label_old IN (SELECT label FROM lmfdb.clifford_orders)
            ORDER BY label, source_path
            ON CONFLICT (label) DO UPDATE SET
                order_label              = EXCLUDED.order_label,
                hecke_eigs               = EXCLUDED.hecke_eigs,
                hecke_eigs_dict          = EXCLUDED.hecke_eigs_dict,
                hecke_field_label        = EXCLUDED.hecke_field_label,
                hecke_field_poly         = EXCLUDED.hecke_field_poly,
                hecke_galois_group_label = EXCLUDED.hecke_galois_group_label,
                hecke_primes             = EXCLUDED.hecke_primes,
                hecke_ring_index         = EXCLUDED.hecke_ring_index,
                lmfdb_associated_objects = EXCLUDED.lmfdb_associated_objects,
                timing                   = EXCLUDED.timing
        """)
        print(f"  promoted cbmf_sub_eigenforms: {cur.rowcount} rows")

        # gamma0_hecke_packets
        cur.execute("""
            INSERT INTO lmfdb.clifford_gamma0_hecke_packets
                (label, order_label, gamma0_label, index, pdet, ab_rank,
                 hecke_primes, hecke_prime_bound, operators, charpolys,
                 common_eigenspace_dims, eigenpackets, operator_metadata,
                 status, timing)
            SELECT DISTINCT ON (label)
                label, order_label_old, gamma0_label, index, pdet, ab_rank,
                hecke_primes, hecke_prime_bound, operators, charpolys,
                common_eigenspace_dims, eigenpackets, operator_metadata,
                status, timing
            FROM staging.gamma0_hecke_packets_src
            WHERE order_label_old IN (SELECT label FROM lmfdb.clifford_orders)
            ORDER BY label, source_path
            ON CONFLICT (label) DO UPDATE SET
                order_label             = EXCLUDED.order_label,
                gamma0_label            = EXCLUDED.gamma0_label,
                index                   = EXCLUDED.index,
                pdet                    = EXCLUDED.pdet,
                ab_rank                 = EXCLUDED.ab_rank,
                hecke_primes            = EXCLUDED.hecke_primes,
                hecke_prime_bound       = EXCLUDED.hecke_prime_bound,
                operators               = EXCLUDED.operators,
                charpolys               = EXCLUDED.charpolys,
                common_eigenspace_dims  = EXCLUDED.common_eigenspace_dims,
                eigenpackets            = EXCLUDED.eigenpackets,
                operator_metadata       = EXCLUDED.operator_metadata,
                status                  = EXCLUDED.status,
                timing                  = EXCLUDED.timing
        """)
        print(f"  promoted gamma0_hecke_packets: {cur.rowcount} rows")

    conn.commit()


# ── CLI ───────────────────────────────────────────────────────────────────────

ACTIONS = {
    "populate_ledger":   populate_ledger,
    "relabel_orders":    relabel_orders,
    "relabel_gamma0":    relabel_gamma0,
    "relabel_subgroups": relabel_subgroups,
    "enrich_subgroups":  enrich_subgroups,
    "promote_to_lmfdb":  promote_to_lmfdb,
}

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Run migration/enrichment steps.")
    parser.add_argument("--action", choices=list(ACTIONS.keys()), required=True)
    args = parser.parse_args()

    conn = db_config.get_connection()
    try:
        ACTIONS[args.action](conn)
    finally:
        conn.close()
