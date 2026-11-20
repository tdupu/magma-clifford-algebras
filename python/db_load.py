#!/usr/bin/env python3
"""
Load Magma-serialized pipe-delimited data files into PostgreSQL staging tables.

Follows David Roe's psycodict file-format contract: pipe-delimited, \\N for NULL,
boolean as t/f (TEXT format COPY). The Magma *_ATTRS lists define column order.

Usage:
    python db_load.py --data-root ../../magma/DATA [--upf-root ../../magma/data-upf]
                      [--only orders|sl2|gamma0|subgroups]
"""

import argparse
import glob
import io
import os
import re
import sys

import db_config

# Only process files whose names look like algebra labels (e.g. 2.1, 3.1_1, 2.b).
# Skips SCHEMA, README, .DS_Store, etc.
_ALGEBRA_LABEL_RE = re.compile(r"^\d+\.\w")

# ── Column orderings (from *_ATTRS Sort([]) lists in package-LMFDB.mag) ──────
# These must exactly match the alphabetical order used by SaveLMFDBObject.

ORDERS_ATTRS = sorted([
    "basis", "clifford_algebra", "dimension", "discriminant",
    "is_maximal", "is_norm_euclidean", "is_star_invariant", "label", "label_old", "timing",
])

SL2_ATTRS = sorted([
    "abelian_rank", "betti_numbers", "cusp_representatives",
    "fundamental_domain", "fundamental_domain_infty",
    "homological_rank", "label", "manin_rank",
    "matrix_generators", "matrix_to_fpgroup", "num_cusps",
    "order", "relations", "side_pair", "side_pair_infty",
    "timing", "torsion", "volume",
])

GAMMA0_ATTRS = sorted([
    "abelianization", "defining_element", "defining_element_label",
    "fp_coset_representatives", "fp_generators", "homological_rank",
    "index", "label", "level_norm", "manin_rank",
    "matrix_coset_representatives", "matrix_generators", "num_cusps",
    "order", "rank", "relations", "timing",
])

SUBGROUPS_ATTRS = sorted([
    "abelian_rank", "coset_table", "cusp_representatives", "generators_fp", "generators_matrix",
    "homological_rank", "index", "involutions", "known_conjugate_intersection", "known_gamma0_level",
    "known_level_pdet", "label", "low_index_number", "manin_rank", "modular_symbols_labels",
    "num_cusps", "order", "prelabel", "provisional_ordinals", "relations", "right_transversal_fp",
    "right_transversal_matrix", "timing", "torsion",
])

# Legacy 19-field format (commit cf22b1b, 2026-04-29): missing coset_table, prelabel,
# provisional_ordinals.  Used by all data-legacy-01 subgroup files.
SUBGROUPS_ATTRS_LEGACY = sorted([
    "abelian_rank", "cusp_representatives", "generators_fp", "generators_matrix",
    "homological_rank", "index", "known_conjugate_intersection", "known_gamma0_level",
    "known_level_pdet", "label", "low_index_number", "manin_rank", "num_cusps",
    "order", "relations", "right_transversal_fp", "right_transversal_matrix",
    "timing", "torsion",
])

CBMF_GAMMA0_EIGENFORM_ATTRS = sorted([
    "hecke_eigs", "hecke_eigs_dict", "hecke_field_label", "hecke_field_poly",
    "hecke_galois_group_label", "hecke_primes", "hecke_ring_index", "label",
    "lmfdb_associated_objects", "order", "timing",
])

CBMF_SUB_EIGENFORM_ATTRS = sorted([
    "hecke_eigs", "hecke_eigs_dict", "hecke_field_label", "hecke_field_poly",
    "hecke_galois_group_label", "hecke_primes", "hecke_ring_index", "label",
    "lmfdb_associated_objects", "order", "timing",
])

GAMMA0_HECKE_PACKET_ATTRS = sorted([
    "ab_rank", "charpolys", "common_eigenspace_dims", "eigenpackets",
    "gamma0_label", "hecke_prime_bound", "hecke_primes", "index", "label",
    "operator_metadata", "operators", "order", "pdet", "status", "timing",
])


# ── Column type classification (from package-IO.mag TextCols/IntegerCols/BoolCols) ──

_TEXT_COLS = frozenset({
    "label", "label_old", "order", "order_label_old", "defining_element_label", "timing",
    "coset_table", "known_gamma0_level", "prelabel", "source", "source_path", "volume",
    "hecke_field_label", "hecke_galois_group_label",  # LMFDBCBMFGamma0Eigenform (#206)
    "gamma0_label", "status",  # LMFDBGamma0HeckePacket
})
_INTEGER_COLS = frozenset({
    "index", "dimension", "discriminant", "rank", "level_norm",
    "abelian_rank", "homological_rank", "low_index_number", "manin_rank", "num_cusps",
    "hecke_ring_index",  # LMFDBCBMFGamma0Eigenform (#206)
    "ab_rank", "hecke_prime_bound", "pdet",  # LMFDBGamma0HeckePacket
})
_BOOL_COLS = frozenset({
    "is_maximal", "is_norm_euclidean", "is_star_invariant",
})


def _preprocess_field(col, raw):
    """
    Strip one layer of outer double-quoting from jsonb fields.

    SaveJsonb in Magma wraps pre-serialized JSON strings in an extra layer of
    double-quotes, producing e.g. '"[[1,2],3]"' in the pipe file. PostgreSQL COPY
    TEXT format would store this as the JSON string scalar "[[1,2],3]" rather than
    the array [[1,2],3]. Stripping one layer fixes this before COPY.
    """
    if raw == r"\N":
        return raw
    if col in _TEXT_COLS or col in _INTEGER_COLS or col in _BOOL_COLS:
        return raw
    if len(raw) >= 2 and raw[0] == '"' and raw[-1] == '"':
        return raw[1:-1].replace('\\"', '"')
    return raw


def _staging_col(attr):
    """Map a Magma ATTRS column name to its staging table column name."""
    if attr == "order":
        return "order_label_old"
    return attr


def _staging_cols(attrs):
    return [_staging_col(a) for a in attrs] + ["source", "source_path"]


# ── Core COPY helper ──────────────────────────────────────────────────────────

def _copy_from_lines(conn, table, columns, lines):
    """
    Bulk-insert lines into table using PostgreSQL COPY TEXT format.
    Preprocesses each field to fix SaveJsonb double-quoting on jsonb columns.
    """
    processed = []
    for line in lines:
        fields = line.rstrip("\n").split("|")
        proc = [_preprocess_field(col, f) for col, f in zip(columns, fields)]
        processed.append("|".join(proc) + "\n")
    buf = io.StringIO("".join(processed))
    buf.seek(0)
    col_list = ", ".join(columns)
    with conn.cursor() as cur:
        cur.copy_expert(
            f"COPY {table} ({col_list}) FROM STDIN WITH (FORMAT TEXT, DELIMITER '|', NULL '\\N')",
            buf,
        )
    conn.commit()


# ── Loaders ───────────────────────────────────────────────────────────────────

def load_orders_file(conn, path, source="local_orders"):
    """
    Load a DATA/orders/<alg_label> file.
    Each non-empty line is one serialized LMFDBCliffOrd.
    """
    cols = _staging_cols(ORDERS_ATTRS)
    label_old_idx = ORDERS_ATTRS.index("label_old")  # position to insert \N for legacy files
    lines = []
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            if line:
                # Support legacy 9-field files (no label_old): insert \N at label_old position
                if line.count("|") == len(ORDERS_ATTRS) - 2:
                    parts = line.split("|")
                    parts.insert(label_old_idx, r"\N")
                    line = "|".join(parts)
                lines.append(line + "|" + source + "|" + path + "\n")
    if lines:
        _copy_from_lines(conn, "staging.orders_src", cols, lines)
        print(f"  loaded {len(lines)} orders from {path}")


def load_sl2_file(conn, path, source="local_sl2"):
    """
    Load a DATA/sl2/<alg_label> file.
    Each non-empty line is one serialized LMFDBGrpSL2Cliff.
    """
    cols = _staging_cols(SL2_ATTRS)
    lines = []
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            if line:
                lines.append(line + "|" + source + "|" + path + "\n")
    if lines:
        _copy_from_lines(conn, "staging.sl2_src", cols, lines)
        print(f"  loaded {len(lines)} sl2 groups from {path}")


def load_gamma0_dir(conn, dir_path, source="local_gamma0"):
    """
    Load all DATA/gamma0/<ord_label>/<gamma0_label> files.
    Each file contains exactly one serialized LMFDBGrpSL2CliffGamma0.
    """
    cols = _staging_cols(GAMMA0_ATTRS)
    lines = []
    for fpath in glob.glob(os.path.join(dir_path, "*", "*")):
        if os.path.isfile(fpath):
            with open(fpath) as f:
                content = f.read().strip()
            if content:
                lines.append(content + "|" + source + "|" + fpath + "\n")
    if lines:
        _copy_from_lines(conn, "staging.gamma0_src", cols, lines)
        print(f"  loaded {len(lines)} gamma0 groups from {dir_path}")


def load_subgroups_dir(conn, dir_path, source="local_subgroups"):
    """
    Load all DATA/subgroups/<ord_label>/*.txt files.
    Each file contains exactly one serialized LMFDBPSL2GrpCliffSub.
    Detects 19-field legacy format (missing coset_table, prelabel, provisional_ordinals)
    vs current 23-field format (includes involutions) by field count and uses the appropriate ATTRS.
    """
    table = "staging.subgroups_upf" if "upf" in source else "staging.subgroups_local"
    lines_new, lines_legacy = [], []
    for fpath in glob.glob(os.path.join(dir_path, "*", "*.txt")):
        if not os.path.isfile(fpath):
            continue
        with open(fpath) as f:
            content = f.read().strip()
        if not content:
            continue
        nfields = content.count("|") + 1  # rough field count (safe for single-line files)
        row = content + "|" + source + "|" + fpath + "\n"
        if nfields == len(SUBGROUPS_ATTRS_LEGACY):
            lines_legacy.append(row)
        else:
            lines_new.append(row)
    if lines_new:
        _copy_from_lines(conn, table, _staging_cols(SUBGROUPS_ATTRS), lines_new)
        print(f"  loaded {len(lines_new)} subgroups (23-field) from {dir_path}")
    if lines_legacy:
        _copy_from_lines(conn, table, _staging_cols(SUBGROUPS_ATTRS_LEGACY), lines_legacy)
        print(f"  loaded {len(lines_legacy)} subgroups (19-field legacy) from {dir_path}")


def load_cbmf_gamma0_eigenforms_dir(conn, dir_path, source="local_cbmf_gamma0_eigenforms"):
    """
    Load all DATA/cbmf_gamma0_eigenforms/<ord_label>/<eigenform_label> files.
    Each file contains exactly one serialized LMFDBCBMFGamma0Eigenform.
    """
    cols = _staging_cols(CBMF_GAMMA0_EIGENFORM_ATTRS)
    lines = []
    for fpath in glob.glob(os.path.join(dir_path, "*", "*")):
        if os.path.isfile(fpath):
            with open(fpath) as f:
                content = f.read().strip()
            if content:
                lines.append(content + "|" + source + "|" + fpath + "\n")
    if lines:
        _copy_from_lines(conn, "staging.cbmf_gamma0_eigenforms_src", cols, lines)
        print(f"  loaded {len(lines)} cbmf_gamma0_eigenforms from {dir_path}")


def load_cbmf_sub_eigenforms_dir(conn, dir_path, source="local_cbmf_sub_eigenforms"):
    """
    Load all DATA/cbmf_sub_eigenforms/<ord_label>/<eigenform_label> files.
    Each file contains exactly one serialized LMFDBCBMFSubEigenform.
    """
    cols = _staging_cols(CBMF_SUB_EIGENFORM_ATTRS)
    lines = []
    for fpath in glob.glob(os.path.join(dir_path, "*", "*")):
        if os.path.isfile(fpath):
            with open(fpath) as f:
                content = f.read().strip()
            if content:
                lines.append(content + "|" + source + "|" + fpath + "\n")
    if lines:
        _copy_from_lines(conn, "staging.cbmf_sub_eigenforms_src", cols, lines)
        print(f"  loaded {len(lines)} cbmf_sub_eigenforms from {dir_path}")


def load_gamma0_hecke_packets_dir(conn, dir_path, source="local_gamma0_hecke_packets"):
    """
    Load all DATA/hecke_gamma0_abelianization/<ord_label>/<gamma0_label> flat files.
    Legacy .json checkpoints in the same tree are intentionally skipped.
    """
    cols = _staging_cols(GAMMA0_HECKE_PACKET_ATTRS)
    lines = []
    for fpath in glob.glob(os.path.join(dir_path, "*", "*")):
        if not os.path.isfile(fpath) or fpath.endswith(".json"):
            continue
        with open(fpath) as f:
            content = f.read().strip()
        if content:
            lines.append(content + "|" + source + "|" + fpath + "\n")
    if lines:
        _copy_from_lines(conn, "staging.gamma0_hecke_packets_src", cols, lines)
        print(f"  loaded {len(lines)} gamma0_hecke_packets from {dir_path}")


# ── Top-level loader ──────────────────────────────────────────────────────────

def load_all(data_root, upf_root=None, only=None):
    conn = db_config.get_connection()
    try:
        if only is None or only == "orders":
            orders_dir = os.path.join(data_root, "orders")
            if os.path.isdir(orders_dir):
                print("Loading orders...")
                for fpath in sorted(os.listdir(orders_dir)):
                    full = os.path.join(orders_dir, fpath)
                    if os.path.isfile(full) and _ALGEBRA_LABEL_RE.match(fpath):
                        load_orders_file(conn, full)
            else:
                print(f"  orders dir not found: {orders_dir}")

        if only is None or only == "sl2":
            sl2_dir = os.path.join(data_root, "sl2")
            if os.path.isdir(sl2_dir):
                print("Loading sl2...")
                for fpath in sorted(os.listdir(sl2_dir)):
                    full = os.path.join(sl2_dir, fpath)
                    if os.path.isfile(full) and _ALGEBRA_LABEL_RE.match(fpath):
                        load_sl2_file(conn, full)
            else:
                print(f"  sl2 dir not found: {sl2_dir}")

        if only is None or only == "gamma0":
            gamma0_dir = os.path.join(data_root, "gamma0")
            if os.path.isdir(gamma0_dir):
                print("Loading gamma0...")
                load_gamma0_dir(conn, gamma0_dir)
            else:
                print(f"  gamma0 dir not found: {gamma0_dir}")

        if only is None or only == "subgroups":
            subs_dir = os.path.join(data_root, "subgroups")
            if os.path.isdir(subs_dir):
                print("Loading local subgroups...")
                load_subgroups_dir(conn, subs_dir, source="local_subgroups")
            else:
                print(f"  subgroups dir not found: {subs_dir}")

            if upf_root:
                upf_subs = os.path.join(upf_root, "subgroups")
                if os.path.isdir(upf_subs):
                    print("Loading UPF subgroups...")
                    load_subgroups_dir(conn, upf_subs, source="upf_subgroups")
                else:
                    print(f"  UPF subgroups dir not found: {upf_subs}")

        if only is None or only == "cbmf_gamma0_eigenforms":
            ef_dir = os.path.join(data_root, "cbmf_gamma0_eigenforms")
            if os.path.isdir(ef_dir):
                print("Loading cbmf_gamma0_eigenforms...")
                load_cbmf_gamma0_eigenforms_dir(conn, ef_dir)
            else:
                print(f"  cbmf_gamma0_eigenforms dir not found: {ef_dir}")

        if only is None or only == "cbmf_sub_eigenforms":
            sub_ef_dir = os.path.join(data_root, "cbmf_sub_eigenforms")
            if os.path.isdir(sub_ef_dir):
                print("Loading cbmf_sub_eigenforms...")
                load_cbmf_sub_eigenforms_dir(conn, sub_ef_dir)
            else:
                print(f"  cbmf_sub_eigenforms dir not found: {sub_ef_dir}")

        if only is None or only == "gamma0_hecke_packets":
            packet_dir = os.path.join(data_root, "hecke_gamma0_abelianization")
            if os.path.isdir(packet_dir):
                print("Loading gamma0_hecke_packets...")
                load_gamma0_hecke_packets_dir(conn, packet_dir)
            else:
                print(f"  gamma0_hecke_packets dir not found: {packet_dir}")
    finally:
        conn.close()


# ── CLI ───────────────────────────────────────────────────────────────────────

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Load Magma DATA/ files into PostgreSQL staging tables.")
    parser.add_argument("--data-root", required=True, help="Path to magma/DATA/")
    parser.add_argument("--upf-root", default=None, help="Path to magma/data-upf/")
    parser.add_argument("--only",
                        choices=["orders", "sl2", "gamma0", "subgroups",
                                 "cbmf_gamma0_eigenforms", "cbmf_sub_eigenforms",
                                 "gamma0_hecke_packets"],
                        default=None, help="Load only one data type")
    args = parser.parse_args()
    load_all(args.data_root, upf_root=args.upf_root, only=args.only)
