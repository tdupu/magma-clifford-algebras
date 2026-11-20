"""
Tests for canonicalize_eigenforms.py (#282 extension).

Unit tests cover:
  - polredabs canonicalization of known Q(sqrt(5)) polynomials
  - change-of-basis coefficient extraction
  - integer polynomial arithmetic (_poly_mul, _poly_mod)
  - transform_eltseq for known cases
  - full round-trip: f → g → transformed eigenvalue

No database required for unit tests.
"""

import pytest
from canonicalize_eigenforms import (
    canonical_poly_and_cob,
    transform_eltseq,
    _poly_mul,
    _poly_mod,
)


# ---------------------------------------------------------------------------
# Polynomial arithmetic
# ---------------------------------------------------------------------------

class TestPolyArithmetic:
    def test_mul_basic(self):
        # (1 + x) * (1 + x) = 1 + 2x + x^2
        assert _poly_mul([1, 1], [1, 1]) == [1, 2, 1]

    def test_mul_by_scalar(self):
        assert _poly_mul([3], [2, -1]) == [6, -3]

    def test_mod_identity(self):
        # x mod x^2-x-1 = x (degree < modulus)
        g = [-1, -1, 1]
        p = [0, 1]
        assert _poly_mod(p, g) == [0, 1]

    def test_mod_reduces(self):
        # x^2 mod x^2-x-1 = x+1  (since x^2 ≡ x+1 when x^2-x-1=0)
        g = [-1, -1, 1]
        p = [0, 0, 1]
        result = _poly_mod(p, g)
        assert result == [1, 1]  # x^2 = (x^2-x-1) + (x+1) ≡ x+1 mod g

    def test_mod_zero_poly(self):
        g = [-1, -1, 1]
        assert _poly_mod([0, 0, 0], g) == [0, 0]


# ---------------------------------------------------------------------------
# polredabs canonicalization
# ---------------------------------------------------------------------------

class TestCanonicalPolyCob:
    def test_already_canonical(self):
        """x^2-x-1 is its own polredabs canonical form."""
        f = [-1, -1, 1]
        g, c = canonical_poly_and_cob(f)
        assert g == [-1, -1, 1]
        # Identity: alpha = 0 + 1*beta = beta → c = [0, 1]
        assert c == [0, 1]

    def test_qsqrt5_optimised_rep(self):
        """OptimisedRepresentation of x^2-12x+16 gives x^2+x-1; polredabs → x^2-x-1."""
        f_opt = [-1, 1, 1]  # x^2+x-1 (from OptimisedRepresentation)
        g, c = canonical_poly_and_cob(f_opt)
        assert g == [-1, -1, 1], f"expected x^2-x-1, got poly={g}"
        # alpha = c(beta); verify c_coeffs by checking f_opt(c(beta)) ≡ 0 mod g
        # For x^2+x-1 → x^2-x-1: polredabs gives c = x-1, so alpha = beta-1
        assert c == [-1, 1], f"expected c=[-1,1] (alpha=beta-1), got c={c}"

    def test_natural_poly_qsqrt5(self):
        """x^2-12x+16 → polredabs canonical x^2-x-1."""
        f_nat = [16, -12, 1]  # x^2-12x+16
        g, c = canonical_poly_and_cob(f_nat)
        assert g == [-1, -1, 1], f"expected x^2-x-1, got {g}"
        # c_coeffs from polredabs(x^2-12x+16, 1): should give [4, 4]
        # alpha = 4 + 4*beta (note: this is NOT Z-unimodular — only valid for stored
        # OptimisedRepresentation polys, not for natural polys)
        assert c == [4, 4], f"expected c=[4,4], got {c}"


# ---------------------------------------------------------------------------
# transform_eltseq
# ---------------------------------------------------------------------------

class TestTransformEltseq:
    """
    For Q(sqrt5): f_opt = x^2+x-1 → g = x^2-x-1, c = [-1, 1] (alpha = beta-1).
    Change of basis:
      ev = a0 + a1*alpha = a0 + a1*(beta-1) = (a0-a1) + a1*beta
    So new eltseq = [a0-a1, a1].
    """

    G = [-1, -1, 1]   # g = x^2-x-1
    C = [-1, 1]        # c = x-1 (alpha = beta-1)

    def test_identity_element(self):
        # 1 = [1, 0] in alpha-basis → [1, 0] in beta-basis
        assert transform_eltseq([1, 0], self.C, self.G) == [1, 0]

    def test_alpha_itself(self):
        # alpha = [0, 1] in alpha-basis → [-1, 1] in beta-basis (= beta-1)
        assert transform_eltseq([0, 1], self.C, self.G) == [-1, 1]

    def test_golden_ratio(self):
        # phi = (1+sqrt5)/2 = beta = [0, 1] in beta-basis
        # In alpha-basis: alpha = beta-1, so beta = alpha+1 = [1, 1]
        # transform_eltseq([1, 1], C, G) should give [0, 1]
        assert transform_eltseq([1, 1], self.C, self.G) == [0, 1]

    def test_general_element(self):
        # ev = 2 + 3*alpha → (2-3) + 3*beta = -1 + 3*beta → [-1, 3]
        assert transform_eltseq([2, 3], self.C, self.G) == [-1, 3]

    def test_zero_element(self):
        assert transform_eltseq([0, 0], self.C, self.G) == [0, 0]

    def test_negative_coefficients(self):
        # ev = -5 + 2*alpha → (-5-2) + 2*beta = -7 + 2*beta → [-7, 2]
        assert transform_eltseq([-5, 2], self.C, self.G) == [-7, 2]


# ---------------------------------------------------------------------------
# Round-trip: OptimisedRepresentation poly → canonical → transformed eigenvalue
# ---------------------------------------------------------------------------

class TestRoundTrip:
    def test_qsqrt5_round_trip(self):
        """
        Full round-trip for Q(sqrt5) eigenvalue:
          f = x^2+x-1 (OptimisedRepresentation output)
          g = x^2-x-1 (polredabs canonical)
          hecke_field_label should match '2.2.5.1' (from nf_fields)
          eigenvalue coords should be integers after transform
        """
        f = [-1, 1, 1]  # x^2+x-1
        g, c = canonical_poly_and_cob(f)

        # Eigenvalue with integer coords in original basis
        ev = [3, -2]   # 3 - 2*alpha
        new_ev = transform_eltseq(ev, c, g)

        # Verify new coords are integers
        for coord in new_ev:
            assert isinstance(coord, int), f"non-integer coord: {coord}"

        # Verify the element is the same in both bases:
        # ev = 3 - 2*alpha = 3 - 2*(beta-1) = 5 - 2*beta → [5, -2]
        assert new_ev == [5, -2]

    def test_identity_when_already_canonical(self):
        """When f is already canonical, c=[0,1] and eltseq is unchanged."""
        f = [-1, -1, 1]  # x^2-x-1 already canonical
        g, c = canonical_poly_and_cob(f)
        assert g == f
        assert c == [0, 1]

        ev = [7, -3]
        new_ev = transform_eltseq(ev, c, g)
        assert new_ev == [7, -3]  # identity: no change
