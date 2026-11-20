#!/usr/bin/env python3
"""Promote fast abelianization Hecke logs into DATA records.

The fast Gamma0 abelianization driver writes operational TSV logs while it
computes.  This script turns those logs into stable, per-label JSON artifacts
under magma/DATA/hecke_gamma0_abelianization/.
"""

from __future__ import annotations

import argparse
import ast
import csv
import json
import re
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

try:
    import sympy as sp
except ModuleNotFoundError:
    sp = None


REPO = Path(__file__).resolve().parents[2]
DEFAULT_LOG_DIR = REPO / "magma/make/one-offs/logs"
DEFAULT_DATA_DIR = REPO / "magma/DATA/hecke_gamma0_abelianization"

TIMING_LOG = "fast-ab-cbmf-positive-hom-rank-01.tsv"
ERROR_LOG = "fast-ab-cbmf-positive-hom-rank-01-errors.tsv"
MATRIX_LOG = "fast-ab-cbmf-positive-hom-rank-01-matrices.tsv"
MAX_PRIMES_FOR_BATCH = [2, 3, 5, 7, 11, 13]


def order_from_gamma0_label(label: str) -> str:
    parts = label.rsplit(".", 2)
    if len(parts) != 3:
        raise ValueError(f"cannot derive order label from Gamma0 label: {label}")
    return parts[0]


def parse_magma_int_list(value: str):
    if not value:
        return []
    try:
        return ast.literal_eval(value)
    except (SyntaxError, ValueError):
        return None


def parse_prime_timings(value: str):
    out = []
    if not value:
        return out
    for item in value.split(";"):
        fields = {}
        for piece in item.split(":"):
            if "=" not in piece:
                continue
            key, raw = piece.split("=", 1)
            fields[key] = raw
        if not fields:
            continue
        try:
            out.append(
                {
                    "prime": int(fields["p"]),
                    "seconds": float(fields["seconds"]),
                    "relative_degree": int(fields["relative_degree"]),
                    "ambient_delta_degree": int(fields["ambient_delta_degree"]),
                }
            )
        except (KeyError, ValueError):
            out.append({"raw": item})
    return out


def parse_matrix(value: str):
    rows = []
    for row_text in re.findall(r"\[([^\]]*)\]", value):
        row_text = row_text.strip()
        if not row_text:
            rows.append([])
            continue
        try:
            rows.append([int(x) for x in row_text.split()])
        except ValueError:
            return None
    return rows if rows else None


def matrix_dimension(matrix):
    if not matrix:
        return None
    return len(matrix)


def parse_common_dims(message: str):
    match = re.search(r"common eigenspace dimensions\s+(\[[^\]]+\])", message)
    if not match:
        return None
    return parse_magma_int_list(match.group(1))


def read_tsv(path: Path):
    if not path.exists():
        return []
    with path.open(newline="") as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def latest_by_label(rows):
    out = {}
    for row in rows:
        label = row.get("label")
        if label:
            out[label] = row
    return out


def expected_primes_for_pdet(pdet):
    if pdet in (None, 0):
        return []
    return [p for p in MAX_PRIMES_FOR_BATCH if pdet % p != 0]


def common_eigenspace_dims_from_matrices(matrix_entries):
    if sp is None:
        return None
    if not matrix_entries:
        return None
    matrices = [entry.get("matrix") for entry in matrix_entries]
    if any(not matrix for matrix in matrices):
        return None
    n = len(matrices[0])
    if any(len(matrix) != n or any(len(row) != n for row in matrix) for matrix in matrices):
        return None

    subspaces = [sp.eye(n)]
    for raw in matrices:
        H = sp.Matrix(raw)
        next_subspaces = []
        for basis in subspaces:
            image = H * basis
            try:
                action = basis.gauss_jordan_solve(image)[0]
            except ValueError:
                return None
            eigendata = action.eigenvects()
            dim_sum = 0
            for _, _, vectors in eigendata:
                if not vectors:
                    continue
                coords = sp.Matrix.hstack(*vectors)
                lifted = basis * coords
                columns = lifted.columnspace()
                if not columns:
                    continue
                next_subspaces.append(sp.Matrix.hstack(*columns))
                dim_sum += len(columns)
            if dim_sum != basis.shape[1]:
                return None
        subspaces = next_subspaces
    return [space.shape[1] for space in subspaces]


def compatible_prefix_data(matrix_entries):
    compatible_entries = []
    compatible_dims = None
    incompatible_primes = []
    for entry in matrix_entries:
        trial_entries = compatible_entries + [entry]
        trial_dims = common_eigenspace_dims_from_matrices(trial_entries)
        if trial_dims is None:
            incompatible_primes.append(entry["prime"])
            continue
        compatible_entries = trial_entries
        compatible_dims = trial_dims
    return (
        [entry["prime"] for entry in compatible_entries],
        incompatible_primes,
        compatible_dims,
    )


def status_from_rows(timing_row, error_row, computed_primes, expected_primes, common_dims, incompatible_primes):
    if incompatible_primes:
        return "mixed_basis"
    if common_dims and sorted(computed_primes) == sorted(expected_primes):
        if all(dim == 1 for dim in common_dims):
            return "split"
        return "not_split_p_le_13"
    if timing_row:
        status = timing_row.get("status", "")
        if status in ("done", "done-no-write", "skip-existing"):
            return "split"
        if status == "unresolved":
            return "not_split_p_le_13"
        if status == "partial":
            return "partial"
    if error_row and "more primes are needed" in error_row.get("error", ""):
        if expected_primes and sorted(computed_primes) == sorted(expected_primes):
            return "not_split_p_le_13"
        return "not_split_partial"
    if computed_primes:
        return "partial"
    return "unknown"


def build_records(log_dir: Path):
    timing_rows = read_tsv(log_dir / TIMING_LOG)
    error_rows = read_tsv(log_dir / ERROR_LOG)
    matrix_rows = read_tsv(log_dir / MATRIX_LOG)

    timings = latest_by_label(timing_rows)
    errors = latest_by_label(error_rows)

    matrices_by_label = defaultdict(dict)
    for row in matrix_rows:
        label = row.get("label")
        if not label:
            continue
        matrix = parse_matrix(row.get("matrix", ""))
        try:
            prime = int(row["prime"])
            index = int(row["index"])
            pdet = int(row["pdet"])
            seconds = float(row["seconds"])
            relative_degree = int(row["relative_degree"])
            ambient_delta_degree = int(row["ambient_delta_degree"])
        except (KeyError, ValueError):
            continue
        matrices_by_label[label][prime] = (
            {
                "order_label": row.get("order_label", ""),
                "index": index,
                "pdet": pdet,
                "prime": prime,
                "seconds": seconds,
                "relative_degree": relative_degree,
                "ambient_delta_degree": ambient_delta_degree,
                "matrix": matrix,
                "matrix_text": row.get("matrix", ""),
                "charpoly": row.get("charpoly", ""),
            }
        )

    labels = set(matrices_by_label) | set(timings)
    records = []
    imported_at = datetime.now(timezone.utc).isoformat(timespec="seconds")
    for label in sorted(labels):
        timing = timings.get(label)
        error = errors.get(label)
        matrix_entries = sorted(matrices_by_label.get(label, {}).values(), key=lambda r: r["prime"])
        computed_primes = [entry["prime"] for entry in matrix_entries]

        requested_primes = parse_magma_int_list((timing or error or {}).get("primes", "")) or []
        order_label = (
            (timing or {}).get("order_label")
            or (error or {}).get("order_label")
            or (matrix_entries[0].get("order_label") if matrix_entries else "")
            or order_from_gamma0_label(label)
        )
        if "." not in order_label or order_label.count(".") < 2:
            order_label = order_from_gamma0_label(label)

        def int_field(name):
            raw = (timing or {}).get(name) or (error or {}).get(name)
            if raw in (None, "") and matrix_entries:
                raw = matrix_entries[0].get(name)
            if raw in (None, ""):
                return None
            try:
                return int(raw)
            except ValueError:
                return None

        def float_field(name):
            raw = (timing or {}).get(name) or (error or {}).get(name)
            if raw in (None, ""):
                return None
            try:
                return float(raw)
            except ValueError:
                return None

        tf_rank = int_field("tf_rank")
        if tf_rank is None and matrix_entries:
            tf_rank = matrix_dimension(matrix_entries[0]["matrix"])

        compatible_primes, incompatible_primes, derived_dims = compatible_prefix_data(matrix_entries)

        common_dims = parse_common_dims((error or {}).get("error", ""))
        if common_dims is None and timing and timing.get("status") in ("done", "done-no-write"):
            num = int_field("num_eigenforms")
            common_dims = [1] * num if num is not None else None
        if common_dims is None:
            common_dims = derived_dims

        pdet = int_field("pdet")
        expected_primes = expected_primes_for_pdet(pdet)

        record = {
            "label": label,
            "order_label": order_label,
            "index": int_field("index"),
            "pdet": pdet,
            "tf_rank": tf_rank,
            "status": status_from_rows(timing, error, computed_primes, expected_primes, common_dims, incompatible_primes),
            "requested_primes": requested_primes,
            "expected_primes_p_le_13": expected_primes,
            "computed_primes": computed_primes,
            "compatible_primes": compatible_primes,
            "basis_incompatible_primes": incompatible_primes,
            "common_eigenspace_dims": common_dims,
            "num_eigenforms": int_field("num_eigenforms"),
            "total_seconds": float_field("total_s"),
            "setup_seconds": float_field("setup_s"),
            "hecke_seconds": float_field("hecke_s"),
            "decomposition_seconds": float_field("decomp_s"),
            "write_seconds": float_field("write_s"),
            "table_seconds": float_field("table_s"),
            "prime_timings": parse_prime_timings((timing or {}).get("prime_timings", "")),
            "operators": matrix_entries,
            "unresolved_detail": (error or {}).get("error", ""),
            "method": "fast stored-transversal abelianization",
            "source_logs": {
                "timing": str((log_dir / TIMING_LOG).relative_to(REPO)),
                "errors": str((log_dir / ERROR_LOG).relative_to(REPO)),
                "matrices": str((log_dir / MATRIX_LOG).relative_to(REPO)),
            },
            "imported_at": imported_at,
        }
        records.append(record)
    return records


def write_records(records, data_dir: Path):
    written = []
    for record in records:
        order_dir = data_dir / record["order_label"]
        order_dir.mkdir(parents=True, exist_ok=True)
        path = order_dir / f"{record['label']}.json"
        path.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
        written.append(path)
    return written


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--log-dir", type=Path, default=DEFAULT_LOG_DIR)
    parser.add_argument("--data-dir", type=Path, default=DEFAULT_DATA_DIR)
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args()

    records = build_records(args.log_dir)
    written = write_records(records, args.data_dir)
    if not args.quiet:
        by_status = defaultdict(int)
        for record in records:
            by_status[record["status"]] += 1
        summary = ", ".join(f"{status}={count}" for status, count in sorted(by_status.items()))
        print(f"Wrote {len(written)} Hecke module records under {args.data_dir}")
        print(summary)


if __name__ == "__main__":
    main()
