#!/usr/bin/env python3
"""Report expected Gamma0(alpha) files with pdet <= bound that are absent.

The expected labels come from dispatch-enum.mag and DATA/order_snfs. This
script is diagnostic only: it does not append to dispatch/priority.conf.
"""

from __future__ import annotations

import argparse
import os
import subprocess
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Candidate:
    order: str
    step: str
    expected_label: str
    pdet: int
    item: str
    pp_prereq_a: str = ""
    pp_prereq_b: str = ""


def pdet_from_gamma0_label(label: str) -> int:
    parts = label.rsplit(".", 2)
    if len(parts) != 3 or not parts[1].isdigit():
        raise ValueError(f"cannot derive pdet from Gamma0 label: {label}")
    return int(parts[1])


def parse_candidate_row(order: str, step: str, line: str) -> Candidate | None:
    line = line.strip()
    if not line or line.startswith("#"):
        return None
    if not line.startswith("matrix="):
        return None
    fields = line.split("\t")
    if len(fields) < 2:
        raise ValueError(f"bad dispatch-enum row for {order} {step}: {line!r}")
    expected_label = fields[1]
    return Candidate(
        order=order,
        step=step,
        expected_label=expected_label,
        pdet=pdet_from_gamma0_label(expected_label),
        item=fields[0],
        pp_prereq_a=fields[2] if len(fields) > 2 else "",
        pp_prereq_b=fields[3] if len(fields) > 3 else "",
    )


def parse_candidate_rows(order: str, step: str, text: str) -> list[Candidate]:
    rows: list[Candidate] = []
    for line in text.splitlines():
        row = parse_candidate_row(order, step, line)
        if row is not None:
            rows.append(row)
    return rows


def current_labels(repo: Path, order: str) -> set[str]:
    root = repo / "magma" / "DATA" / "gamma0" / order
    if not root.is_dir():
        return set()
    return {p.name for p in root.iterdir() if p.is_file()}


def order_snfs_labels(repo: Path) -> list[str]:
    root = repo / "magma" / "DATA" / "order_snfs"
    if not root.is_dir():
        return []
    return sorted(p.name for p in root.iterdir() if p.is_file())


def read_order_filter(path: Path | None) -> list[str] | None:
    if path is None:
        return None
    rows = []
    for raw in path.read_text().splitlines():
        line = raw.strip()
        if line and not line.startswith("#"):
            rows.append(line)
    return rows


def dispatch_enum(repo: Path, order: str, step: str, pdet_max: int) -> list[Candidate]:
    env = os.environ.copy()
    env.update(
        {
            "DISPATCH_STEP": step,
            "DISPATCH_ORDER": order,
            "DISPATCH_PDET_MAX": str(pdet_max),
        }
    )
    proc = subprocess.run(
        ["magma", "-b", "dispatch-enum.mag"],
        cwd=repo / "magma" / "make" / "dispatch",
        env=env,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"dispatch-enum failed for order={order} step={step} rc={proc.returncode}\n"
            f"stdout:\n{proc.stdout}\nstderr:\n{proc.stderr}"
        )
    return parse_candidate_rows(order, step, proc.stdout)


def missing_candidates_for_order(
    repo: Path,
    order: str,
    pdet_max: int,
    *,
    run_enum=dispatch_enum,
) -> list[Candidate]:
    present = current_labels(repo, order)
    missing: list[Candidate] = []
    seen: set[tuple[str, str]] = set()
    for step in ("gamma0-pp", "gamma0-comp"):
        for candidate in run_enum(repo, order, step, pdet_max):
            key = (candidate.step, candidate.expected_label)
            if key in seen:
                continue
            seen.add(key)
            if candidate.pdet <= pdet_max and candidate.expected_label not in present:
                missing.append(candidate)
    missing.sort(key=lambda c: (c.order, c.pdet, c.step, c.expected_label))
    return missing


def prereqs_ready(
    candidate: Candidate,
    present_by_order: dict[str, set[str]],
    *,
    strict: bool = False,
) -> bool:
    if candidate.step != "gamma0-comp":
        return True
    if strict and (not candidate.pp_prereq_a or not candidate.pp_prereq_b):
        return False
    present = present_by_order.get(candidate.order, set())
    for prereq in (candidate.pp_prereq_a, candidate.pp_prereq_b):
        if prereq and prereq not in present:
            return False
    return True


def write_tsv(
    path: Path,
    rows: list[Candidate],
    present_by_order: dict[str, set[str]],
    *,
    strict_composite_prereqs: bool = False,
) -> None:
    lines = [
        "order\tstep\texpected_label\tpdet\titem\tpp_prereq_a\tpp_prereq_b\tprereqs_ready"
    ]
    for row in rows:
        lines.append(
            "\t".join(
                [
                    row.order,
                    row.step,
                    row.expected_label,
                    str(row.pdet),
                    row.item,
                    row.pp_prereq_a,
                    row.pp_prereq_b,
                    "yes"
                    if prereqs_ready(
                        row,
                        present_by_order,
                        strict=strict_composite_prereqs,
                    )
                    else "no",
                ]
            )
        )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n")


def write_report(
    path: Path,
    rows: list[Candidate],
    present_by_order: dict[str, set[str]],
    *,
    strict_composite_prereqs: bool = False,
) -> None:
    pp = [row for row in rows if row.step == "gamma0-pp"]
    comp = [row for row in rows if row.step == "gamma0-comp"]
    comp_ready = [
        row
        for row in comp
        if prereqs_ready(row, present_by_order, strict=strict_composite_prereqs)
    ]
    by_order: dict[str, list[Candidate]] = {}
    for row in rows:
        by_order.setdefault(row.order, []).append(row)

    lines = [
        "# Missing Gamma0 pdet<=25",
        "",
        f"Total missing: {len(rows)}",
        f"Prime-power missing: {len(pp)}",
        f"Composite missing: {len(comp)}",
        f"Composite missing with prime-power prereqs ready: {len(comp_ready)}",
        "",
        "## By Order",
        "",
        "| Order | Total | Prime Power | Composite | Composite Ready |",
        "|---|---:|---:|---:|---:|",
    ]
    for order, order_rows in sorted(by_order.items()):
        order_pp = [row for row in order_rows if row.step == "gamma0-pp"]
        order_comp = [row for row in order_rows if row.step == "gamma0-comp"]
        order_ready = [
            row
            for row in order_comp
            if prereqs_ready(row, present_by_order, strict=strict_composite_prereqs)
        ]
        lines.append(
            f"| `{order}` | {len(order_rows)} | {len(order_pp)} | "
            f"{len(order_comp)} | {len(order_ready)} |"
        )
    lines.extend(
        [
            "",
            "## Missing Labels",
            "",
            "| Order | Step | pdet | Label | Prereqs Ready |",
            "|---|---|---:|---|:---:|",
        ]
    )
    for row in rows:
        lines.append(
            f"| `{row.order}` | {row.step} | {row.pdet} | `{row.expected_label}` | "
            f"{'yes' if prereqs_ready(row, present_by_order, strict=strict_composite_prereqs) else 'no'} |"
        )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--pdet-max", type=int, default=25)
    parser.add_argument("--orders-file", type=Path)
    parser.add_argument("--strict-composite-prereqs", action="store_true")
    parser.add_argument("--out-tsv", type=Path, required=True)
    parser.add_argument("--report-md", type=Path, required=True)
    args = parser.parse_args()

    repo = args.repo.resolve()
    orders = read_order_filter(args.orders_file) or order_snfs_labels(repo)
    present_by_order = {order: current_labels(repo, order) for order in orders}
    rows: list[Candidate] = []
    for order in orders:
        rows.extend(missing_candidates_for_order(repo, order, args.pdet_max))
    rows.sort(key=lambda c: (c.order, c.pdet, c.step, c.expected_label))

    write_tsv(
        args.out_tsv,
        rows,
        present_by_order,
        strict_composite_prereqs=args.strict_composite_prereqs,
    )
    write_report(
        args.report_md,
        rows,
        present_by_order,
        strict_composite_prereqs=args.strict_composite_prereqs,
    )

    pp = sum(1 for row in rows if row.step == "gamma0-pp")
    comp = sum(1 for row in rows if row.step == "gamma0-comp")
    comp_ready = sum(
        1
        for row in rows
        if row.step == "gamma0-comp"
        and prereqs_ready(
            row,
            present_by_order,
            strict=args.strict_composite_prereqs,
        )
    )
    print(
        f"missing={len(rows)} prime_power={pp} composite={comp} composite_ready={comp_ready}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
