#!/usr/bin/env python3
"""Fixture tests for gamma0-archive-coverage.py."""

from pathlib import Path
import importlib.util
import tempfile


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "magma/scripts/gamma0-archive-coverage.py"

spec = importlib.util.spec_from_file_location("gamma0_archive_coverage", SCRIPT)
gamma0_archive_coverage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gamma0_archive_coverage)


def touch(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("x\n")


with tempfile.TemporaryDirectory() as tmp_s:
    tmp = Path(tmp_s)
    touch(tmp / "current/gamma0/orderA/orderA.12.1")
    touch(tmp / "archive-one/gamma0/orderA/orderA.12.1")
    touch(tmp / "archive-one/gamma0/orderA/orderA.12.2")
    touch(tmp / "archive-two/gamma0/orderA/orderA.12.old")
    touch(tmp / "archive-two/gamma0/orderB/orderB.5.1")

    current = gamma0_archive_coverage.collect_gamma0_files(tmp / "current")
    archives = {
        "archive-one": gamma0_archive_coverage.collect_gamma0_files(tmp / "archive-one"),
        "archive-two": gamma0_archive_coverage.collect_gamma0_files(tmp / "archive-two"),
    }
    summary = gamma0_archive_coverage.summarize(current, archives)

    assert summary["current_total"] == 1
    assert summary["archive_total_unique_filenames"] == 4
    assert summary["archive_only_unique_filenames"] == 3
    assert summary["by_order"]["orderA"]["archive_only"] == 2
    assert summary["by_order"]["orderB"]["archive_only"] == 1

print("test-gamma0-archive-coverage.py: PASS")
