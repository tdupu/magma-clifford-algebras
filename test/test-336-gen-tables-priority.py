#!/usr/bin/env python3
"""Regression tests for gen-tables.py priority entry format."""

from pathlib import Path
import importlib.util
import tempfile


ROOT = Path(__file__).resolve().parents[1]
GEN = ROOT / "scripts/gen-tables.py"

spec = importlib.util.spec_from_file_location("gen_tables", GEN)
gen_tables = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen_tables)


def assert_equal(got, expected, message):
    if got != expected:
        raise AssertionError(f"{message}: got {got!r}, expected {expected!r}")


def assert_true(value, message):
    if not value:
        raise AssertionError(message)


label = "3.1_2.m64.32.16.1.4.2.1.1.12.5"
order = "3.1_2.m64.32.16.1.4.2.1.1"
assert_equal(gen_tables.order_from_gamma0_label(label), order, "order_from_gamma0_label")

rows_by_order = {
    order: [
        {
            "label": label,
            "index": "12",
            "pdet": "12",
            "num_cusps": "9",
            "abelianization": "[0]",
            "ab_rank": 1,
            "hom_rank": "\\N",
            "manin_rank": "\\N",
        }
    ]
}

with tempfile.TemporaryDirectory() as tmp:
    prio = Path(tmp)
    gen_tables.write_priority_hom_rank(prio, 1, rows_by_order)
    text = (prio / "phase-01.md").read_text()
    assert_true("dispatch-add.sh" not in text, "hom_rank priority file must not contain dispatch-add.sh")
    assert_true(
        f"step=ranks-gamma0 order={order} item={label} do_over=true" in text,
        "hom_rank priority file must contain explicit ranks-gamma0 entry",
    )

with tempfile.TemporaryDirectory() as tmp:
    prio = Path(tmp)
    # No stored eigenforms and no Hecke-module records yet.
    gen_tables.write_priority_cbmf(prio, 1, rows_by_order, {}, {})
    text = (prio / "phase-01.md").read_text()
    assert_true("dispatch-add.sh" not in text, "cbmf priority file must not contain dispatch-add.sh")
    assert_true(
        f"step=cbmf-gamma0 order={order} item={label} do_over=true" in text,
        "cbmf priority file must contain explicit cbmf-gamma0 entry",
    )

with tempfile.TemporaryDirectory() as tmp:
    prio = Path(tmp)
    # An item that already has eigenforms is not queued again.
    gen_tables.write_priority_cbmf(prio, 1, rows_by_order, {order: {label: ["a"]}}, {})
    text = (prio / "phase-01.md").read_text()
    assert_true(
        f"item={label}" not in text,
        "cbmf priority file must skip items that already have eigenforms",
    )

print("test-336-gen-tables-priority.py: PASS")
