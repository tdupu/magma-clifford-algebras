#!/usr/bin/env python3
"""Generate the packet-only quaternionic modular forms report.

The report intentionally uses only DATA/hecke_gamma0_abelianization packet
records and matching DATA/gamma0 metadata.  It does not read the CBMF
Manin-symbol eigenform table.
"""

from __future__ import annotations

import json
import math
import os
import re
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime
from fractions import Fraction
from pathlib import Path


REPO = Path(__file__).resolve().parents[2]
DATA_GAMMA0 = REPO / "magma/DATA/gamma0"
DATA_HECKE = REPO / "magma/DATA/hecke_gamma0_abelianization"
TABLES = REPO / "magma/DATA/tables"
REPORT = TABLES / "quaternionic-modular-forms.md"
OOM_ATTEMPTS = TABLES / "priority-hom_rank/attempted-oom.tsv"

PACKET_ATTRS = sorted(
    [
        "ab_rank",
        "charpolys",
        "common_eigenspace_dims",
        "eigenpackets",
        "gamma0_label",
        "hecke_prime_bound",
        "hecke_primes",
        "index",
        "label",
        "operator_metadata",
        "operators",
        "order",
        "pdet",
        "status",
        "timing",
    ]
)
PACKET_JSONB = {
    "charpolys",
    "common_eigenspace_dims",
    "eigenpackets",
    "hecke_primes",
    "operator_metadata",
    "operators",
}
PACKET_INTS = {"ab_rank", "hecke_prime_bound", "index", "pdet"}


@dataclass
class Gamma0Meta:
    label: str
    pdet: int | None
    index: str
    hom_rank: str
    defining_matrix: str


@dataclass
class FormRow:
    order: str
    label: str
    form_number: int
    pdet: int
    dimension: int | str
    primes: tuple[int, ...]
    eigs: tuple[str, ...]
    source: str
    defining_matrix: str
    repeat_class: str = ""
    repeat_size: int = 1

    @property
    def key(self) -> tuple[str, int, str, int]:
        return (self.order, self.pdet, self.label, self.form_number)


def report_date() -> str:
    return os.environ.get("REPORT_DATE") or datetime.now().strftime("%Y-%m-%d")


def markdown_cell(text: object) -> str:
    return str(text).replace("|", "&#124;")


def list_cell(values: tuple[int, ...] | list[int]) -> str:
    return ", ".join(str(v) for v in values)


def str_fraction(value: Fraction) -> str:
    return str(value.numerator) if value.denominator == 1 else f"{value.numerator}/{value.denominator}"


# A markdown table cell is a display surface, not the record of truth: the
# DATA packet holds the full value. Bound the cell so that one pathological
# eigenvalue cannot inflate a tracked table to hundreds of megabytes.
MAX_EIGENVALUE_CELL = 200


def elide(text: str) -> str:
    """Bound a rendered cell, marking visibly that it was elided."""
    if len(text) <= MAX_EIGENVALUE_CELL:
        return text
    return text[:MAX_EIGENVALUE_CELL] + f"…[elided, {len(text)} chars]"


def polynomial_text(coefficients: object) -> str:
    """Format [[num, den], ...] low-to-high coefficients as a polynomial in x."""
    terms: list[str] = []
    for power, coefficient in reversed(list(enumerate(coefficients))):
        num, den = coefficient[0], coefficient[1]
        if num == 0:
            continue
        scalar = str_fraction(Fraction(num, den))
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


def eigenvalue_text(value: object) -> str:
    if isinstance(value, str):
        return markdown_cell(elide(value))
    # Number-field eigenvalue: ["nf", coordinates over the block field,
    # minimal polynomial]. The minimal polynomial is the Galois-orbit
    # invariant, so it is what identifies the eigenvalue in a table.
    if isinstance(value, list) and len(value) == 3 and value[0] == "nf":
        return markdown_cell(elide(f"root of {polynomial_text(value[2])}"))
    if isinstance(value, list) and len(value) == 2:
        if value[0] == "raw":
            return markdown_cell(elide(str(value[1])))
        if isinstance(value[0], int) and isinstance(value[1], int):
            return str_fraction(Fraction(value[0], value[1]))
    return markdown_cell(elide(json.dumps(value, separators=(",", ":"))))


def order_from_gamma0_label(label: str) -> str:
    return label.rsplit(".", 2)[0]


def pdet_from_gamma0_label(label: str) -> int | None:
    try:
        return int(label.rsplit(".", 2)[1])
    except (IndexError, ValueError):
        return None


def read_gamma0_meta(path: Path) -> Gamma0Meta | None:
    fields = path.read_text(errors="replace").strip().split("|")
    if len(fields) < 7:
        return None
    return Gamma0Meta(
        label=path.name,
        pdet=pdet_from_gamma0_label(path.name),
        index=fields[6],
        hom_rank=fields[5],
        defining_matrix=fields[1],
    )


def load_gamma0_meta() -> dict[str, Gamma0Meta]:
    rows = {}
    for path in sorted(DATA_GAMMA0.glob("*/*")):
        if not path.is_file():
            continue
        row = read_gamma0_meta(path)
        if row:
            rows[row.label] = row
    return rows


def parse_packet_field(attr: str, raw: str) -> object:
    if raw == r"\N":
        return None
    if attr in PACKET_JSONB:
        return json.loads(raw)
    if attr in PACKET_INTS:
        return int(raw)
    return raw


def read_flat_packet(path: Path) -> dict | None:
    lines = [
        line
        for line in path.read_text(errors="replace").splitlines()
        if line and not line.startswith("#")
    ]
    if not lines:
        return None
    fields = lines[0].split("|")
    if len(fields) != len(PACKET_ATTRS):
        return None
    row = {
        attr: parse_packet_field(attr, raw)
        for attr, raw in zip(PACKET_ATTRS, fields)
    }
    row["_path"] = path
    row["_format"] = "flat"
    row["order_label"] = row.get("order")
    row.setdefault("computed_primes", row.get("hecke_primes"))
    return row


def read_packet(path: Path) -> dict | None:
    if path.name == ".DS_Store":
        return None
    if path.suffix != ".json":
        return read_flat_packet(path)
    row = json.loads(path.read_text(errors="replace"))
    if "label" not in row:
        return None
    row["_path"] = path
    row["_format"] = "json"
    row.setdefault("hecke_primes", row.get("computed_primes"))
    row.setdefault("computed_primes", row.get("hecke_primes"))
    return row


def load_packets() -> list[dict]:
    packets = []
    for path in sorted(DATA_HECKE.glob("*/*")):
        if not path.is_file():
            continue
        packet = read_packet(path)
        if packet:
            packets.append(packet)
    return packets


def mat_vec(matrix: list[list[Fraction]], vector: tuple[Fraction, ...]) -> list[Fraction]:
    return [
        sum(matrix[i][j] * vector[j] for j in range(len(vector)))
        for i in range(len(matrix))
    ]


def eigenspaces_2x2(matrix: list[list[Fraction]]) -> list[tuple[Fraction, tuple[Fraction, Fraction]]]:
    a, b = matrix[0]
    c, d = matrix[1]
    trace = a + d
    determinant = a * d - b * c
    discriminant = trace * trace - 4 * determinant
    if discriminant.denominator != 1 or discriminant < 0:
        return []
    sqrt_disc = math.isqrt(discriminant.numerator)
    if sqrt_disc * sqrt_disc != discriminant.numerator:
        return []

    eigenspaces = []
    for eigenvalue in (
        (trace + Fraction(sqrt_disc, 1)) / 2,
        (trace - Fraction(sqrt_disc, 1)) / 2,
    ):
        shifted = [[a - eigenvalue, b], [c, d - eigenvalue]]
        row = next((r for r in shifted if r[0] or r[1]), None)
        if row is None:
            vector = (Fraction(1), Fraction(0))
        else:
            vector = (row[1], -row[0])
            if not (vector[0] or vector[1]):
                vector = (Fraction(1), Fraction(0))
        if vector[0]:
            vector = (Fraction(1), vector[1] / vector[0])
        elif vector[1]:
            vector = (Fraction(0), Fraction(1))
        eigenspaces.append((eigenvalue, vector))

    deduped = []
    for eigenspace in eigenspaces:
        if eigenspace not in deduped:
            deduped.append(eigenspace)
    return deduped


def value_on_vector(matrix: list[list[Fraction]], vector: tuple[Fraction, ...]) -> Fraction | None:
    image = mat_vec(matrix, vector)
    eigenvalue = None
    for image_coord, vector_coord in zip(image, vector):
        if vector_coord:
            candidate = image_coord / vector_coord
            if eigenvalue is None:
                eigenvalue = candidate
            elif candidate != eigenvalue:
                return None
        elif image_coord:
            return None
    return eigenvalue


def derive_split_matrix_packets(module: dict) -> list[dict]:
    if module.get("status") != "split":
        return []
    operators = module.get("operators") or []
    if not operators:
        return []

    matrices = []
    for operator in operators:
        raw_matrix = operator.get("matrix")
        if not raw_matrix:
            return []
        matrix = [[Fraction(entry) for entry in row] for row in raw_matrix]
        matrices.append(matrix)
    if len(matrices[0]) != 2 or any(len(matrix) != 2 for matrix in matrices):
        return []

    packets = []
    for _eigenvalue, vector in eigenspaces_2x2(matrices[0]):
        eigs = []
        for matrix in matrices:
            value = value_on_vector(matrix, vector)
            if value is None:
                break
            eigs.append(str_fraction(value))
        else:
            packets.append(
                {
                    "dimension": 1,
                    "hecke_eigs": eigs,
                    "_source": "derived from split Hecke matrices",
                }
            )
    return packets


def module_primes(module: dict) -> tuple[int, ...]:
    primes = module.get("hecke_primes") or module.get("computed_primes")
    if primes:
        return tuple(int(p) for p in primes)
    return tuple(int(op["prime"]) for op in module.get("operators", []) if "prime" in op)


def form_rows_from_packet(module: dict, gamma0_meta: dict[str, Gamma0Meta]) -> list[FormRow]:
    packets = module.get("eigenpackets") or []
    source = "explicit eigenpacket"
    if not packets:
        packets = derive_split_matrix_packets(module)
        source = "derived from split Hecke matrices"
    if not packets:
        return []

    label = module["label"]
    meta = gamma0_meta.get(label)
    defining_matrix = meta.defining_matrix if meta else "tbd"
    pdet = int(module.get("pdet") or pdet_from_gamma0_label(label) or 0)
    order = module.get("order_label") or module.get("order") or order_from_gamma0_label(label)
    primes = module_primes(module)

    rows = []
    for form_number, packet in enumerate(packets, start=1):
        eigs = tuple(eigenvalue_text(eig) for eig in packet.get("hecke_eigs", []))
        rows.append(
            FormRow(
                order=order,
                label=label,
                form_number=form_number,
                pdet=pdet,
                dimension=packet.get("dimension", "tbd"),
                primes=primes,
                eigs=eigs,
                source=packet.get("_source", source),
                defining_matrix=defining_matrix,
            )
        )
    return rows


def forms_match(left: FormRow, right: FormRow) -> bool:
    if left.order != right.order:
        return False
    common_primes = sorted(set(left.primes) & set(right.primes))
    if not common_primes:
        return False
    left_eigs = dict(zip(left.primes, left.eigs))
    right_eigs = dict(zip(right.primes, right.eigs))
    return all(left_eigs[p] == right_eigs[p] for p in common_primes)


def assign_repeat_classes(rows: list[FormRow]) -> list[list[FormRow]]:
    by_order = defaultdict(list)
    for row in rows:
        by_order[row.order].append(row)

    repeat_groups = []
    for order_rows in by_order.values():
        n = len(order_rows)
        adjacency = {i: set() for i in range(n)}
        for i in range(n):
            for j in range(i + 1, n):
                if forms_match(order_rows[i], order_rows[j]):
                    adjacency[i].add(j)
                    adjacency[j].add(i)

        seen = set()
        components = []
        for i in range(n):
            if i in seen:
                continue
            stack = [i]
            component = []
            seen.add(i)
            while stack:
                current = stack.pop()
                component.append(order_rows[current])
                for nxt in adjacency[current]:
                    if nxt not in seen:
                        seen.add(nxt)
                        stack.append(nxt)
            components.append(sorted(component, key=lambda row: row.key))

        for component in sorted(components, key=lambda group: group[0].key):
            if len(component) <= 1:
                continue
            class_id = f"R{len(repeat_groups) + 1:02d}"
            for row in component:
                row.repeat_class = class_id
                row.repeat_size = len(component)
            repeat_groups.append(component)

    return repeat_groups


def form_ref(row: FormRow) -> str:
    return f"`{row.label}` form {row.form_number}"


def eigenvalue_cell(row: FormRow) -> str:
    return ", ".join(f"T_{p}={e}" for p, e in zip(row.primes, row.eigs))


def repeat_status(row: FormRow) -> str:
    if not row.repeat_class:
        return "new in current packet data"
    return f"{row.repeat_class} ({row.repeat_size} rows)"


def load_existing_oom_details() -> dict[str, str]:
    if not REPORT.exists():
        return {}
    details = {}
    for line in REPORT.read_text(errors="replace").splitlines():
        if not line.startswith("| `"):
            continue
        fields = [field.strip() for field in line.strip().strip("|").split("|")]
        if len(fields) < 7:
            continue
        label = fields[0].strip("`")
        if label.startswith("3.") and "attempted" in fields[5]:
            details[label] = fields[6]
    return details


def load_oom_rows(gamma0_meta: dict[str, Gamma0Meta]) -> list[dict[str, str]]:
    if not OOM_ATTEMPTS.exists():
        return []
    existing_details = load_existing_oom_details()
    rows = []
    for line in OOM_ATTEMPTS.read_text(errors="replace").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        fields = line.split("\t")
        if len(fields) < 4:
            continue
        label, status, marker_date, detail = fields[:4]
        meta = gamma0_meta.get(label)
        rows.append(
            {
                "label": label,
                "pdet": str(meta.pdet if meta and meta.pdet is not None else pdet_from_gamma0_label(label) or "tbd"),
                "index": meta.index if meta else "tbd",
                "hom_rank": meta.hom_rank if meta else "tbd",
                "date": marker_date,
                "status": status,
                "detail": existing_details.get(label, detail),
            }
        )
    return rows


def write_report(rows: list[FormRow], repeat_groups: list[list[FormRow]], oom_rows: list[dict[str, str]]) -> None:
    TABLES.mkdir(parents=True, exist_ok=True)
    rows = sorted(rows, key=lambda row: row.key)
    derived = sum(1 for row in rows if row.source.startswith("derived"))
    repeated = sum(1 for row in rows if row.repeat_class)
    singleton = len(rows) - repeated

    lines = [
        "# Quaternionic Modular Forms With Recorded Hecke Eigenvalues",
        "",
        f"Regenerated {report_date()}.",
        "",
        "This report is generated only from local `magma/DATA/hecke_gamma0_abelianization` packets and matching `magma/DATA/gamma0` rows.",
        "It does not use the CBMF Manin-symbol eigenform table.",
        "",
        "A row is marked repeated when another row for the same quaternion order has the same Hecke eigenvalues at every common recorded comparison prime.",
        "This is a packet-data comparison only. It is not asserting any structural relation beyond equality of recorded eigenvalues.",
        "",
        f"Recorded forms: {len(rows)} total.",
        f"Repeat classes: {len(repeat_groups)} classes, {repeated} rows in repeat classes, {singleton} singleton rows.",
        f"Rows derived from split Hecke matrices without materialized `eigenpackets`: {derived}.",
        "",
    ]

    if repeat_groups:
        lines.extend(["## Repeat Classes", ""])
        lines.append("| Class | Size | Members |")
        lines.append("|---|---:|---|")
        for group in repeat_groups:
            class_id = group[0].repeat_class
            members = "; ".join(form_ref(row) for row in group)
            lines.append(f"| {class_id} | {len(group)} | {members} |")
        lines.append("")

    lines.extend(
        [
            "## Forms",
            "",
            "| Group label | Form # | pdet | Dim | Primes | Eigenvalues | New/repeated | Eigenvalue source | Defining matrix |",
            "|---|---:|---:|---:|---|---|---|---|---|",
        ]
    )
    for row in rows:
        lines.append(
            f"| `{row.label}` "
            f"| {row.form_number} "
            f"| {row.pdet} "
            f"| {row.dimension} "
            f"| {list_cell(row.primes)} "
            f"| {eigenvalue_cell(row)} "
            f"| {repeat_status(row)} "
            f"| {row.source} "
            f"| `{markdown_cell(row.defining_matrix)}` |"
        )

    lines.extend(
        [
            "",
            "## Homological-Rank OOM Attempts",
            "",
            "These are not Hecke eigenpacket rows. They are Gamma0 homological-rank computations that were attempted, consumed extreme memory, and still have `homological_rank=\\N` locally.",
            "They are tracked manually in `magma/DATA/tables/priority-hom_rank/attempted-oom.tsv` so they remain visible but are not automatically promoted back into the server priority queue.",
            "",
            "| Gamma0 label | pdet | Index | homological_rank | Marker date | Status | Technical details |",
            "|---|---:|---:|---|---|---|---|",
        ]
    )
    for row in oom_rows:
        lines.append(
            f"| `{row['label']}` "
            f"| {row['pdet']} "
            f"| {row['index']} "
            f"| `{row['hom_rank']}` "
            f"| {row['date']} "
            f"| {row['status']} "
            f"| {markdown_cell(row['detail'])} |"
        )

    REPORT.write_text("\n".join(lines).rstrip() + "\n")


def main() -> None:
    gamma0_meta = load_gamma0_meta()
    rows = []
    for packet in load_packets():
        rows.extend(form_rows_from_packet(packet, gamma0_meta))
    repeat_groups = assign_repeat_classes(rows)
    oom_rows = load_oom_rows(gamma0_meta)
    write_report(rows, repeat_groups, oom_rows)
    print(
        f"Wrote {REPORT} with {len(rows)} forms, "
        f"{len(repeat_groups)} repeat classes, {sum(1 for row in rows if row.repeat_class)} repeated rows."
    )


if __name__ == "__main__":
    main()
