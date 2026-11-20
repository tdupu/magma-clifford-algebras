#!/usr/bin/env python3
"""
Dump rows from lmfdb tables to /tmp/db_test_*.txt for Magma round-trip tests.

Each output file contains one pipe-delimited line per row, in *_ATTRS
alphabetical column order, with \\N for NULL, t/f for boolean, compact JSON
for jsonb. This matches the format expected by Magma's load_lmfdb_* intrinsics.

Usage:
    python3 db_dump_for_test.py
"""

import json
import sys

import db_config

# ── Column-order SELECTs (alphabetical per *_ATTRS) ───────────────────────────

ORDERS_SELECT = """
    SELECT basis, clifford_algebra, dimension, discriminant,
           is_maximal, is_norm_euclidean, is_star_invariant, label, timing
    FROM lmfdb.clifford_orders WHERE label = %s
"""

SL2_SELECT = """
    SELECT label, matrix_generators, matrix_to_fpgroup,
           order_label, relations, timing
    FROM lmfdb.clifford_sl2 WHERE label = %s
"""

GAMMA0_SELECT = """
    SELECT abelianization, defining_element, defining_element_label,
           fp_coset_representatives, fp_generators, index, label, level_norm,
           matrix_coset_representatives, matrix_generators,
           order_label, rank, relations, timing
    FROM lmfdb.clifford_gamma0 WHERE label = %s
"""

SUBGROUPS_SELECT = """
    SELECT abelian_rank, coset_table, cusp_representatives, generators_fp,
           generators_matrix, homological_rank, index,
           known_conjugate_intersection, known_gamma0_level, known_level_pdet,
           label, low_index_number, manin_rank, num_cusps, order_label,
           prelabel, provisional_ordinals, relations, right_transversal_fp,
           right_transversal_matrix, timing, torsion
    FROM lmfdb.clifford_subgroups WHERE label = %s
"""


def _field(val):
    """Serialize a psycopg2 value to a Magma-compatible pipe field."""
    if val is None:
        return r"\N"
    if isinstance(val, bool):
        return "t" if val else "f"
    if isinstance(val, int):
        return str(val)
    if isinstance(val, str):
        return val
    # jsonb arrives as Python list/dict
    return json.dumps(val, separators=(",", ":"))


def dump_rows(conn, query, labels, outfile):
    lines = []
    with conn.cursor() as cur:
        for label in labels:
            cur.execute(query, (label,))
            row = cur.fetchone()
            if row is None:
                print(f"  WARNING: label not found: {label}", file=sys.stderr)
                continue
            lines.append("|".join(_field(v) for v in row))
    with open(outfile, "w") as f:
        for line in lines:
            f.write(line + "\n")
    print(f"  wrote {len(lines)} rows → {outfile}")


# ── Labels to dump ─────────────────────────────────────────────────────────────

ORDER_LABELS = [
    "2.1.m4.1W6TEV",       # Gaussian integers (dim=2, disc=-4)
    "3.1_1.m64.42cfVP",    # Hurwitz order (dim=4, disc=-64)
]

SL2_LABELS = [
    "2.1.m4.1W6TEV",
    "3.1_1.m64.42cfVP",
]

GAMMA0_GAUSSIAN = [
    "2.1.m4.1W6TEV.4w74vb",   # index=1, level_norm=2
    "2.1.m4.1W6TEV.4z5wsK",   # index=1, level_norm=4
    "2.1.m4.1W6TEV.4oSEp0",   # index=1, level_norm=2
    "2.1.m4.1W6TEV.3Mdm1M",   # index=1, level_norm=8
    "2.1.m4.1W6TEV.IHsBP",    # index=1, level_norm=16
]

GAMMA0_HURWITZ = [
    "3.1_1.m64.42cfVP.2LDo76",  # index=1, level_norm=9
    "3.1_1.m64.42cfVP.2mzi1A",  # index=1, level_norm=8
    "3.1_1.m64.42cfVP.1jHWO3",  # index=1, level_norm=4
    "3.1_1.m64.42cfVP.2FwCje",  # index=1, level_norm=9
    "3.1_1.m64.42cfVP.2VT0Fa",  # index=1, level_norm=9
]

SUBGROUP_GAUSSIAN = [
    "2.1.m4.1W6TEV.1.4fTz7R",   # index=1, hom_rank=0
    "2.1.m4.1W6TEV.2.2qxBQt",   # index=2, hom_rank=0
    "2.1.m4.1W6TEV.2.MGdap",    # index=2, hom_rank=0
    "2.1.m4.1W6TEV.2.4eU0eF",   # index=2, hom_rank=0
    "2.1.m4.1W6TEV.3.ex8ov",    # index=3, hom_rank=0
]

SUBGROUP_HURWITZ = [
    "3.1_1.m64.42cfVP.1.3vU9DD",  # index=1, hom_rank=0
    "3.1_1.m64.42cfVP.2.2nAwsh",  # index=2, hom_rank=0
    "3.1_1.m64.42cfVP.3.hT6eR",   # index=3, hom_rank=0
    "3.1_1.m64.42cfVP.3.1W7oj3",  # index=3, hom_rank=0
    "3.1_1.m64.42cfVP.4.3EAKAg",  # index=4, hom_rank=0
]


def main():
    conn = db_config.get_connection()
    try:
        dump_rows(conn, ORDERS_SELECT,   ORDER_LABELS,      "/tmp/db_test_orders.txt")
        dump_rows(conn, SL2_SELECT,      SL2_LABELS,        "/tmp/db_test_sl2.txt")
        dump_rows(conn, GAMMA0_SELECT,   GAMMA0_GAUSSIAN,   "/tmp/db_test_gamma0_qi.txt")
        dump_rows(conn, GAMMA0_SELECT,   GAMMA0_HURWITZ,    "/tmp/db_test_gamma0_hurwitz.txt")
        dump_rows(conn, SUBGROUPS_SELECT, SUBGROUP_GAUSSIAN, "/tmp/db_test_subs_qi.txt")
        dump_rows(conn, SUBGROUPS_SELECT, SUBGROUP_HURWITZ,  "/tmp/db_test_subs_hurwitz.txt")
    finally:
        conn.close()


if __name__ == "__main__":
    main()
