#!/usr/bin/env python3
"""
Generate four LaTeX tables from DATA/subgroups/:
  1. Gaussian integers (2.1.m4.1W6TEV), Gamma0 subgroups
  2. Gaussian integers, low-index subgroups
  3. Hurwitz order (3.1_1.m64.42cfVP), Gamma0 subgroups
  4. Hurwitz order, low-index subgroups
"""

import glob, json, os, sys
from collections import Counter

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
SUBGROUPS_DIR = os.path.join(ROOT, "magma", "DATA", "subgroups")

ORDER_NAMES = {
    "2.1.m4.1W6TEV":   "Gaussian",
    "3.1_1.m64.42cfVP": "Hurwitz",
}

# ── parsing ──────────────────────────────────────────────────────────────────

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
    return [parse_field(p) for p in line.rstrip("\n").split("|")]


def load_all():
    rows = []
    for path in sorted(glob.glob(os.path.join(SUBGROUPS_DIR, "**", "*.txt"), recursive=True)):
        with open(path) as f:
            line = f.read().strip()
        if not line:
            continue
        fields = parse_line(line)
        if len(fields) < 19:
            continue
        gamma0_level = fields[7]
        ci = fields[6]
        if gamma0_level is not None:
            grp_type = "gamma0"
        elif ci is not None and ci != [] and ci != "[]":
            grp_type = "ci"
        else:
            grp_type = "sub"
        rows.append({
            "label":    fields[9],
            "order":    fields[13],
            "type":     grp_type,
            "index":    fields[5],
            "ab_rank":  fields[0],
            "torsion":  fields[18] if isinstance(fields[18], list) else
                        (json.loads(fields[18]) if isinstance(fields[18], str) and fields[18] not in ("", "[]") else []),
            "manin_rank":  fields[11],
            "homo_rank":   fields[4],
            "num_cusps":   fields[12],
            "pdet":     fields[8] if isinstance(fields[8], list) else
                        (json.loads(fields[8]) if isinstance(fields[8], str) and fields[8] not in ("", "[]") else None),
            "li_number":   fields[10] if fields[10] else 0,
        })
    return rows


# ── LaTeX helpers ─────────────────────────────────────────────────────────────

def fmt_torsion(t):
    """Format torsion invariants as LaTeX, e.g. [2,2,3] -> (Z/2)^{+2} + Z/3."""
    if not t:
        return "$0$"
    cnt = Counter(t)
    parts = []
    for n in sorted(cnt):
        k = cnt[n]
        if k == 1:
            parts.append(r"\ZZ/%d\ZZ" % n)
        else:
            parts.append(r"(\ZZ/%d\ZZ)^{\oplus %d}" % (n, k))
    return "$" + r" \oplus ".join(parts) + "$"


def fmt_pdet(p):
    if p is None or p == [0, 1]:
        return r"$-$"
    if isinstance(p, list) and len(p) == 2:
        n, d = p
        if d == 1:
            return "$%d$" % n
        return r"$\tfrac{%d}{%d}$" % (n, d)
    return str(p)


def fmt_label_short(label):
    """Return just the last component of the label (the base62 hash or index.hash)."""
    parts = label.split(".")
    return r"\texttt{%s}" % ".".join(parts[-2:])


def fmt_label_full(label):
    return r"\texttt{\small %s}" % label


# ── table builders ────────────────────────────────────────────────────────────

GAMMA0_HEADER = r"""\hline
\textbf{label (last 2 parts)} & \textbf{idx} & \textbf{pdet} & \textbf{ab} & \textbf{torsion} & \textbf{man} & \textbf{hom} & \textbf{cusps} \\
\hline"""

SUB_HEADER = r"""\hline
\textbf{label (last 2 parts)} & \textbf{idx} & \textbf{li\#} & \textbf{ab} & \textbf{torsion} & \textbf{man} & \textbf{hom} & \textbf{cusps} \\
\hline"""


def gamma0_row(r):
    cols = [
        fmt_label_short(r["label"]),
        "$%s$" % r["index"],
        fmt_pdet(r["pdet"]),
        "$%s$" % r["ab_rank"],
        fmt_torsion(r["torsion"]),
        "$%s$" % r["manin_rank"],
        "$%s$" % r["homo_rank"],
        "$%s$" % r["num_cusps"],
    ]
    return " & ".join(cols) + r" \\"


def sub_row(r):
    li = r["li_number"] if r["li_number"] else r"$-$"
    cols = [
        fmt_label_short(r["label"]),
        "$%s$" % r["index"],
        "$%s$" % li if isinstance(li, int) else li,
        "$%s$" % r["ab_rank"],
        fmt_torsion(r["torsion"]),
        "$%s$" % r["manin_rank"],
        "$%s$" % r["homo_rank"],
        "$%s$" % r["num_cusps"],
    ]
    return " & ".join(cols) + r" \\"


def make_longtable(rows, row_fn, header, col_spec, caption, label):
    lines = []
    lines.append(r"{\footnotesize")
    lines.append(r"\begin{longtable}{%s}" % col_spec)
    lines.append(r"\caption{%s} \label{%s} \\" % (caption, label))
    lines.append(header)
    lines.append(r"\endfirsthead")
    lines.append(r"\multicolumn{8}{c}{\tablename\ \thetable{} -- continued} \\")
    lines.append(header)
    lines.append(r"\endhead")
    lines.append(r"\hline")
    lines.append(r"\endfoot")
    for r in rows:
        lines.append(row_fn(r))
    lines.append(r"\end{longtable}")
    lines.append(r"}")
    return "\n".join(lines)


def make_table(rows, row_fn, header, col_spec, caption, label):
    lines = []
    lines.append(r"\begin{table}[h]")
    lines.append(r"\begin{center}")
    lines.append(r"{\footnotesize")
    lines.append(r"\begin{tabular}{%s}" % col_spec)
    lines.append(header)
    for r in rows:
        lines.append(row_fn(r))
    lines.append(r"\hline")
    lines.append(r"\end{tabular}")
    lines.append(r"}")
    lines.append(r"\end{center}")
    lines.append(r"\caption{%s}" % caption)
    lines.append(r"\label{%s}" % label)
    lines.append(r"\end{table}")
    return "\n".join(lines)


# ── main ──────────────────────────────────────────────────────────────────────

def main():
    rows = load_all()

    gaussian_g0  = sorted([r for r in rows if r["order"] == "2.1.m4.1W6TEV"   and r["type"] == "gamma0"],
                           key=lambda r: (r["index"], r["label"]))
    gaussian_sub = sorted([r for r in rows if r["order"] == "2.1.m4.1W6TEV"   and r["type"] == "sub"],
                          key=lambda r: (r["index"], r["li_number"], r["label"]))
    hurwitz_g0   = sorted([r for r in rows if r["order"] == "3.1_1.m64.42cfVP" and r["type"] == "gamma0"],
                           key=lambda r: (r["index"], r["label"]))
    hurwitz_sub  = sorted([r for r in rows if r["order"] == "3.1_1.m64.42cfVP" and r["type"] == "sub"],
                          key=lambda r: (r["index"], r["li_number"], r["label"]))

    col_spec = "|l|r|r|r|l|r|r|r|"

    # 1. Gaussian Gamma0
    print(make_table(
        gaussian_g0, gamma0_row, GAMMA0_HEADER, col_spec,
        r"$\Gamma_0(\alpha)$ subgroups of $\PSL_2(\ZZ[i])$ (Gaussian integers). "
        r"Columns: index in $\PSL_2(\ZZ[i])$; pseudodeterminant $\Delta(\alpha)$; "
        r"free rank of abelianization; torsion of abelianization; Manin symbol rank; "
        r"homological rank; number of cusps.",
        "tab:gaussian-gamma0",
    ))

    print()

    # 2. Gaussian low-index (longtable — 356 rows)
    print(make_longtable(
        gaussian_sub, sub_row, SUB_HEADER, col_spec,
        r"Low-index subgroups of $\PSL_2(\ZZ[i])$ (Gaussian integers). "
        r"Columns: index in $\PSL_2(\ZZ[i])$; position in \texttt{LowIndexSubgroups} enumeration; "
        r"free rank of abelianization; torsion; Manin symbol rank; homological rank; number of cusps.",
        "tab:gaussian-low-index",
    ))

    print()

    # 3. Hurwitz Gamma0
    print(make_table(
        hurwitz_g0, gamma0_row, GAMMA0_HEADER, col_spec,
        r"$\Gamma_0(\alpha)$ subgroups of $\PSL_2(\Ocal_3)$ (Hurwitz order). "
        r"Same columns as Table~\ref{tab:gaussian-gamma0}.",
        "tab:hurwitz-gamma0",
    ))

    print()

    # 4. Hurwitz low-index
    print(make_table(
        hurwitz_sub, sub_row, SUB_HEADER, col_spec,
        r"Low-index subgroups of $\PSL_2(\Ocal_3)$ (Hurwitz order). "
        r"Same columns as Table~\ref{tab:gaussian-low-index}.",
        "tab:hurwitz-low-index",
    ))


if __name__ == "__main__":
    main()
