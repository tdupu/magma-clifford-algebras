#!/usr/bin/env python3
"""Fixture tests for gamma0-missing-pdet25.py."""

from pathlib import Path
import importlib.util
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "magma/scripts/gamma0-missing-pdet25.py"

spec = importlib.util.spec_from_file_location("gamma0_missing_pdet25", SCRIPT)
gamma0_missing_pdet25 = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = gamma0_missing_pdet25
spec.loader.exec_module(gamma0_missing_pdet25)


def fake_enum(repo: Path, order: str, step: str, pdet_max: int):
    del repo, pdet_max
    if step == "gamma0-pp":
        text = "pdet_max=25\nmatrix=[[1,0],[0,2]]\torderA.2.1\n"
    else:
        text = "matrix=[[1,0],[0,4]]\torderA.4.1\torderA.2.1\torderA.2.2\n"
    return gamma0_missing_pdet25.parse_candidate_rows(order, step, text)


with tempfile.TemporaryDirectory() as tmp_s:
    tmp = Path(tmp_s)
    present = tmp / "magma/DATA/gamma0/orderA"
    present.mkdir(parents=True)
    (present / "orderA.2.1").write_text("x\n")

    missing = gamma0_missing_pdet25.missing_candidates_for_order(
        tmp,
        "orderA",
        25,
        run_enum=fake_enum,
    )
    assert [row.expected_label for row in missing] == ["orderA.4.1"]
    assert missing[0].step == "gamma0-comp"
    assert missing[0].pdet == 4


def test_prereqs_ready_strict_rejects_empty_composite_prereqs():
    row = gamma0_missing_pdet25.Candidate(
        order="3.1_2.m64.32.16.1.4.2.1.1",
        step="gamma0-comp",
        expected_label="3.1_2.m64.32.16.1.4.2.1.1.12.6",
        pdet=12,
        item="matrix=[[1,0],[0,12]]",
        pp_prereq_a="",
        pp_prereq_b="3.1_2.m64.32.16.1.4.2.1.1.4.3",
    )
    present = {"3.1_2.m64.32.16.1.4.2.1.1": {"3.1_2.m64.32.16.1.4.2.1.1.4.3"}}
    assert gamma0_missing_pdet25.prereqs_ready(row, present, strict=False) is True
    assert gamma0_missing_pdet25.prereqs_ready(row, present, strict=True) is False


def test_missing_candidates_respects_orders_file_scope():
    with tempfile.TemporaryDirectory() as tmp_s:
        tmp = Path(tmp_s)
        orders_path = tmp / "orders.txt"
        orders_path.write_text(
            "3.1_7.m784.112.56.1.49.7.1.1\n"
            "3.1_2.m64.32.16.1.4.2.1.1\n"
        )
        assert gamma0_missing_pdet25.read_order_filter(orders_path) == [
            "3.1_7.m784.112.56.1.49.7.1.1",
            "3.1_2.m64.32.16.1.4.2.1.1",
        ]


test_prereqs_ready_strict_rejects_empty_composite_prereqs()
test_missing_candidates_respects_orders_file_scope()

print("test-gamma0-missing-pdet25.py: PASS")
