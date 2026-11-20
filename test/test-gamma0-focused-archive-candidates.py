#!/usr/bin/env python3
import importlib.util
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "magma/scripts/gamma0-focused-archive-candidates.py"
spec = importlib.util.spec_from_file_location("gamma0_focused_archive_candidates", SCRIPT)
mod = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = mod
spec.loader.exec_module(mod)


def touch(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("record\n")


def test_candidate_rows_keep_focused_pdet_and_algebra() -> None:
    with TemporaryDirectory() as tmp:
        repo = Path(tmp)
        target = mod.MissingTarget(
            order="3.1_7.m784.112.56.1.49.7.1.1",
            expected_label="3.1_7.m784.112.56.1.49.7.1.1.25.9",
            pdet=25,
            step="gamma0-pp",
        )
        touch(
            repo
            / "magma/DATA/snapshots/data-upf-01/gamma0/3.1_7.m784.112.56.1.49.7.1.1/3.1_7.m784.112.56.1.49.7.1.1.25.9"
        )
        touch(
            repo
            / "magma/DATA/snapshots/data-upf-01/gamma0/3.1_7.m784.badCompressed/3.1_7.m784.badCompressed.25.3"
        )
        touch(
            repo
            / "magma/DATA/snapshots/data-upf-01/gamma0/3.2_a.m400.5120.160.1.25.5.1.1/3.2_a.m400.5120.160.1.25.5.1.1.25.3"
        )
        rows = mod.candidate_rows(repo, [target])
        got = {(r.archive_order_guess, r.pdet_guess, r.reason) for r in rows}
        assert ("3.1_7.m784.112.56.1.49.7.1.1", 25, "same_order_pdet") in got
        assert ("3.1_7.m784.badCompressed", 25, "same_algebra_pdet") in got
        assert all(not r.archive_order_guess.startswith("3.2_a") for r in rows)


def test_parse_missing_targets_reads_tsv() -> None:
    with TemporaryDirectory() as tmp:
        tsv = Path(tmp) / "missing.tsv"
        tsv.write_text(
            "order\tstep\texpected_label\tpdet\titem\tpp_prereq_a\tpp_prereq_b\tprereqs_ready\n"
            "3.1_2.m64.32.16.1.4.2.1.1\tgamma0-comp\t3.1_2.m64.32.16.1.4.2.1.1.12.6\t12\tmatrix=[[1,0],[0,12]]\ta\tb\tyes\n"
        )
        rows = mod.read_missing_targets(tsv)
        assert rows == [
            mod.MissingTarget(
                order="3.1_2.m64.32.16.1.4.2.1.1",
                expected_label="3.1_2.m64.32.16.1.4.2.1.1.12.6",
                pdet=12,
                step="gamma0-comp",
            )
        ]


test_candidate_rows_keep_focused_pdet_and_algebra()
test_parse_missing_targets_reads_tsv()
print("test-gamma0-focused-archive-candidates.py: PASS")
