#!/usr/bin/env python3
"""Build a raw archive-candidate manifest for focused Gamma0 recovery.

Archive filenames are only hints. This script filters by focused order/algebra
and pdet so the Magma classifier can do the authoritative record checks.
"""

from __future__ import annotations

import argparse
import csv
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class MissingTarget:
    order: str
    expected_label: str
    pdet: int
    step: str


@dataclass(frozen=True)
class ArchiveCandidate:
    source_root: str
    source_path: str
    archive_order_guess: str
    filename: str
    pdet_guess: int
    target_order: str
    reason: str


def algebra_prefix(order_label: str) -> str:
    parts = order_label.split(".")
    return ".".join(parts[:2])


def gamma0_stem(filename: str) -> str:
    return filename.split(".stale-", 1)[0]


def pdet_from_gamma0_filename(filename: str) -> int | None:
    parts = gamma0_stem(filename).rsplit(".", 2)
    if len(parts) == 3 and parts[1].isdigit():
        return int(parts[1])
    return None


def order_from_gamma0_filename(filename: str) -> str | None:
    parts = gamma0_stem(filename).rsplit(".", 2)
    if len(parts) == 3 and parts[1].isdigit():
        return parts[0]
    return None


def read_missing_targets(path: Path) -> list[MissingTarget]:
    rows: list[MissingTarget] = []
    with path.open(newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            rows.append(
                MissingTarget(
                    order=row["order"],
                    expected_label=row["expected_label"],
                    pdet=int(row["pdet"]),
                    step=row["step"],
                )
            )
    return rows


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


def _relative_to_repo(path: Path, repo: Path) -> str:
    try:
        return str(path.relative_to(repo))
    except ValueError:
        return str(path)


def archive_gamma0_files(root: Path) -> list[tuple[str, Path]]:
    gamma0 = root / "gamma0"
    if gamma0.is_dir():
        return _gamma0_files_from_dir(gamma0)
    return _gamma0_files_from_dir(root)


def _gamma0_files_from_dir(root: Path) -> list[tuple[str, Path]]:
    if not root.is_dir():
        return []

    rows: list[tuple[str, Path]] = []
    order_dirs = [path for path in root.iterdir() if path.is_dir()]
    for order_dir in sorted(order_dirs):
        for path in sorted(item for item in order_dir.iterdir() if item.is_file()):
            rows.append((order_dir.name, path))

    flat_files = [path for path in root.iterdir() if path.is_file()]
    for path in sorted(flat_files):
        order = order_from_gamma0_filename(path.name)
        if order is not None:
            rows.append((order, path))
    return rows


def target_order_pdets(targets: list[MissingTarget]) -> set[tuple[str, int]]:
    return {(target.order, target.pdet) for target in targets}


def candidate_rows(repo: Path, targets: list[MissingTarget]) -> list[ArchiveCandidate]:
    repo = repo.resolve()
    target_keys = target_order_pdets(targets)
    focused_orders = sorted({order for order, _ in target_keys})
    focused_algebras = {algebra_prefix(order) for order in focused_orders}

    rows: list[ArchiveCandidate] = []
    seen: set[tuple[str, str, str]] = set()
    for root in discover_archive_roots(repo):
        root_label = _relative_to_repo(root, repo)
        for archive_order_guess, source in archive_gamma0_files(root):
            pdet_guess = pdet_from_gamma0_filename(source.name)
            if pdet_guess is None:
                continue
            archive_algebra = algebra_prefix(archive_order_guess)
            if archive_algebra not in focused_algebras:
                continue
            for target_order in focused_orders:
                if (target_order, pdet_guess) not in target_keys:
                    continue
                if archive_order_guess == target_order:
                    reason = "same_order_pdet"
                elif archive_algebra == algebra_prefix(target_order):
                    reason = "same_algebra_pdet"
                else:
                    continue
                key = (str(source.resolve()), target_order, reason)
                if key in seen:
                    continue
                seen.add(key)
                rows.append(
                    ArchiveCandidate(
                        source_root=root_label,
                        source_path=str(source.resolve()),
                        archive_order_guess=archive_order_guess,
                        filename=source.name,
                        pdet_guess=pdet_guess,
                        target_order=target_order,
                        reason=reason,
                    )
                )
    rows.sort(
        key=lambda row: (
            row.target_order,
            row.pdet_guess,
            row.archive_order_guess,
            row.filename,
            row.source_path,
        )
    )
    return rows


def write_tsv(path: Path, rows: list[ArchiveCandidate]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="") as handle:
        writer = csv.writer(handle, delimiter="\t", lineterminator="\n")
        writer.writerow(
            [
                "source_root",
                "source_path",
                "archive_order_guess",
                "filename",
                "pdet_guess",
                "target_order",
                "reason",
            ]
        )
        for row in rows:
            writer.writerow(
                [
                    row.source_root,
                    row.source_path,
                    row.archive_order_guess,
                    row.filename,
                    row.pdet_guess,
                    row.target_order,
                    row.reason,
                ]
            )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--missing-tsv", type=Path, required=True)
    parser.add_argument("--out-tsv", type=Path, required=True)
    args = parser.parse_args()

    targets = read_missing_targets(args.missing_tsv)
    rows = candidate_rows(args.repo, targets)
    write_tsv(args.out_tsv, rows)
    print(f"archive_candidates={len(rows)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
