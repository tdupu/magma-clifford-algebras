#!/usr/bin/env python3
"""Compare current Gamma0 file coverage against archive-like DATA folders.

This is deliberately count-first: archived labels may be stale, so the primary
signal is how many Gamma0 files exist in archives that are not present in the
current canonical DATA/gamma0 tree by filename.
"""

from __future__ import annotations

import argparse
from pathlib import Path
from typing import Any


def order_from_gamma0_filename(name: str) -> str:
    """Best-effort order label extraction from <order>.<pdet>.<ordinal>."""
    stem = name.split(".stale-", 1)[0]
    parts = stem.rsplit(".", 2)
    if len(parts) == 3 and parts[1].isdigit():
        return parts[0]
    return "_unknown"


def collect_gamma0_files(root: Path) -> dict[str, set[str]]:
    """Collect Gamma0 filenames by order from either DATA-like or flat roots."""
    result: dict[str, set[str]] = {}
    gamma0 = root / "gamma0"
    if gamma0.is_dir():
        order_dirs = [p for p in gamma0.iterdir() if p.is_dir()]
        if order_dirs:
            for order_dir in sorted(order_dirs):
                labels = {p.name for p in order_dir.iterdir() if p.is_file()}
                if labels:
                    result[order_dir.name] = labels
            return result
        for path in sorted(p for p in gamma0.iterdir() if p.is_file()):
            result.setdefault(order_from_gamma0_filename(path.name), set()).add(path.name)
        return result

    files = [p for p in root.iterdir() if p.is_file()] if root.is_dir() else []
    for path in sorted(files):
        result.setdefault(order_from_gamma0_filename(path.name), set()).add(path.name)
    return result


def discover_archive_roots(repo: Path) -> list[Path]:
    data = repo / "magma" / "DATA"
    roots: list[Path] = []
    roots.extend(sorted(data.glob("data-upf-*")))
    roots.extend(sorted((data / "snapshots").glob("data-server-*")))
    roots.extend(sorted((data / "snapshots").glob("data-upf-*")))
    stale = data / "snapshots" / "stale-backups"
    if stale.exists():
        roots.append(stale)
    roots.extend(sorted((repo / "magma" / "make" / "one-offs").glob("backup-gamma0*")))

    seen: set[Path] = set()
    unique: list[Path] = []
    for root in roots:
        resolved = root.resolve()
        if resolved not in seen:
            seen.add(resolved)
            unique.append(root)
    return unique


def summarize(
    current: dict[str, set[str]],
    archives: dict[str, dict[str, set[str]]],
) -> dict[str, Any]:
    archive_union: dict[str, set[str]] = {}
    archive_total_files = 0
    source_totals: dict[str, int] = {}
    for source, source_data in archives.items():
        source_total = sum(len(labels) for labels in source_data.values())
        source_totals[source] = source_total
        archive_total_files += source_total
        for order, labels in source_data.items():
            archive_union.setdefault(order, set()).update(labels)

    by_order: dict[str, dict[str, int]] = {}
    for order in sorted(set(current) | set(archive_union)):
        cur = current.get(order, set())
        arc = archive_union.get(order, set())
        by_order[order] = {
            "current": len(cur),
            "archive_unique": len(arc),
            "archive_only": len(arc - cur),
            "current_only": len(cur - arc),
            "overlap": len(cur & arc),
        }

    return {
        "current_total": sum(len(v) for v in current.values()),
        "archive_total_files": archive_total_files,
        "archive_total_unique_filenames": sum(len(v) for v in archive_union.values()),
        "archive_only_unique_filenames": sum(v["archive_only"] for v in by_order.values()),
        "source_totals": source_totals,
        "by_order": by_order,
    }


def write_summary_tsv(path: Path, summary: dict[str, Any]) -> None:
    lines = ["order\tcurrent\tarchive_unique\tarchive_only\tcurrent_only\toverlap"]
    for order, row in summary["by_order"].items():
        lines.append(
            "\t".join(
                [
                    order,
                    str(row["current"]),
                    str(row["archive_unique"]),
                    str(row["archive_only"]),
                    str(row["current_only"]),
                    str(row["overlap"]),
                ]
            )
        )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n")


def write_report(path: Path, summary: dict[str, Any]) -> None:
    archive_only = summary["archive_only_unique_filenames"]
    answer = "yes" if archive_only >= 100 else "no"
    lines = [
        "# Gamma0 Archive Coverage",
        "",
        f"Current Gamma0 file count: {summary['current_total']}",
        f"Archive total Gamma0 files, counting duplicate snapshots: {summary['archive_total_files']}",
        f"Archive unique Gamma0 filenames: {summary['archive_total_unique_filenames']}",
        f"Archive-only unique Gamma0 filenames: {archive_only}",
        f"Archive evidence indicates hundreds more Gamma0 files: {answer}",
        "",
        "## Archive Sources",
        "",
        "| Source | Gamma0 files |",
        "|---|---:|",
    ]
    for source, total in sorted(summary["source_totals"].items()):
        lines.append(f"| `{source}` | {total} |")
    lines.extend(
        [
            "",
            "## By Order",
            "",
            "| Order | Current | Archive Unique | Archive Only | Current Only | Overlap |",
            "|---|---:|---:|---:|---:|---:|",
        ]
    )
    for order, row in summary["by_order"].items():
        lines.append(
            f"| `{order}` | {row['current']} | {row['archive_unique']} | "
            f"{row['archive_only']} | {row['current_only']} | {row['overlap']} |"
        )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--summary-tsv", type=Path, required=True)
    parser.add_argument("--report-md", type=Path, required=True)
    args = parser.parse_args()

    repo = args.repo.resolve()
    current = collect_gamma0_files(repo / "magma" / "DATA")
    archives: dict[str, dict[str, set[str]]] = {}
    for root in discover_archive_roots(repo):
        data = collect_gamma0_files(root)
        if data:
            archives[str(root.relative_to(repo))] = data

    summary = summarize(current, archives)
    write_summary_tsv(args.summary_tsv, summary)
    write_report(args.report_md, summary)
    print(
        "current={current} archive_unique={archive_unique} archive_only={archive_only}".format(
            current=summary["current_total"],
            archive_unique=summary["archive_total_unique_filenames"],
            archive_only=summary["archive_only_unique_filenames"],
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
