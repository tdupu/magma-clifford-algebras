#!/usr/bin/env python3
"""
db_rw.py — psycopg2 CLI for Magma database I/O.

Magma calls this via:
    Pipe("python3 /path/to/db_rw.py <subcommand> ...", "")

All output goes to stdout. Errors are printed as "ERROR: <message>" and
the process exits with code 1.

Boolean values are serialized as integers (1/0) rather than JSON true/false
because Magma's LoadJsonb cannot parse JSON booleans.

The lmfdb_pipe subcommand outputs pipe-delimited rows in LoadAttr format,
using type-aware serialization (bool->t/f, jsonb->compact JSON, NULL->\\N)
for use with Magma's load_lmfdb_object. This avoids the LoadJsonb bool bug.
"""

import argparse
import decimal
import json
import os
import sys
import datetime

sys.path.insert(0, os.path.dirname(__file__))
from db_config import get_connection  # noqa: E402

import psycopg2
import psycopg2.extras


# ---------------------------------------------------------------------------
# JSON helpers
# ---------------------------------------------------------------------------

def _convert_value(v):
    """Recursively convert Python values for Magma-compatible JSON output."""
    if isinstance(v, bool):
        return 1 if v else 0
    if isinstance(v, dict):
        return {k: _convert_value(val) for k, val in v.items()}
    if isinstance(v, list):
        return [_convert_value(item) for item in v]
    if isinstance(v, decimal.Decimal):
        return float(v)
    if isinstance(v, (datetime.datetime, datetime.date, datetime.time)):
        return str(v)
    return v


class MagmaEncoder(json.JSONEncoder):
    """JSON encoder that maps bool->int, Decimal->float, datetime->str."""

    def default(self, obj):
        if isinstance(obj, decimal.Decimal):
            return float(obj)
        if isinstance(obj, (datetime.datetime, datetime.date, datetime.time)):
            return str(obj)
        return super().default(obj)

    def encode(self, obj):
        return super().encode(_convert_value(obj))

    def iterencode(self, obj, _one_shot=False):
        return super().iterencode(_convert_value(obj), _one_shot=_one_shot)


def _dumps(obj):
    return json.dumps(_convert_value(obj), cls=MagmaEncoder)


def _print_row(row):
    """Print a single dict row as a JSONL line."""
    print(_dumps(dict(row)))


# ---------------------------------------------------------------------------
# Schema qualification
# ---------------------------------------------------------------------------

def _qualify(table):
    """Prefix table with 'lmfdb.' if it has no schema prefix already."""
    if "." in table:
        return table
    return "lmfdb." + table


# ---------------------------------------------------------------------------
# Filter / column helpers
# ---------------------------------------------------------------------------

def _load_json_file_or_dash(path, expected_type):
    """
    Load JSON from a file path, or return None when path is '-'.
    expected_type: 'dict' or 'list' -- used for error messages only.
    """
    if path == "-":
        return None
    try:
        with open(path) as fh:
            return json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        _die(f"cannot read {path}: {exc}")


_OP_MAP = {
    "$gt":  ">",
    "$gte": ">=",
    "$lt":  "<",
    "$lte": "<=",
    "$ne":  "!=",
}


def _build_where(filter_dict):
    """
    Build (where_clause_str, params_list) from a psycodict-style filter dict.

    Supports:
      plain value          -> col = %s
      {"$gt": v}           -> col > %s
      {"$gte": v}          -> col >= %s
      {"$lt": v}           -> col < %s
      {"$lte": v}          -> col <= %s
      {"$ne": v}           -> col != %s
      {"$in": [v1, v2]}    -> col = ANY(%s)
      {"$contains": [...]} -> col @> %s   (jsonb/array containment)
      {"$exists": True}    -> col IS NOT NULL
      {"$exists": False}   -> col IS NULL

    Multiple operators on the same column are ANDed together.
    """
    if not filter_dict:
        return "", []
    clauses = []
    params = []
    for col, val in filter_dict.items():
        qcol = f'"{col}"'   # quote to handle reserved words (e.g. "order")
        if isinstance(val, dict):
            for op, operand in val.items():
                if op in _OP_MAP:
                    clauses.append(f"{qcol} {_OP_MAP[op]} %s")
                    params.append(operand)
                elif op == "$in":
                    clauses.append(f"{qcol} = ANY(%s)")
                    params.append(operand)
                elif op == "$contains":
                    clauses.append(f"{qcol} @> %s")
                    params.append(operand)
                elif op == "$exists":
                    if operand:
                        clauses.append(f"{qcol} IS NOT NULL")
                    else:
                        clauses.append(f"{qcol} IS NULL")
                else:
                    raise ValueError(f"Unknown operator {op!r} for column {col!r}")
        else:
            clauses.append(f"{qcol} = %s")
            params.append(val)
    return "WHERE " + " AND ".join(clauses), params


def _col_list(cols):
    """Return SQL column list string, or '*' when cols is None."""
    if cols is None:
        return "*"
    return ", ".join(cols)


# ---------------------------------------------------------------------------
# Error helper
# ---------------------------------------------------------------------------

def _die(msg):
    print(f"ERROR: {msg}")
    sys.exit(1)


# ---------------------------------------------------------------------------
# Subcommand implementations
# ---------------------------------------------------------------------------

def cmd_search(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    cols = _load_json_file_or_dash(args.cols_json, "list") if args.cols_json else None
    where, params = _build_where(filter_dict)
    col_clause = _col_list(cols)
    table = _qualify(args.table)

    sql = f"SELECT {col_clause} FROM {table} {where}"
    if args.sort:
        sql += f" ORDER BY {args.sort}"
    if args.limit is not None:
        sql += " LIMIT %s"
        params.append(args.limit)
    if args.offset is not None:
        sql += " OFFSET %s"
        params.append(args.offset)

    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(sql, params)
            for row in cur:
                _print_row(row)


def cmd_lucky(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    cols = _load_json_file_or_dash(args.cols_json, "list") if args.cols_json else None
    where, params = _build_where(filter_dict)
    col_clause = _col_list(cols)
    table = _qualify(args.table)

    sql = f"SELECT {col_clause} FROM {table} {where}"
    if args.sort:
        sql += f" ORDER BY {args.sort}"
    sql += " LIMIT 1"

    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(sql, params)
            row = cur.fetchone()
            if row is not None:
                _print_row(row)


def cmd_lookup(args):
    cols = _load_json_file_or_dash(args.cols_json, "list") if args.cols_json else None
    col_clause = _col_list(cols)
    table = _qualify(args.table)
    label_col = args.label_col

    sql = f"SELECT {col_clause} FROM {table} WHERE {label_col} = %s LIMIT 1"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(sql, [args.label])
            row = cur.fetchone()
            if row is not None:
                _print_row(row)


def cmd_exists(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    where, params = _build_where(filter_dict)
    table = _qualify(args.table)

    sql = f"SELECT 1 FROM {table} {where} LIMIT 1"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            row = cur.fetchone()
            print("true" if row is not None else "false")


def cmd_count(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    where, params = _build_where(filter_dict)
    table = _qualify(args.table)

    sql = f"SELECT COUNT(*) FROM {table} {where}"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            print(cur.fetchone()[0])


def cmd_random(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    cols = _load_json_file_or_dash(args.cols_json, "list") if args.cols_json else None
    where, params = _build_where(filter_dict)
    col_clause = _col_list(cols)
    table = _qualify(args.table)

    sql = f"SELECT {col_clause} FROM {table} {where} ORDER BY RANDOM() LIMIT 1"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(sql, params)
            row = cur.fetchone()
            if row is not None:
                _print_row(row)


def cmd_max(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    where, params = _build_where(filter_dict)
    table = _qualify(args.table)

    sql = f"SELECT MAX({args.col}) FROM {table} {where}"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            val = cur.fetchone()[0]
            print(_dumps(val))


def cmd_min(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    where, params = _build_where(filter_dict)
    table = _qualify(args.table)

    sql = f"SELECT MIN({args.col}) FROM {table} {where}"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            val = cur.fetchone()[0]
            print(_dumps(val))


def cmd_sum(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    where, params = _build_where(filter_dict)
    table = _qualify(args.table)

    sql = f"SELECT SUM({args.col}) FROM {table} {where}"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            val = cur.fetchone()[0]
            print(_dumps(val))


def cmd_distinct(args):
    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")
    where, params = _build_where(filter_dict)
    table = _qualify(args.table)

    sql = f"SELECT DISTINCT {args.col} FROM {table} {where} ORDER BY {args.col}"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            values = [row[0] for row in cur.fetchall()]
            print(_dumps(values))


def cmd_add(args):
    """Insert records from a JSONL file, with optional overwrite (upsert)."""
    label_col = args.label_col
    overwrite = args.overwrite

    try:
        with open(args.data_jsonl) as fh:
            lines = [line.strip() for line in fh if line.strip()]
    except OSError as exc:
        _die(f"cannot read {args.data_jsonl}: {exc}")

    if not lines:
        return  # nothing to insert

    records = []
    for i, line in enumerate(lines):
        try:
            records.append(json.loads(line))
        except json.JSONDecodeError as exc:
            _die(f"invalid JSON on line {i + 1} of {args.data_jsonl}: {exc}")

    columns = list(records[0].keys())
    table = _qualify(args.table)
    col_sql = ", ".join(columns)
    placeholders = ", ".join(["%s"] * len(columns))

    if overwrite:
        update_parts = ", ".join(
            f"{col} = EXCLUDED.{col}" for col in columns if col != label_col
        )
        conflict_sql = (
            f"ON CONFLICT ({label_col}) DO UPDATE SET {update_parts}"
            if update_parts
            else f"ON CONFLICT ({label_col}) DO NOTHING"
        )
        insert_sql = (
            f"INSERT INTO {table} ({col_sql}) VALUES ({placeholders}) {conflict_sql}"
        )
        with get_connection(dbname=args.dbname) as conn:
            with conn.cursor() as cur:
                cur.executemany(insert_sql, [list(r.values()) for r in records])
            conn.commit()
    else:
        # Pre-check for existing labels so we can report conflicts accurately.
        insert_sql = (
            f"INSERT INTO {table} ({col_sql}) VALUES ({placeholders}) "
            f"ON CONFLICT DO NOTHING"
        )
        attempted_labels = [r.get(label_col) for r in records]

        with get_connection(dbname=args.dbname) as conn:
            with conn.cursor() as cur:
                check_sql = (
                    f"SELECT {label_col} FROM {table} "
                    f"WHERE {label_col} = ANY(%s)"
                )
                cur.execute(check_sql, [attempted_labels])
                already_existing = {row[0] for row in cur.fetchall()}

                if already_existing:
                    existing_list = sorted(str(lbl) for lbl in already_existing)
                    _die(f"labels already exist: {existing_list}")

                cur.executemany(insert_sql, [list(r.values()) for r in records])
            conn.commit()


def cmd_update(args):
    try:
        with open(args.filter_json) as fh:
            filter_dict = json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        _die(f"cannot read {args.filter_json}: {exc}")

    if not filter_dict:
        _die("filter must be non-empty for update")

    try:
        with open(args.changes_json) as fh:
            changes = json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        _die(f"cannot read {args.changes_json}: {exc}")

    if not changes:
        _die("changes must be non-empty for update")

    table = _qualify(args.table)
    set_clause = ", ".join(f"{col} = %s" for col in changes)
    where_clause = " AND ".join(f"{col} = %s" for col in filter_dict)
    params = list(changes.values()) + list(filter_dict.values())

    sql = f"UPDATE {table} SET {set_clause} WHERE {where_clause}"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
        conn.commit()


def cmd_delete(args):
    try:
        with open(args.filter_json) as fh:
            filter_dict = json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        _die(f"cannot read {args.filter_json}: {exc}")

    if not filter_dict:
        _die("filter must be non-empty for delete")

    table = _qualify(args.table)
    where_clause = " AND ".join(f"{col} = %s" for col in filter_dict)
    params = list(filter_dict.values())

    sql = f"DELETE FROM {table} WHERE {where_clause}"
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
        conn.commit()


def cmd_execute(args):
    """Execute a DDL or DML statement from a file and commit."""
    try:
        with open(args.sql_file) as fh:
            sql = fh.read().strip()
    except OSError as exc:
        _die(f"cannot read {args.sql_file}: {exc}")
    if not sql:
        _die("sql_file is empty")
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql)
        conn.commit()
    print("OK")


def cmd_tables(args):
    sql = (
        "SELECT table_name FROM information_schema.tables "
        "WHERE table_schema = 'lmfdb' ORDER BY table_name"
    )
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql)
            names = [row[0] for row in cur.fetchall()]
            print(_dumps(names))


def cmd_columns(args):
    sql = (
        "SELECT column_name FROM information_schema.columns "
        "WHERE table_schema = 'lmfdb' AND table_name = %s "
        "ORDER BY ordinal_position"
    )
    with get_connection(dbname=args.dbname) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, [args.table])
            names = [row[0] for row in cur.fetchall()]
            print(_dumps(names))


# ---------------------------------------------------------------------------
# lmfdb_pipe: type-aware pipe-delimited output for Magma LoadAttr consumption
# ---------------------------------------------------------------------------

TYPENAME_TABLE = {
    "LMFDBCliffOrd":          "clifford_orders",
    "LMFDBGrpSL2Cliff":       "clifford_sl2",
    "LMFDBGrpSL2CliffGamma0": "clifford_gamma0",
    "LMFDBPSL2GrpCliffSub":   "clifford_subgroups",
}

# These must exactly match the *_ATTRS lists in magma/package-LMFDB.mag (alphabetical).
TYPENAME_ATTRS = {
    "LMFDBCliffOrd": sorted([
        "basis", "clifford_algebra", "dimension", "discriminant",
        "is_maximal", "is_norm_euclidean", "is_star_invariant",
        "label", "label_old", "timing",
    ]),
    "LMFDBGrpSL2Cliff": sorted([
        "abelian_rank", "betti_numbers", "cusp_representatives",
        "fundamental_domain", "fundamental_domain_infty", "homological_rank",
        "label", "manin_rank", "matrix_generators", "matrix_to_fpgroup",
        "num_cusps", "order", "relations", "side_pair", "side_pair_infty",
        "timing", "torsion", "volume",
    ]),
    # 17-field current format (matches LMFDBGrpSL2CliffGamma0_ATTRS in package-LMFDB.mag)
    "LMFDBGrpSL2CliffGamma0": sorted([
        "abelianization", "defining_element", "defining_element_label",
        "fp_coset_representatives", "fp_generators", "homological_rank",
        "index", "label", "level_norm", "manin_rank",
        "matrix_coset_representatives", "matrix_generators", "num_cusps",
        "order", "rank", "relations", "timing",
    ]),
    # 24-field current format (matches LMFDBPSL2GrpCliffSub_ATTRS in package-LMFDB.mag)
    "LMFDBPSL2GrpCliffSub": sorted([
        "abelian_rank", "coset_table", "cusp_representatives",
        "generators_fp", "generators_matrix", "homological_rank",
        "index", "involutions", "known_conjugate_intersection",
        "known_gamma0_level", "known_level_pdet", "label",
        "low_index_number", "manin_rank", "modular_symbols_labels",
        "num_cusps", "order", "prelabel", "provisional_ordinals",
        "relations", "right_transversal_fp", "right_transversal_matrix",
        "timing", "torsion",
    ]),
}


def _fmt_pipe_value(val, dtype):
    """Format a Python value as a Magma LoadAttr-compatible string."""
    if val is None:
        return "\\N"
    if dtype in ("integer", "bigint", "smallint", "numeric", "real", "double precision"):
        if isinstance(val, float) and val == int(val):
            return str(int(val))
        return str(val)
    if dtype == "boolean":
        return "t" if val else "f"
    if dtype == "jsonb":
        if isinstance(val, str):
            return val
        return json.dumps(val, separators=(",", ":"))
    return str(val)


def cmd_lmfdb_pipe(args):
    """Output pipe-delimited rows for Magma load_lmfdb_object consumption.

    Outputs one line per row; fields are | separated in TYPENAME_ATTRS order.
    Boolean columns output 't'/'f'; jsonb outputs compact JSON;
    NULL outputs \\N.  This avoids the LoadJsonb boolean-parsing bug.
    """
    typename = args.typename
    if typename not in TYPENAME_TABLE:
        _die(f"lmfdb_pipe: unknown typename {typename!r}")

    table = _qualify(TYPENAME_TABLE[typename])
    wanted = TYPENAME_ATTRS[typename]

    filter_dict = _load_json_file_or_dash(args.filter_json, "dict")

    where, params = _build_where(filter_dict)
    sql = f"SELECT * FROM {table} {where}"
    if args.limit is not None:
        sql += f" LIMIT {int(args.limit)}"

    with get_connection(dbname=args.dbname) as conn:
        # Get column types from information_schema
        with conn.cursor() as cur:
            cur.execute(
                "SELECT column_name, data_type FROM information_schema.columns "
                "WHERE table_schema = 'lmfdb' AND table_name = %s",
                [TYPENAME_TABLE[typename]],
            )
            db_cols = {r[0]: r[1] for r in cur.fetchall()}

        existing = [a for a in wanted if a in db_cols]

        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            # Select only existing columns to avoid errors on schema drift
            col_expr = ", ".join(f'"{a}"' for a in existing) if existing else "*"
            sql2 = f"SELECT {col_expr} FROM {table} {where}"
            if args.limit is not None:
                sql2 += f" LIMIT {int(args.limit)}"
            cur.execute(sql2, params)

            for row in cur:
                row_dict = dict(row)
                parts = []
                for attr in wanted:
                    if attr in row_dict:
                        parts.append(_fmt_pipe_value(row_dict[attr], db_cols.get(attr, "text")))
                    else:
                        parts.append("\\N")
                print("|".join(parts))


# ---------------------------------------------------------------------------
# Argument parser
# ---------------------------------------------------------------------------

def build_parser():
    parser = argparse.ArgumentParser(
        description="psycopg2 CLI for Magma database I/O",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    sub = parser.add_subparsers(dest="subcommand", required=True)

    # ------------------------------------------------------------------
    # search
    # ------------------------------------------------------------------
    p = sub.add_parser("search", help="Return rows matching a filter")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("filter_json", metavar="filter.json|-")
    p.add_argument("cols_json", metavar="cols.json|-", nargs="?", default=None)
    p.add_argument("--limit", type=int, default=None)
    p.add_argument("--offset", type=int, default=None)
    p.add_argument("--sort", default=None)
    p.set_defaults(func=cmd_search)

    # ------------------------------------------------------------------
    # lucky
    # ------------------------------------------------------------------
    p = sub.add_parser("lucky", help="Return the first row matching a filter")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("filter_json", metavar="filter.json|-")
    p.add_argument("cols_json", metavar="cols.json|-", nargs="?", default=None)
    p.add_argument("--sort", default=None)
    p.set_defaults(func=cmd_lucky)

    # ------------------------------------------------------------------
    # lookup
    # ------------------------------------------------------------------
    p = sub.add_parser("lookup", help="Look up a single row by label")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("label")
    p.add_argument("cols_json", metavar="cols.json|-", nargs="?", default=None)
    p.add_argument("--label-col", default="label")
    p.set_defaults(func=cmd_lookup)

    # ------------------------------------------------------------------
    # exists
    # ------------------------------------------------------------------
    p = sub.add_parser("exists", help="Check if any row matches a filter")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("filter_json", metavar="filter.json|-")
    p.set_defaults(func=cmd_exists)

    # ------------------------------------------------------------------
    # count
    # ------------------------------------------------------------------
    p = sub.add_parser("count", help="Count rows matching a filter")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("filter_json", metavar="filter.json|-")
    p.set_defaults(func=cmd_count)

    # ------------------------------------------------------------------
    # random
    # ------------------------------------------------------------------
    p = sub.add_parser("random", help="Return a random row matching a filter")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("filter_json", metavar="filter.json|-")
    p.add_argument("cols_json", metavar="cols.json|-", nargs="?", default=None)
    p.set_defaults(func=cmd_random)

    # ------------------------------------------------------------------
    # max / min / sum
    # ------------------------------------------------------------------
    for name, fn in [("max", cmd_max), ("min", cmd_min), ("sum", cmd_sum)]:
        p = sub.add_parser(name, help=f"Compute {name.upper()} of a column")
        p.add_argument("dbname")
        p.add_argument("table")
        p.add_argument("col")
        p.add_argument("filter_json", metavar="filter.json|-")
        p.set_defaults(func=fn)

    # ------------------------------------------------------------------
    # distinct
    # ------------------------------------------------------------------
    p = sub.add_parser("distinct", help="Return distinct values of a column")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("col")
    p.add_argument("filter_json", metavar="filter.json|-")
    p.set_defaults(func=cmd_distinct)

    # ------------------------------------------------------------------
    # add
    # ------------------------------------------------------------------
    p = sub.add_parser("add", help="Insert records from a JSONL file")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("data_jsonl", metavar="data.jsonl")
    p.add_argument("--overwrite", action="store_true", default=False)
    p.add_argument("--label-col", default="label")
    p.set_defaults(func=cmd_add)

    # ------------------------------------------------------------------
    # update
    # ------------------------------------------------------------------
    p = sub.add_parser("update", help="Update rows matching a filter")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("filter_json", metavar="filter.json")
    p.add_argument("changes_json", metavar="changes.json")
    p.set_defaults(func=cmd_update)

    # ------------------------------------------------------------------
    # delete
    # ------------------------------------------------------------------
    p = sub.add_parser("delete", help="Delete rows matching a filter")
    p.add_argument("dbname")
    p.add_argument("table")
    p.add_argument("filter_json", metavar="filter.json")
    p.set_defaults(func=cmd_delete)

    # ------------------------------------------------------------------
    # execute
    # ------------------------------------------------------------------
    p = sub.add_parser("execute", help="Execute a DDL/DML statement from a file and commit")
    p.add_argument("dbname")
    p.add_argument("sql_file", help="Path to file containing the SQL statement")
    p.set_defaults(func=cmd_execute)

    # ------------------------------------------------------------------
    # tables
    # ------------------------------------------------------------------
    p = sub.add_parser("tables", help="List tables in the lmfdb schema")
    p.add_argument("dbname")
    p.set_defaults(func=cmd_tables)

    # ------------------------------------------------------------------
    # columns
    # ------------------------------------------------------------------
    p = sub.add_parser("columns", help="List columns of a table")
    p.add_argument("dbname")
    p.add_argument("table")
    p.set_defaults(func=cmd_columns)

    # ------------------------------------------------------------------
    # lmfdb_pipe
    # ------------------------------------------------------------------
    p = sub.add_parser(
        "lmfdb_pipe",
        help="Output pipe-delimited rows for Magma load_lmfdb_object",
    )
    p.add_argument("dbname")
    p.add_argument("typename")
    p.add_argument("filter_json", metavar="filter.json|-")
    p.add_argument("--limit", type=int, default=None)
    p.set_defaults(func=cmd_lmfdb_pipe)

    return parser


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

def main():
    parser = build_parser()
    args = parser.parse_args()
    try:
        args.func(args)
    except psycopg2.Error as exc:
        _die(str(exc).strip())
    except SystemExit:
        raise
    except Exception as exc:
        _die(str(exc))


if __name__ == "__main__":
    main()
