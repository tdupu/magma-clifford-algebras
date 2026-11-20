#!/usr/bin/env python3
"""
canonicalize_eigenforms.py — #282 extension: polredabs + change-of-basis

For eigenforms with non-polredabs hecke_field_poly (produced by Magma's
OptimisedRepresentation or any other non-canonical generator):

  1. Run polredabs via cypari2 to obtain canonical poly g.
  2. Extract change-of-basis from polredabs(f, 1): returns Mod(c(x), g) where
     alpha = c(beta) (alpha satisfies f; beta satisfies g).
  3. Transform hecke_eigs from {1, alpha, ...} basis to {1, beta, ...} basis.
  4. Look up hecke_field_label from nf_fields on the canonical poly.
  5. UPDATE hecke_field_poly, hecke_eigs, hecke_field_label atomically.

Idempotent: rows where hecke_field_poly is already canonical (g == f) only
need the label filled; they are handled without eigenvalue transformation.
Rational eigenforms (hecke_field_poly = [0, 1]) are always skipped.

Usage:
    python3 canonicalize_eigenforms.py [--dbname DB] [--dry-run] [--table gamma0|sub|both]
"""

import argparse
import json
import os
import sys

import psycopg2
import psycopg2.extras
import cypari2

sys.path.insert(0, os.path.dirname(__file__))
from db_config import get_connection  # noqa: E402

pari = cypari2.Pari()

TABLES = [
    "lmfdb.clifford_cbmf_gamma0_eigenforms",
    "lmfdb.clifford_cbmf_sub_eigenforms",
]

RATIONAL_SENTINEL = [0, 1]


# ---------------------------------------------------------------------------
# PARI helpers
# ---------------------------------------------------------------------------

def _pari_poly(coeffs):
    """Build PARI polynomial from coefficients list (constant first → high to low)."""
    return pari.Pol(list(reversed(coeffs)))


def _poly_coeffs(p, degree):
    """Extract integer coefficients (constant first) from a PARI polynomial of given degree."""
    v = list(pari.Vec(p))
    # Vec returns high-to-low; pad if degree of p < expected degree
    full = [0] * (degree + 1)
    for i, c in enumerate(v):
        full[degree - i] = int(c)
    return full


# ---------------------------------------------------------------------------
# Core math: polredabs canonicalization
# ---------------------------------------------------------------------------

def canonical_poly_and_cob(f_coeffs):
    """
    Return (g_coeffs, c_coeffs) where:
      - g_coeffs is the polredabs-canonical polynomial (constant first).
      - c_coeffs is the change-of-basis polynomial (constant first) such that
        alpha = c(beta), where alpha satisfies f and beta satisfies g.

    When f is already canonical (g == f), c_coeffs = [0, 1, 0, ...] (identity map).
    Raises ValueError if polredabs fails or the field is degree 1 (rational case,
    which callers should skip before calling this).
    """
    n = len(f_coeffs) - 1
    if n < 2:
        raise ValueError("rational field (degree 1) should not be canonicalized here")

    f = _pari_poly(f_coeffs)
    # polredabs(f, 1) → [g, Mod(c(x), g)] where alpha = c(beta)
    res = pari.polredabs(f, 1)
    g = res[0]
    a = res[1]  # Mod(c(x), g)

    g_coeffs = _poly_coeffs(g, n)

    # Extract c from Mod(c(x), g)
    c_lifted = pari.lift(a)
    c_coeffs = _poly_coeffs(c_lifted, n - 1)  # degree of c is at most n-1

    return g_coeffs, c_coeffs


# ---------------------------------------------------------------------------
# Integer polynomial arithmetic (for change-of-basis transform)
# ---------------------------------------------------------------------------

def _poly_mul(p, q):
    """Multiply integer polynomials p, q (lists, constant first)."""
    result = [0] * (len(p) + len(q) - 1)
    for i, pi in enumerate(p):
        for j, qj in enumerate(q):
            result[i + j] += pi * qj
    return result


def _poly_mod(p, g):
    """
    Reduce integer polynomial p modulo monic integer polynomial g (constant first).
    Returns coefficient list of length deg(g), padded with zeros.
    """
    p = list(p)
    n = len(g) - 1  # degree of g
    while len(p) > n:
        lead = p[-1]
        if lead != 0:
            for i in range(len(g)):
                p[i + len(p) - 1 - n] -= lead * g[i]
        p.pop()
    result = p + [0] * (n - len(p))
    return result[:n]


def transform_eltseq(eltseq, c_coeffs, g_coeffs):
    """
    Transform eigenvalue coordinate vector from the original basis {1, alpha, ...}
    to the canonical basis {1, beta, ...}, where alpha = c(beta).

    Computes:  result = sum_i eltseq[i] * c(x)^i  mod g(x)

    Returns a list of ints of length deg(g).  The result is guaranteed to be
    integer-valued when both f and g are integral generators of O_K (i.e. when
    the change-of-basis is Z-unimodular, as it is for OptimisedRepresentation
    output → polredabs canonical pairs).
    """
    n = len(g_coeffs) - 1

    result = [0] * n
    power = [0] * n
    power[0] = 1  # c(x)^0 = 1

    for i, ai in enumerate(eltseq):
        if ai != 0:
            for j in range(n):
                result[j] += ai * power[j]
        if i < len(eltseq) - 1:
            power = _poly_mod(_poly_mul(power, c_coeffs), g_coeffs)

    return result


# ---------------------------------------------------------------------------
# Database helpers
# ---------------------------------------------------------------------------

def _nf_label(conn, g_coeffs):
    """
    Look up LMFDB label for number field with polredabs-canonical poly g_coeffs.
    Returns '' if not found (acceptable — nf_fields coverage is sparse above degree 4).
    """
    n = len(g_coeffs) - 1
    sql = "SELECT label FROM nf_fields WHERE degree = %s AND coeffs = %s LIMIT 1"
    with conn.cursor() as cur:
        cur.execute(sql, [n, g_coeffs])
        row = cur.fetchone()
        return row[0] if row else ""


# ---------------------------------------------------------------------------
# Main processing logic
# ---------------------------------------------------------------------------

def process_table(conn, table, dry_run=False, verbose=False):
    """
    Canonicalize all non-canonical, non-rational rows in the given eigenform table.

    Returns (rows_checked, rows_updated, rows_skipped_canonical, rows_failed).
    """
    select_sql = f"""
        SELECT label, hecke_field_poly, hecke_eigs
        FROM   {table}
        WHERE  hecke_field_label = ''
          AND  hecke_field_poly IS DISTINCT FROM '[0, 1]'::jsonb
    """

    rows_checked = 0
    rows_updated = 0
    rows_canonical = 0  # already canonical poly, just needed label
    rows_failed = 0

    # Cache per unique poly to avoid recomputing polredabs
    # f_key (tuple) → (g_coeffs, c_coeffs, nf_label)
    canon_cache: dict = {}

    with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
        cur.execute(select_sql)
        rows = cur.fetchall()

    for row in rows:
        rows_checked += 1
        label = row["label"]
        f_coeffs = list(row["hecke_field_poly"])
        eigs = [list(ev) for ev in row["hecke_eigs"]]

        if f_coeffs == RATIONAL_SENTINEL:
            continue  # safety guard (WHERE clause already excludes these)

        f_key = tuple(f_coeffs)
        if f_key not in canon_cache:
            try:
                g_coeffs, c_coeffs = canonical_poly_and_cob(f_coeffs)
                nf_label = _nf_label(conn, g_coeffs)
                canon_cache[f_key] = (g_coeffs, c_coeffs, nf_label)
            except Exception as exc:
                if verbose:
                    print(f"  SKIP {label}: polredabs failed: {exc}", file=sys.stderr)
                rows_failed += 1
                continue

        g_coeffs, c_coeffs, nf_label = canon_cache[f_key]

        if g_coeffs == f_coeffs:
            # Poly already canonical; fill label only (no eigenvalue transform)
            if nf_label:
                if not dry_run:
                    with conn.cursor() as cur:
                        cur.execute(
                            f"UPDATE {table} SET hecke_field_label = %s WHERE label = %s",
                            [nf_label, label],
                        )
                rows_canonical += 1
            # else: no label available, leave unchanged
            continue

        # Transform eigenvalues to canonical basis
        try:
            new_eigs = [transform_eltseq(ev, c_coeffs, g_coeffs) for ev in eigs]
        except Exception as exc:
            if verbose:
                print(f"  SKIP {label}: eltseq transform failed: {exc}", file=sys.stderr)
            rows_failed += 1
            continue

        if not dry_run:
            with conn.cursor() as cur:
                cur.execute(
                    f"""UPDATE {table}
                           SET hecke_field_poly  = %s::jsonb,
                               hecke_eigs        = %s::jsonb,
                               hecke_field_label = %s
                         WHERE label = %s""",
                    [json.dumps(g_coeffs), json.dumps(new_eigs), nf_label, label],
                )
        rows_updated += 1

        if verbose:
            print(f"  {label}: poly {f_coeffs} → {g_coeffs}, label '{nf_label}'")

    return rows_checked, rows_updated, rows_canonical, rows_failed


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(
        description="Canonicalize hecke_field_poly + hecke_eigs via polredabs",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    parser.add_argument("--dbname", default=os.getenv("PGDATABASE", "clifford_bianchi_local"))
    parser.add_argument("--dry-run", action="store_true",
                        help="Show what would be done without modifying the database")
    parser.add_argument("--table", choices=["gamma0", "sub", "both"], default="both",
                        help="Which eigenform table to process (default: both)")
    parser.add_argument("--verbose", "-v", action="store_true")
    args = parser.parse_args()

    tables = {
        "gamma0": ["lmfdb.clifford_cbmf_gamma0_eigenforms"],
        "sub":    ["lmfdb.clifford_cbmf_sub_eigenforms"],
        "both":   TABLES,
    }[args.table]

    if args.dry_run:
        print("DRY RUN — no changes will be committed")

    with get_connection(dbname=args.dbname) as conn:
        total = {"checked": 0, "updated": 0, "canonical": 0, "failed": 0}
        for table in tables:
            print(f"\nProcessing {table}...")
            checked, updated, canonical, failed = process_table(
                conn, table, dry_run=args.dry_run, verbose=args.verbose
            )
            total["checked"] += checked
            total["updated"] += updated
            total["canonical"] += canonical
            total["failed"] += failed
            print(f"  checked={checked} updated={updated} "
                  f"already_canonical={canonical} failed={failed}")

        if args.dry_run:
            conn.rollback()
        else:
            conn.commit()

        print(f"\nTotal: checked={total['checked']} updated={total['updated']} "
              f"already_canonical={total['canonical']} failed={total['failed']}")


if __name__ == "__main__":
    main()
