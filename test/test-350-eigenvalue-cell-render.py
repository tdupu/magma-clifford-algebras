#!/usr/bin/env python3
"""Table renderers must format a number-field eigenvalue compactly and must
never emit an unbounded markdown cell.

Stored Hecke eigenvalues reach the markdown generators in three shapes:

    [num, den]                     a rational eigenvalue
    ["nf", coords, minpoly]        an eigenvalue in the block field
    ["raw", string]                the legacy stringified fallback

The "nf" shape is what the block-field serialization writes. A renderer that
does not know it falls through to json.dumps and pastes the whole coordinate
vector into a tracked table, which is how a single packet inflated two tracked
tables to ~305 MB each.

Run from magma/test/:  python3 test-350-eigenvalue-cell-render.py
"""

import importlib.util
import sys
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"

# The a_2 minimal polynomial of one real quartic Galois orbit, low-to-high
# [numerator, denominator] pairs: x^4 + 2x^3 - 27x^2 - 40x + 112.
QUARTIC_MINPOLY = [[112, 1], [-40, 1], [-27, 1], [2, 1], [1, 1]]
NF_EIGENVALUE = ["nf", [[-1, 1], [1, 2]], QUARTIC_MINPOLY]


def load(name, filename):
    path = SCRIPTS / filename
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def check(module, label):
    # A number-field eigenvalue renders as its minimal polynomial, the
    # Galois-orbit invariant that identifies it.
    text = module.eigenvalue_text(NF_EIGENVALUE)
    assert text == "root of x^4+2*x^3-27*x^2-40*x+112", (label, text)

    # It must not fall through to a raw JSON dump of the coordinates.
    assert "[[" not in text, (label, text)

    # Rational eigenvalues keep their plain rendering.
    assert module.eigenvalue_text([50, 1]) == "50", label
    assert module.eigenvalue_text([3, 2]) == "3/2", label

    # An oversized cell is bounded, and says so rather than lying by omission.
    big = module.eigenvalue_text(["raw", "z" * 5000])
    assert len(big) < 300, (label, len(big))
    assert "elided" in big and "5000" in big, (label, big)

    # Control: a small cell is passed through byte-for-byte, so the bound
    # cannot be mistaken for something that always fires.
    assert module.eigenvalue_text(["raw", "-r.1 + 13"]) == "-r.1 + 13", label

    # Control: the elision threshold really is a threshold.
    just_under = module.eigenvalue_text(["raw", "z" * module.MAX_EIGENVALUE_CELL])
    assert "elided" not in just_under, label
    just_over = module.eigenvalue_text(["raw", "z" * (module.MAX_EIGENVALUE_CELL + 1)])
    assert "elided" in just_over, label

    print(f"test-350-eigenvalue-cell-render: {label} OK")


def main():
    check(load("gen_tables", "gen-tables.py"), "gen-tables.py")
    check(
        load("gen_report", "gen-quaternionic-modular-forms-report.py"),
        "gen-quaternionic-modular-forms-report.py",
    )
    print("test-350-eigenvalue-cell-render.py: OK")


if __name__ == "__main__":
    main()
