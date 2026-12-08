#!/usr/bin/env python3
"""
Generate the markdown tables under hecke/magma/DATA/tables/.

Structure:
    magma/DATA/tables/
    phase-{01..10}/{1-positive-ab_rank, 2-hom_rank-pending,
                    3-hom_rank-computed, 4-positive-hom_rank,
                    5-hecke-eigenvectors,
                    6-hecke-modules}.md                   (60 tables)
    snf-tracker.md                                          (1 table)
    gamma0-completeness.{md,json}                           (cache-based census)
    hecke-module-tracker.md                                (1 table)
    priority-hom_rank/phase-{01..10}.md                     (10 tables)
    priority-cbmf/phase-{01..10}.md                         (10 tables)
    priority-hecke-gamma0-ab/phase-{01..10}.md              (10 tables)

Filter: 5 target orders (maximal + star-invariant + Clifford-Euclidean +
label ends `.1`), sorted by d = a*b:
    3.1_1 (d=1), 3.1_2 (d=2), 3.1_3 (d=3), 3.2_2 (d=4), 3.1_7 (d=7)
"""
import os
import sys
import ast
import json
import re
from pathlib import Path
from datetime import datetime

REPO = Path(__file__).resolve().parents[1]  # scripts/gen-tables.py → repo root
DATA_GAMMA0 = REPO / "DATA/gamma0"
DATA_CBMF = REPO / "DATA/cbmf_gamma0_eigenforms"
DATA_HECKE_MODULES = REPO / "DATA/hecke_gamma0_abelianization"
DATA_ORDER_SNFS = REPO / "DATA/order_snfs"
DATA_ORDERS = REPO / "DATA/orders"
TABLES = REPO / "DATA/tables"

# Orders sorted by d = a*b (smallest first) per Taylor
ORDERS = [
    ("3.1_1.m64.1.2.1.4.2.1.1",             1, "Hurwitz",                  "-1, -1"),
    ("3.1_2.m64.32.16.1.4.2.1.1",           2, "Q(√-2) quat",              "-1, -2"),
    ("3.1_3.m144.48.24.1.9.3.1.1",          3, "Q(√-3) quat",              "-1, -3"),
    ("3.2_2.m64.64.8.1.4.2.1.1",            4, "Q(√-2)-double quat",       "-2, -2"),
    ("3.1_7.m784.112.56.1.49.7.1.1",        7, "Q(√-7) quat",              "-1, -7"),
]

PHASES = [
    (1,     1,  200),
    (2,   201,  400),
    (3,   401,  600),
    (4,   601,  800),
    (5,   801, 1000),
    (6,  1001, 1200),
    (7,  1201, 1400),
    (8,  1401, 1600),
    (9,  1601, 1800),
    (10, 1801, 2000),
]

PRIMES = [2, 3, 5, 7, 11, 13, 17]
HIGH_INDEX_THRESHOLD = 1000

GAMMA0_HECKE_PACKET_ATTRS = sorted([
    "ab_rank", "charpolys", "common_eigenspace_dims", "eigenpackets",
    "gamma0_label", "hecke_prime_bound", "hecke_primes", "index", "label",
    "operator_metadata", "operators", "order", "pdet", "status", "timing",
])

GAMMA0_HECKE_PACKET_JSONB = {
    "charpolys", "common_eigenspace_dims", "eigenpackets", "hecke_primes",
    "operator_metadata", "operators",
}

GAMMA0_HECKE_PACKET_INTS = {
    "ab_rank", "hecke_prime_bound", "index", "pdet",
}


def read_gamma0_row(path: Path) -> dict:
    """Read a gamma0 record (single-line pipe-delimited TSV, 17 cols)."""
    line = path.read_text(errors="replace").strip()
    fields = line.split("|")
    if len(fields) < 13:
        return None
    ab_str = fields[0]
    # ab_rank = count of zero entries in abelianization
    clean = ab_str.strip("[]")
    parts = [p.strip() for p in clean.split(",") if p.strip()]
    ab_rank = sum(1 for p in parts if p == "0")
    # pdet from label suffix (last-but-one dotted component)
    label = path.name
    label_parts = label.split(".")
    pdet = label_parts[-2] if len(label_parts) >= 2 else "?"
    return {
        "label": label,
        "abelianization": ab_str,
        "ab_rank": ab_rank,
        "hom_rank": fields[5],
        "index": fields[6],
        "manin_rank": fields[9],
        "num_cusps": fields[12] if len(fields) > 12 else "\\N",
        "pdet": pdet,
    }


def all_rows_for_order(order: str) -> list:
    """Return all gamma0 rows for the order, sorted by (pdet, orbit)."""
    d = DATA_GAMMA0 / order
    if not d.is_dir():
        return []
    rows = []
    for f in sorted(d.iterdir()):
        if not f.is_file():
            continue
        r = read_gamma0_row(f)
        if r:
            rows.append(r)
    # Sort by numeric pdet then numeric orbit
    def sortkey(r):
        parts = r["label"].split(".")
        try:
            return (int(parts[-2]), int(parts[-1]))
        except (ValueError, IndexError):
            return (99999, 99999)
    rows.sort(key=sortkey)
    return rows


def within_phase(row, lo, hi):
    try:
        idx = int(row["index"])
        return lo <= idx <= hi
    except (ValueError, KeyError):
        return False


def row_index(row) -> int:
    try:
        return int(row["index"])
    except (ValueError, KeyError, TypeError):
        return -1


def is_computed(row):
    return row["hom_rank"] not in ("\\N", "", None)


def is_positive_ab(row):
    return row["ab_rank"] > 0


def is_positive_hom(row):
    try:
        return int(row["hom_rank"]) > 0
    except (ValueError, TypeError):
        return False


def is_high_index(row):
    return row_index(row) > HIGH_INDEX_THRESHOLD


TODAY = datetime.now().strftime("%Y-%m-%d")


COLS = ["Group label", "Index", "pdet", "num_cusps", "Abelianization", "ab_rank", "hom_rank", "manin_rank"]
HDR = "| " + " | ".join(COLS) + " |"
SEP = "|" + "|".join(["---" if c in ("Group label", "Abelianization") else "---:" for c in COLS]) + "|"


def row_md(order: str, r: dict) -> str:
    return (
        f"| `{r['label']}` | {r['index']} | {r['pdet']} | {r['num_cusps']} "
        f"| {r['abelianization']} | {r['ab_rank']} | {r['hom_rank']} | {r['manin_rank']} |"
    )


def order_from_gamma0_label(label: str) -> str:
    """Return <order_label> from a Gamma0 label <order_label>.<pdet>.<ordinal>."""
    parts = label.rsplit(".", 2)
    if len(parts) != 3:
        raise ValueError(f"cannot derive order label from Gamma0 label: {label}")
    return parts[0]


def gamma0_label_from_cbmf_label(label: str) -> str:
    """Return <gamma0_label> from <gamma0_label>-<suffix>."""
    return label.rsplit("-", 1)[0]


def read_cbmf_row(path: Path):
    """Read one cbmf_gamma0_eigenform flat-file row."""
    lines = [
        line for line in path.read_text(errors="replace").splitlines()
        if line and not line.startswith("#")
    ]
    if not lines:
        return None
    fields = lines[0].split("|")
    if len(fields) < 10:
        return None
    try:
        eigs = ast.literal_eval(fields[0])
        primes = ast.literal_eval(fields[5])
    except (SyntaxError, ValueError):
        return None
    label = fields[7]
    return {
        "label": label,
        "gamma0_label": gamma0_label_from_cbmf_label(label),
        "hecke_eigs": eigs,
        "hecke_primes": primes,
    }


def cbmf_rows_for_order(order: str) -> dict:
    """Return stored CBMF rows keyed by Gamma0 label."""
    d = DATA_CBMF / order
    if not d.is_dir():
        return {}
    by_gamma0 = {}
    for f in sorted(d.iterdir()):
        if not f.is_file():
            continue
        r = read_cbmf_row(f)
        if not r:
            continue
        by_gamma0.setdefault(r["gamma0_label"], []).append(r)
    for rows in by_gamma0.values():
        rows.sort(key=lambda r: r["label"])
    return by_gamma0


def _parse_packet_field(attr: str, raw: str):
    if raw == r"\N":
        return None
    if attr in GAMMA0_HECKE_PACKET_JSONB:
        return json.loads(raw)
    if attr in GAMMA0_HECKE_PACKET_INTS:
        return int(raw)
    return raw


def read_hecke_packet_flat_row(path: Path):
    """Read one flat-file LMFDBGamma0HeckePacket record."""
    lines = [
        line for line in path.read_text(errors="replace").splitlines()
        if line and not line.startswith("#")
    ]
    if not lines:
        return None
    fields = lines[0].split("|")
    if len(fields) != len(GAMMA0_HECKE_PACKET_ATTRS):
        return None
    row = {
        attr: _parse_packet_field(attr, raw)
        for attr, raw in zip(GAMMA0_HECKE_PACKET_ATTRS, fields)
    }
    row["_path"] = path
    row["_format"] = "lmfdb"
    row["computed_primes"] = row.get("hecke_primes")
    row["compatible_primes"] = row.get("hecke_primes")
    row["basis_incompatible_primes"] = []
    row["tf_rank"] = row.get("ab_rank")
    return row


def read_hecke_module_row(path: Path):
    """Read one fast abelianization Hecke-module record."""
    if path.suffix != ".json":
        return read_hecke_packet_flat_row(path)

    try:
        row = json.loads(path.read_text(errors="replace"))
    except (json.JSONDecodeError, OSError):
        return None
    if "label" not in row:
        return None
    row["_path"] = path
    row["_format"] = "json"
    row.setdefault("hecke_primes", row.get("computed_primes"))
    row.setdefault("ab_rank", row.get("tf_rank"))
    return row


def hecke_module_rows_for_order(order: str) -> dict:
    """Return Hecke-module records keyed by Gamma0 label."""
    d = DATA_HECKE_MODULES / order
    if not d.is_dir():
        return {}
    by_gamma0 = {}
    for f in sorted(d.iterdir()):
        if not f.is_file():
            continue
        r = read_hecke_module_row(f)
        if not r:
            continue
        old = by_gamma0.get(r["label"])
        if old is None or old.get("_format") == "json" and r.get("_format") == "lmfdb":
            by_gamma0[r["label"]] = r
    return by_gamma0


def cbmf_ap(row: dict, p: int) -> str:
    """Return the Q-rational a_p for p, or tbd if not stored/1-dimensional."""
    try:
        idx = row["hecke_primes"].index(p)
    except ValueError:
        return "tbd"
    eig = row["hecke_eigs"][idx]
    if isinstance(eig, list) and len(eig) == 1:
        return str(eig[0])
    return "tbd"


def write_phase_table(phase_dir: Path, filename: str, header_title: str, description: str, rows_by_order: dict):
    """Write a per-phase table with rows_by_order[order_label] = [rows]."""
    lines = [f"# {header_title}", "", description, "",
             f"Regenerated {TODAY}. See `../snf-tracker.md` for cross-phase view.", ""]
    total = sum(len(rs) for rs in rows_by_order.values())
    lines.append(f"**Total: {total} rows.**\n")
    for order, d, desc, sig in ORDERS:
        rs = rows_by_order.get(order, [])
        if not rs:
            continue
        lines.append(f"## {order}  ({desc}, d={d}, signature=({sig}))\n")
        lines.append(f"{len(rs)} rows in this bucket.\n")
        lines.append(HDR)
        lines.append(SEP)
        for r in rs:
            lines.append(row_md(order, r))
        lines.append("")
    (phase_dir / filename).write_text("\n".join(lines) + "\n")


def write_hecke_table(phase_dir: Path, positive_hom_by_order: dict, cbmf_by_order: dict):
    """Type 5 — Hecke eigenvector table (blank a_p for p | pdet)."""
    lines = [
        "# Hecke Eigenvectors for Γ₀(α) with positive homological rank",
        "",
        "Per row: group label, associated cbmf label (if any), and a_p for p ∈ {2, 3, 5, 7, 11, 13, 17}.",
        "Blank a_p means p divides pdet(α) — Hecke operator not usable in the eigenbasis.",
        "",
        f"Regenerated {TODAY}.",
        "",
    ]
    total = 0
    for order, rs in positive_hom_by_order.items():
        for r in rs:
            total += max(1, len(cbmf_by_order.get(order, {}).get(r["label"], [])))
    lines.append(f"**Total: {total} rows.**\n")
    cbmf_hdr = "| Group label | cbmf label | " + " | ".join(f"a_{p}" for p in PRIMES) + " |"
    cbmf_sep = "|---|---|" + "|".join(["---:"] * len(PRIMES)) + "|"
    for order, d, desc, sig in ORDERS:
        rs = positive_hom_by_order.get(order, [])
        if not rs:
            continue
        lines.append(f"## {order}  ({desc}, d={d})\n")
        lines.append(cbmf_hdr)
        lines.append(cbmf_sep)
        for r in rs:
            try:
                pdet = int(r["pdet"])
            except ValueError:
                pdet = 0
            cbmfs = cbmf_by_order.get(order, {}).get(r["label"], [])
            if not cbmfs:
                aps = []
                for p in PRIMES:
                    if pdet > 0 and pdet % p == 0:
                        aps.append("")   # blank when p divides pdet
                    else:
                        aps.append("tbd")  # not yet computed
                lines.append(f"| `{r['label']}` | tbd | " + " | ".join(aps) + " |")
                continue

            for cbmf in cbmfs:
                aps = []
                for p in PRIMES:
                    if pdet > 0 and pdet % p == 0:
                        aps.append("")   # blank when p divides pdet
                    else:
                        aps.append(cbmf_ap(cbmf, p))
                lines.append(f"| `{r['label']}` | `{cbmf['label']}` | " + " | ".join(aps) + " |")
        lines.append("")
    (phase_dir / "5-hecke-eigenvectors.md").write_text("\n".join(lines).rstrip() + "\n")


def list_cell(value) -> str:
    if value is None:
        return "tbd"
    if value == []:
        return "[]"
    return "[" + ", ".join(str(x) for x in value) + "]"


def seconds_cell(value) -> str:
    if value in (None, ""):
        return "tbd"
    try:
        return f"{float(value):.2f}"
    except (TypeError, ValueError):
        return str(value)


def module_prime_timing_cell(module: dict) -> str:
    metadata = module.get("operator_metadata", [])
    if metadata:
        return ", ".join(
            f"{op.get('prime')}: {seconds_cell(op.get('seconds'))}s"
            for op in metadata
        )
    ops = module.get("operators", [])
    if not ops:
        return "tbd"
    return ", ".join(
        f"{op.get('prime')}: {seconds_cell(op.get('seconds'))}s"
        for op in ops
    )


def module_charpoly_cell(module: dict) -> str:
    cps = module.get("charpolys", [])
    if cps:
        return ", ".join(f"T_{cp.get('prime')}" for cp in cps)
    ops = module.get("operators", [])
    if not ops:
        return "tbd"
    # Full characteristic polynomials live in the JSON DATA record.  Keep the
    # markdown table compact enough to scan.
    return ", ".join(f"T_{op.get('prime')}" for op in ops if op.get("charpoly"))


def markdown_cell(text: str) -> str:
    """Escape characters that would break a markdown table cell."""
    return str(text).replace("|", "&#124;")


# A markdown table cell is a display surface, not the record of truth: the
# DATA packet holds the full value. Bound the cell so that one pathological
# eigenvalue cannot inflate a tracked table to hundreds of megabytes.
MAX_EIGENVALUE_CELL = 200


def elide(text: str) -> str:
    """Bound a rendered cell, marking visibly that it was elided."""
    if len(text) <= MAX_EIGENVALUE_CELL:
        return text
    return text[:MAX_EIGENVALUE_CELL] + f"…[elided, {len(text)} chars]"


def polynomial_text(coefficients) -> str:
    """Format [[num, den], ...] low-to-high coefficients as a polynomial in x."""
    terms = []
    for power, coefficient in reversed(list(enumerate(coefficients))):
        num, den = coefficient[0], coefficient[1]
        if num == 0:
            continue
        scalar = str(num) if den == 1 else f"{num}/{den}"
        if power == 0:
            terms.append(scalar)
            continue
        variable = "x" if power == 1 else f"x^{power}"
        if scalar == "1":
            terms.append(variable)
        elif scalar == "-1":
            terms.append(f"-{variable}")
        else:
            terms.append(f"{scalar}*{variable}")
    if not terms:
        return "0"
    out = terms[0]
    for term in terms[1:]:
        out += term if term.startswith("-") else f"+{term}"
    return out


def eigenvalue_text(value) -> str:
    """Compactly format one stored Hecke eigenvalue."""
    # Number-field eigenvalue: ["nf", coordinates over the block field,
    # minimal polynomial]. The minimal polynomial is the Galois-orbit
    # invariant, so it is what identifies the eigenvalue in a table.
    if isinstance(value, list) and len(value) == 3 and value[0] == "nf":
        return markdown_cell(elide(f"root of {polynomial_text(value[2])}"))
    if isinstance(value, list) and len(value) == 2:
        if value[0] == "raw":
            return markdown_cell(elide(str(value[1])))
        if isinstance(value[0], int) and isinstance(value[1], int):
            return str(value[0]) if value[1] == 1 else f"{value[0]}/{value[1]}"
    return markdown_cell(elide(json.dumps(value, separators=(",", ":"))))


def module_eigenvalue_cell(module: dict) -> str:
    packets = module.get("eigenpackets", [])
    primes = module_hecke_primes(module) or []
    if not packets:
        if module_status_for_label(module).startswith("not_split"):
            return "not scalar-split"
        return "not recorded"

    chunks = []
    for packet in packets:
        eigs = packet.get("hecke_eigs") or []
        pairs = [
            f"T_{p}={eigenvalue_text(eig)}"
            for p, eig in zip(primes, eigs)
        ]
        dim = packet.get("dimension", "tbd")
        chunks.append(f"dim {dim}: " + ", ".join(pairs))
    return "<br>".join(chunks)


def module_data_link(module: dict, from_phase_dir: bool) -> str:
    path = module.get("_path")
    if not path:
        return "tbd"
    base = TABLES / "phase-01" if from_phase_dir else TABLES
    rel = os.path.relpath(path, start=base)
    label = "json" if module.get("_format") == "json" else "data"
    return f"[{label}]({rel})"


def module_status_for_label(module: dict) -> str:
    if not module:
        return "not_started"
    return module.get("status", "unknown")


def module_hecke_primes(module: dict):
    return module.get("hecke_primes") or module.get("computed_primes")


def module_ab_rank(module: dict):
    return module.get("ab_rank", module.get("tf_rank", "tbd"))


def module_total_seconds(module: dict):
    if module.get("total_seconds") is not None:
        return module.get("total_seconds")
    timing = module.get("timing") or ""
    m = re.search(r"total=([0-9.]+)s", timing)
    if m:
        return m.group(1)
    return None


def module_eigenpacket_dims(module: dict):
    packets = module.get("eigenpackets", [])
    if packets:
        return [ep.get("dimension") for ep in packets]
    return module.get("common_eigenspace_dims")


def write_hecke_module_table(phase_dir: Path, positive_hom_by_order: dict, modules_by_order: dict):
    """Type 6 — computed Hecke modules on H_1(Gamma0, Q)."""
    lines = [
        "# Hecke Modules on Γ₀(α) Abelianization",
        "",
        "Records computed by the fast stored-transversal abelianization route.",
        "This table includes both scalar-split CBMF cases and non-split Hecke modules.",
        "Full matrices and characteristic polynomials are stored in the linked DATA files.",
        "",
        f"Regenerated {TODAY}.",
        "",
    ]
    total = sum(len(rs) for rs in positive_hom_by_order.values())
    lines.append(f"**Total: {total} rows.**\n")
    hdr = (
        "| Group label | Status | Hecke primes | ab_rank | Common eigenspace dims "
        "| Eigenpacket dims | Hecke eigenvalues | Total s | Prime timings | Charpolys | DATA |"
    )
    sep = "|---|---|---|---:|---|---|---|---:|---|---|---|"
    for order, d, desc, sig in ORDERS:
        rs = positive_hom_by_order.get(order, [])
        if not rs:
            continue
        lines.append(f"## {order}  ({desc}, d={d})\n")
        lines.append(hdr)
        lines.append(sep)
        for r in rs:
            module = modules_by_order.get(order, {}).get(r["label"])
            if not module:
                lines.append(
                    f"| `{r['label']}` | not_started | tbd | {r['ab_rank']} | tbd "
                    "| tbd | tbd | tbd | tbd | tbd | tbd |"
                )
                continue
            lines.append(
                f"| `{r['label']}` | {module_status_for_label(module)} "
                f"| {list_cell(module_hecke_primes(module))} "
                f"| {module_ab_rank(module)} "
                f"| {list_cell(module.get('common_eigenspace_dims'))} "
                f"| {list_cell(module_eigenpacket_dims(module))} "
                f"| {module_eigenvalue_cell(module)} "
                f"| {seconds_cell(module_total_seconds(module))} "
                f"| {module_prime_timing_cell(module)} "
                f"| {module_charpoly_cell(module)} "
                f"| {module_data_link(module, True)} |"
            )
        lines.append("")
    (phase_dir / "6-hecke-modules.md").write_text("\n".join(lines).rstrip() + "\n")


def write_priority_hom_rank(prio_dir: Path, phase_num: int, rows_by_order: dict):
    """One priority.conf entry per line for pending hom_rank items in this phase."""
    lo, hi = PHASES[phase_num - 1][1], PHASES[phase_num - 1][2]
    high_index_rows = []
    for rs in rows_by_order.values():
        high_index_rows.extend(r for r in rs if is_high_index(r))

    lines = [
        f"# Priority: hom_rank compute list — Phase {phase_num} (idx {lo}-{hi})",
        f"# Regenerated {TODAY}. Plain text — one dispatch/priority.conf entry per line.",
        "# Queue with: append the step=... lines to dispatch/priority.conf.",
    ]
    if high_index_rows:
        lines.extend([
            f"# WARNING: {len(high_index_rows)} ranks-gamma0 entries have group index > {HIGH_INDEX_THRESHOLD}.",
            "# Do not bulk-queue high-index rank entries during normal table updates.",
            "# Queue them one at a time, or in a deliberately quiet-box window, and monitor memory.",
        ])
    lines.append("")
    for order, d, desc, sig in ORDERS:
        rs = rows_by_order.get(order, [])
        if not rs:
            continue
        lines.append(f"# --- {order}  ({desc}, d={d}) — {len(rs)} pending ---")
        for r in rs:
            item_order = order_from_gamma0_label(r["label"])
            if is_high_index(r):
                lines.append(
                    f"# HIGH-INDEX ranks-gamma0: index={r['index']} > {HIGH_INDEX_THRESHOLD}; "
                    "queue this manually, not as part of a bulk phase append."
                )
            lines.append(f"step=ranks-gamma0 order={item_order} item={r['label']} do_over=true")
    (prio_dir / f"phase-{phase_num:02d}.md").write_text("\n".join(lines).rstrip() + "\n")
    return high_index_rows


def write_priority_cbmf(prio_dir: Path, phase_num: int, rows_by_order: dict, cbmf_by_order: dict, modules_by_order: dict):
    """One priority.conf entry per line for cbmf-gamma0 items needing eigenform compute."""
    lo, hi = PHASES[phase_num - 1][1], PHASES[phase_num - 1][2]
    lines = [
        f"# Priority: cbmf-gamma0 compute list — Phase {phase_num} (idx {lo}-{hi})",
        f"# Regenerated {TODAY}. Plain text — one dispatch/priority.conf entry per line.",
        "# Includes ONLY Γ₀(α) with positive homological rank (cusp-form candidates).",
        "# Queue with: append the step=... lines to dispatch/priority.conf.",
        "",
    ]
    for order, d, desc, sig in ORDERS:
        rs = rows_by_order.get(order, [])
        if not rs:
            continue
        lines.append(f"# --- {order}  ({desc}, d={d}) — {len(rs)} candidates ---")
        for r in rs:
            if cbmf_by_order.get(order, {}).get(r["label"], []):
                continue
            module = modules_by_order.get(order, {}).get(r["label"])
            if module:
                status = module_status_for_label(module)
                primes = list_cell(module.get("computed_primes"))
                dims = list_cell(module.get("common_eigenspace_dims"))
                if status == "not_split_p_le_13":
                    lines.append(
                        f"# HECKE-MODULE recorded but not scalar-split through p<=13: "
                        f"item={r['label']} primes={primes} dims={dims}; "
                        "do not rerun the same p<=13 CBMF job blindly."
                    )
                    continue
                if status == "mixed_basis":
                    bad_primes = list_cell(module.get("basis_incompatible_primes"))
                    good_primes = list_cell(module.get("compatible_primes"))
                    lines.append(
                        f"# HECKE-MODULE has mixed-basis checkpoint data: item={r['label']} "
                        f"compatible_primes={good_primes} basis_incompatible_primes={bad_primes}; "
                        "rerun the full prime set in one process before interpreting simultaneous eigenspaces."
                    )
                    continue
                if status in ("partial", "not_split_partial"):
                    lines.append(
                        f"# HECKE-MODULE partial: item={r['label']} primes={primes} "
                        "resume/extend the fast-ab Hecke-module computation instead of bulk queueing."
                    )
                    continue
            item_order = order_from_gamma0_label(r["label"])
            lines.append(f"step=cbmf-gamma0 order={item_order} item={r['label']} do_over=true")
    (prio_dir / f"phase-{phase_num:02d}.md").write_text("\n".join(lines).rstrip() + "\n")


def write_priority_hecke_gamma0_ab(prio_dir: Path, phase_num: int, rows_by_order: dict, modules_by_order: dict):
    """One priority.conf entry per line for missing fast abelianization Hecke packets."""
    lo, hi = PHASES[phase_num - 1][1], PHASES[phase_num - 1][2]
    lines = [
        f"# Priority: hecke-gamma0-ab packet compute list — Phase {phase_num} (idx {lo}-{hi})",
        f"# Regenerated {TODAY}. Plain text — one dispatch/priority.conf entry per line.",
        "# Includes ONLY Γ₀(α) with positive homological rank.",
        "# This is the fast stored-transversal abelianization route, not the Manin-symbol CBMF route.",
        "# Queue with: append the step=... lines to dispatch/priority.conf, or run dispatch-add --step hecke-gamma0-ab *.",
        "",
    ]
    for order, d, desc, sig in ORDERS:
        rs = rows_by_order.get(order, [])
        if not rs:
            continue
        lines.append(f"# --- {order}  ({desc}, d={d}) — {len(rs)} candidates ---")
        for r in rs:
            if modules_by_order.get(order, {}).get(r["label"]):
                continue
            item_order = order_from_gamma0_label(r["label"])
            lines.append(f"step=hecke-gamma0-ab order={item_order} item={r['label']}")
    (prio_dir / f"phase-{phase_num:02d}.md").write_text("\n".join(lines).rstrip() + "\n")


def write_snf_tracker(order_rows: dict):
    """Per-order SNF tracker: canonical SNFs w/ pdet ≤ 25 and yes/no computed."""
    path = TABLES / "snf-tracker.md"
    lines = [
        "# Γ₀(α) Computation Tracker — canonical SNFs with pdet ≤ 25",
        "",
        "For each of our 5 filtered orders, this table lists the canonical SNFs α",
        "with pdet(α) ≤ 25 that we have on disk in DATA/gamma0/, and shows whether",
        "hom_rank has been computed. This table only shows what's present;",
        "[the completeness census](gamma0-completeness.md) compares these records",
        "with the authoritative order_snfs cache and lists missing Gamma0 labels.",
        "",
        f"Regenerated {TODAY}.",
        "",
    ]
    for order, d, desc, sig in ORDERS:
        rows = order_rows.get(order, [])
        eligible = [r for r in rows if r["pdet"].isdigit() and int(r["pdet"]) <= 25]
        computed = sum(1 for r in eligible if is_computed(r))
        total = len(eligible)
        lines.append(f"## {order}  ({desc}, d={d}, signature=({sig}))\n")
        lines.append(f"**{computed}/{total} SNFs (pdet ≤ 25) with hom_rank computed.**\n")
        lines.append("| Label | pdet | Index | ab_rank | hom_rank computed? |")
        lines.append("|---|---:|---:|---:|:---:|")
        for r in eligible:
            done = "✓" if is_computed(r) else "—"
            lines.append(f"| `{r['label']}` | {r['pdet']} | {r['index']} | {r['ab_rank']} | {done} |")
        lines.append("")
    path.write_text("\n".join(lines) + "\n")


def cached_gamma0_labels(path: Path, bound: int) -> tuple:
    """Read the existing SNF universe, never regenerate or canonicalize it."""
    fields = path.read_text().strip().split("|")
    if len(fields) != 5 or fields[0] != path.name:
        raise ValueError("invalid order_snfs record header")
    stored_bound = int(fields[1])
    buckets = json.loads(fields[3])
    if stored_bound < 1 or not isinstance(buckets, list):
        raise ValueError("invalid order_snfs bound or buckets")
    expected, seen = {}, set()
    for bucket in buckets:
        if not isinstance(bucket, list) or len(bucket) != 2:
            raise ValueError("invalid determinant bucket")
        pdet, representatives = bucket
        if (type(pdet) is not int or pdet < 1 or pdet > stored_bound
                or pdet in seen or not isinstance(representatives, list)):
            raise ValueError("invalid or duplicate determinant bucket")
        seen.add(pdet)
        if len({json.dumps(rep, sort_keys=True) for rep in representatives}) != len(representatives):
            raise ValueError("duplicate SNF representative")
        # get_label uses contiguous 1-based ordinals within each determinant.
        # Determinant 1 is the ambient SL2 group, not a Gamma0 census item.
        if 2 <= pdet <= bound:
            expected.update({f"{path.name}.{pdet}.{i}": pdet
                             for i in range(1, len(representatives) + 1)})
    return stored_bound, expected


def is_prime_power_integer(n: int) -> bool:
    if n < 2:
        return False
    p = 2
    while p * p <= n and n % p:
        p += 1
    if p * p > n:
        return True
    while n % p == 0:
        n //= p
    return n == 1


def gamma0_completeness(order: str, rows: list, bound: int = 25) -> dict:
    result = {"order": order, "bound": bound, "cache_status": "unknown"}
    try:
        stored_bound, expected = cached_gamma0_labels(DATA_ORDER_SNFS / order, bound)
    except (OSError, ValueError, TypeError) as exc:
        result["reason"] = str(exc)
        return result
    present = {r["label"]: r for r in rows if r["label"] in expected}
    missing = sorted(expected.keys() - present.keys(),
                     key=lambda label: tuple(map(int, label.rsplit(".", 2)[1:])))
    pending_ranks = [r for r in present.values() if is_positive_ab(r) and not is_computed(r)]
    result.update({
        "cache_status": "covered" if stored_bound >= bound else "partial",
        "stored_bound": stored_bound,
        "expected": len(expected), "recorded": len(present),
        "missing_prime_power": [x for x in missing if is_prime_power_integer(expected[x])],
        "missing_composite": [x for x in missing if not is_prime_power_integer(expected[x])],
        "rank_pending_within_phases": sum(1 <= row_index(r) <= PHASES[-1][2] for r in pending_ranks),
        "rank_pending_outside_phases": sum(not 1 <= row_index(r) <= PHASES[-1][2] for r in pending_ranks),
        "gamma0_rows_complete": stored_bound >= bound and not missing,
    })
    return result


def write_gamma0_completeness(order_rows: dict, bound: int = 25):
    targets = [o for o, *_ in ORDERS]
    stored_orders = {p.name for directory in (DATA_ORDERS, DATA_ORDER_SNFS)
                     for p in directory.glob("*") if p.is_file()}
    orders = targets + sorted(stored_orders - set(targets))
    census = [gamma0_completeness(o, order_rows[o] if o in order_rows else all_rows_for_order(o), bound)
              for o in orders]
    lines = [
        f"# Gamma0 Completeness: 2 <= pdet <= {bound}", "",
        f"Regenerated {TODAY}. All stored orders are listed, with the five table orders first.",
        "The denominator comes from DATA/order_snfs, not just existing Gamma0 rows.",
        "Missing or undersized caches mean unknown or partial coverage, never complete.",
        "Counts are cache-relative record coverage, not a proof of cache canonicality,",
        "presentation correctness, computed ranks, or certified cuspidal eigenforms.",
        "This inventory does not change dispatch exclusions or enable unsupported orders.",
        "Missing labels are available in [the JSON census](gamma0-completeness.json).", "",
        "| Order | Table target | Cache | Expected | Recorded | Missing PP | Missing composite | Pending rank, index <= 2000 | Pending rank outside phases |",
        "|---|:---:|---|---:|---:|---:|---:|---:|---:|",
    ]
    for entry in census:
        target = "yes" if entry["order"] in targets else "no"
        if entry["cache_status"] == "unknown":
            values = "unknown | ? | ? | ? | ? | ? | ?"
        else:
            status = f"{entry['cache_status']} through {entry['stored_bound']}"
            values = (f"{status} | {entry['expected']} | {entry['recorded']} "
                      f"| {len(entry['missing_prime_power'])} | {len(entry['missing_composite'])} "
                      f"| {entry['rank_pending_within_phases']} | {entry['rank_pending_outside_phases']}")
        lines.append(f"| `{entry['order']}` | {target} | {values} |")
    (TABLES / "gamma0-completeness.md").write_text("\n".join(lines) + "\n")
    (TABLES / "gamma0-completeness.json").write_text(json.dumps(
        {"generated": TODAY, "bound": bound, "orders": census}, indent=2) + "\n")


def write_hecke_module_tracker(order_rows: dict, modules_by_order: dict):
    """Cross-phase tracker for computed fast-ab Hecke modules."""
    path = TABLES / "hecke-module-tracker.md"
    lines = [
        "# Fast Abelianization Hecke-Module Tracker",
        "",
        "Computed Hecke operators on the torsion-free abelianization of Γ₀(α),",
        "using stored right transversals and fast relative transversals.",
        "Full matrices and characteristic polynomials are in the linked DATA files.",
        "",
        f"Regenerated {TODAY}.",
        "",
    ]
    all_modules = []
    for order, modules in modules_by_order.items():
        for module in modules.values():
            all_modules.append(module)
    all_modules.sort(key=lambda m: (m.get("index") or 10**9, m.get("pdet") or 10**9, m["label"]))

    counts = {}
    for module in all_modules:
        counts[module_status_for_label(module)] = counts.get(module_status_for_label(module), 0) + 1
    summary = ", ".join(f"{k}: {v}" for k, v in sorted(counts.items())) or "none"
    lines.append(f"**Total recorded Hecke modules: {len(all_modules)} ({summary}).**\n")
    lines.append(
        "| Group label | Index | pdet | Status | Hecke primes | ab_rank "
        "| Common eigenspace dims | Eigenpacket dims | Hecke eigenvalues | Total s | DATA |"
    )
    lines.append("|---|---:|---:|---|---|---:|---|---|---|---:|---|")
    for module in all_modules:
        lines.append(
            f"| `{module['label']}` "
            f"| {module.get('index', 'tbd')} "
            f"| {module.get('pdet', 'tbd')} "
            f"| {module_status_for_label(module)} "
            f"| {list_cell(module_hecke_primes(module))} "
            f"| {module_ab_rank(module)} "
            f"| {list_cell(module.get('common_eigenspace_dims'))} "
            f"| {list_cell(module_eigenpacket_dims(module))} "
            f"| {module_eigenvalue_cell(module)} "
            f"| {seconds_cell(module_total_seconds(module))} "
            f"| {module_data_link(module, False)} |"
        )
    path.write_text("\n".join(lines) + "\n")


def main():
    TABLES.mkdir(parents=True, exist_ok=True)
    prio_hom = TABLES / "priority-hom_rank"
    prio_cbmf = TABLES / "priority-cbmf"
    prio_hecke_ab = TABLES / "priority-hecke-gamma0-ab"
    prio_hom.mkdir(exist_ok=True)
    prio_cbmf.mkdir(exist_ok=True)
    prio_hecke_ab.mkdir(exist_ok=True)

    # Load all rows per order once
    order_rows = {order[0]: all_rows_for_order(order[0]) for order in ORDERS}
    cbmf_by_order = {order[0]: cbmf_rows_for_order(order[0]) for order in ORDERS}
    modules_by_order = {order[0]: hecke_module_rows_for_order(order[0]) for order in ORDERS}

    high_index_rank_counts = {}
    for phase_num, lo, hi in PHASES:
        phase_dir = TABLES / f"phase-{phase_num:02d}"
        phase_dir.mkdir(exist_ok=True)

        # Bucket per order into phase-scoped subsets
        pos_ab = {o: [] for o, *_ in ORDERS}
        pending = {o: [] for o, *_ in ORDERS}
        computed = {o: [] for o, *_ in ORDERS}
        positive_hom = {o: [] for o, *_ in ORDERS}
        for order, *_ in ORDERS:
            for r in order_rows[order]:
                if not within_phase(r, lo, hi):
                    continue
                if is_positive_ab(r):
                    pos_ab[order].append(r)
                    if is_computed(r):
                        computed[order].append(r)
                        if is_positive_hom(r):
                            positive_hom[order].append(r)
                    else:
                        pending[order].append(r)

        # Write the 5 per-phase tables
        write_phase_table(
            phase_dir, "1-positive-ab_rank.md",
            f"Phase {phase_num}: Γ₀(α) with Positive-Rank Abelianization (idx {lo}-{hi})",
            "All Γ₀(α) with ab_rank > 0 in this index bucket. Union of the pending + computed tables below.",
            pos_ab,
        )
        write_phase_table(
            phase_dir, "2-hom_rank-pending.md",
            f"Phase {phase_num}: Positive-Ab_rank Γ₀(α) with hom_rank NOT computed (idx {lo}-{hi})",
            "Rows still needing a Magma `relative_h1` compute.",
            pending,
        )
        write_phase_table(
            phase_dir, "3-hom_rank-computed.md",
            f"Phase {phase_num}: Positive-Ab_rank Γ₀(α) with hom_rank computed (idx {lo}-{hi})",
            "Rows where hom_rank has been written to disk.",
            computed,
        )
        write_phase_table(
            phase_dir, "4-positive-hom_rank.md",
            f"Phase {phase_num}: Γ₀(α) with Positive Homological Rank — cusp-form candidates (idx {lo}-{hi})",
            "Cusp-form candidates found in this index bucket.",
            positive_hom,
        )
        write_hecke_table(phase_dir, positive_hom, cbmf_by_order)
        write_hecke_module_table(phase_dir, positive_hom, modules_by_order)

        # Priority-compute files: pending hom_rank + candidate cbmf
        high_index_rows = write_priority_hom_rank(prio_hom, phase_num, pending)
        if high_index_rows:
            high_index_rank_counts[phase_num] = len(high_index_rows)
        write_priority_cbmf(prio_cbmf, phase_num, positive_hom, cbmf_by_order, modules_by_order)
        write_priority_hecke_gamma0_ab(prio_hecke_ab, phase_num, positive_hom, modules_by_order)

    # SNF tracker (cross-phase)
    write_snf_tracker(order_rows)
    write_gamma0_completeness(order_rows)
    write_hecke_module_tracker(order_rows, modules_by_order)

    # Count what we wrote
    file_count = sum(1 for _ in TABLES.rglob("*.md"))
    print(f"Wrote {file_count} tables under {TABLES}")
    if high_index_rank_counts:
        summary = ", ".join(
            f"phase-{phase_num:02d}={count}"
            for phase_num, count in sorted(high_index_rank_counts.items())
        )
        print(f"High-index ranks-gamma0 priority rows (index > {HIGH_INDEX_THRESHOLD}): {summary}")

if __name__ == "__main__":
    main()
