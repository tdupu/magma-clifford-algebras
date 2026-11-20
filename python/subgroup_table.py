#!/usr/bin/env python3
"""
Print a summary table of all serialized subgroups in DATA/subgroups/.

Fields shown (from LMFDBPSL2GrpCliffSub, alphabetical index):
  [0]  abelian_rank
  [4]  homological_rank
  [5]  index
  [6]  known_conjugate_intersection
  [7]  known_gamma0_level
  [8]  known_level_pdet
  [9]  label
  [10] low_index_number
  [11] manin_rank
  [12] num_cusps
  [13] order
  [18] torsion
"""

import glob
import json
import os
import sys

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
SUBGROUPS_DIR = os.path.join(ROOT, "magma", "DATA", "subgroups")


def parse_field(s):
    s = s.strip()
    if s == "" or s == " ":
        return None
    if s.startswith('"') and s.endswith('"'):
        inner = s[1:-1]
        if inner == "":
            return None
        try:
            return json.loads(inner)
        except Exception:
            return inner
    try:
        return json.loads(s)
    except Exception:
        pass
    try:
        return int(s)
    except Exception:
        pass
    try:
        return float(s)
    except Exception:
        pass
    return s


def parse_line(line):
    parts = line.rstrip("\n").split("|")
    return [parse_field(p) for p in parts]


def fmt_torsion(t):
    if t is None or t == [] or t == "[]":
        return "[]"
    if isinstance(t, list):
        return "[" + ",".join(str(x) for x in t) + "]"
    return str(t)


def fmt_pdet(p):
    if p is None or p == [0, 1]:
        return "—"
    if isinstance(p, list) and len(p) == 2:
        n, d = p
        if d == 1:
            return str(n)
        return f"{n}/{d}"
    return str(p)


def group_type(fields):
    gamma0_level = fields[7]
    ci = fields[6]
    if gamma0_level is not None:
        return "Γ₀"
    if ci is not None and ci != [] and ci != "[]":
        return "CI"
    return "sub"


def load_all():
    rows = []
    pattern = os.path.join(SUBGROUPS_DIR, "**", "*.txt")
    for path in sorted(glob.glob(pattern, recursive=True)):
        with open(path) as f:
            line = f.read().strip()
        if not line:
            continue
        fields = parse_line(line)
        if len(fields) < 19:
            print(f"WARNING: {os.path.basename(path)} has only {len(fields)} fields", file=sys.stderr)
            continue
        rows.append({
            "label":          fields[9],
            "order":          fields[13],
            "type":           group_type(fields),
            "index":          fields[5],
            "ab_rank":        fields[0],
            "torsion":        fmt_torsion(fields[18]),
            "manin_rank":     fields[11],
            "homo_rank":      fields[4],
            "num_cusps":      fields[12],
            "pdet":           fmt_pdet(fields[8]),
            "li_number":      fields[10] if fields[10] else 0,
        })
    return rows


def print_table(rows):
    if not rows:
        print("No subgroup files found.")
        return

    rows.sort(key=lambda r: (r["order"], r["index"] or 0, str(r["label"])))

    COLS = [
        ("label",      "label",      40),
        ("type",       "type",        5),
        ("index",      "idx",         5),
        ("li_number",  "li#",         5),
        ("ab_rank",    "ab_rk",       6),
        ("torsion",    "torsion",     12),
        ("manin_rank", "man_rk",      7),
        ("homo_rank",  "hom_rk",      7),
        ("num_cusps",  "cusps",       6),
        ("pdet",       "pdet",        8),
    ]

    def cell(row, key, width):
        v = row.get(key, "")
        if v is None:
            v = "—"
        return str(v).ljust(width)

    header = "  ".join(h.ljust(w) for _, h, w in COLS)
    sep    = "  ".join("-" * w for _, _, w in COLS)

    current_order = None
    print(header)
    print(sep)
    for row in rows:
        if row["order"] != current_order:
            if current_order is not None:
                print()
            current_order = row["order"]
            print(f"  order: {current_order}")
        line = "  ".join(cell(row, k, w) for k, _, w in COLS)
        print(line)


if __name__ == "__main__":
    rows = load_all()
    print(f"Total subgroups: {len(rows)}\n")
    print_table(rows)
