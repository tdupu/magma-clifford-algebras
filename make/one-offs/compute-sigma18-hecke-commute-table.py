#!/usr/bin/env python3
"""
Compute Hecke commute table for Sigma_18 subgroup of SL2(Hurwitz).

Loads canonical T_p matrices (p in {2,3,5,7}) from DATA/sigma18/hecke/T_p.json,
computes all 6 unordered pairs, applies two independent diagnostics per pair:
  1. Commutator: [T_p, T_q] = T_p*T_q - T_q*T_p == 0 (exact integer check)
  2. Eigenspace-invariance (dual): for each eigenvalue of T_p, verify
     T_q maps the eigenspace into itself (checks commutativity from spectral side)

Convention: T acts on row vectors v |-> v*T (row-vector convention throughout).
Matrix product A*B means: row i of A*B is (row i of A) times B column-by-column.

Outputs: DATA/sigma18/hecke_commute_table.json
"""

import json
from fractions import Fraction

DATA_ROOT = "magma/DATA/sigma18/hecke"
OUT_PATH  = "magma/DATA/sigma18/hecke_commute_table.json"
PRIMES = [2, 3, 5, 7]


def load_canonical(p):
    with open(f"{DATA_ROOT}/T_{p}.json") as fh:
        d = json.load(fh)
    canonical = [op for op in d["operators"] if op["is_canonical_p_0_0_1"]]
    assert len(canonical) == 1, f"Expected 1 canonical SNF for p={p}"
    return canonical[0]["matrix"], canonical[0]


def mat_mul(A, B):
    n = len(A)
    return [[sum(A[i][k] * B[k][j] for k in range(n)) for j in range(n)]
            for i in range(n)]


def mat_sub(A, B):
    return [[A[i][j] - B[i][j] for j in range(len(A[i]))] for i in range(len(A))]


def is_zero_mat(M):
    return all(M[i][j] == 0 for i in range(len(M)) for j in range(len(M[0])))


def frobenius_norm_sq(M):
    return sum(M[i][j] ** 2 for i in range(len(M)) for j in range(len(M[0])))


def left_nullspace(M):
    """
    Basis for {v (row vector): v * M = 0} over Q.
    Equivalently, the right null space of M^T.
    Uses Fraction arithmetic for exactness.
    """
    n = len(M)
    # Row-reduce M^T; free columns give null vectors
    Mt = [[Fraction(M[j][i]) for j in range(n)] for i in range(n)]
    work = [row[:] for row in Mt]

    pivot_cols = []
    pivot_row = 0
    for col in range(n):
        found = next((r for r in range(pivot_row, n) if work[r][col] != 0), None)
        if found is None:
            continue
        pivot_cols.append(col)
        work[pivot_row], work[found] = work[found], work[pivot_row]
        piv = work[pivot_row][col]
        work[pivot_row] = [x / piv for x in work[pivot_row]]
        for row in range(n):
            if row != pivot_row and work[row][col] != 0:
                f = work[row][col]
                work[row] = [work[row][k] - f * work[pivot_row][k] for k in range(n)]
        pivot_row += 1

    free_cols = [c for c in range(n) if c not in pivot_cols]
    null_basis = []
    for fc in free_cols:
        x = [Fraction(0)] * n
        x[fc] = Fraction(1)
        for i, pc in enumerate(pivot_cols):
            x[pc] = -work[i][fc]
        null_basis.append(x)
    return null_basis


def eigenspace(M, lam):
    """Basis for {v (row vec): v * M = lam * v}."""
    n = len(M)
    M_shift = [[M[i][j] - (lam if i == j else 0) for j in range(n)] for i in range(n)]
    return left_nullspace(M_shift)


def apply_mat(v, M):
    """Row vector v (Fractions or ints) times matrix M (ints)."""
    n = len(v)
    return [sum(v[k] * M[k][j] for k in range(n)) for j in range(n)]


def is_in_eigenspace_frac(v, M, lam):
    """Check v * M == lam * v exactly (Fraction arithmetic)."""
    Mv = apply_mat(v, M)
    return all(Mv[j] == lam * v[j] for j in range(len(v)))


def eigenspace_invariance_check(Tp, Tq, lam_p, lam_q):
    """
    Check that eigenspaces of T_p (eigenvalue lam_p and 0) are T_q-invariant.
    Returns dict with per-eigenvalue invariance flags and overall result.
    """
    esp_nonzero = eigenspace(Tp, lam_p)   # dim should be 1
    esp_zero    = eigenspace(Tp, 0)        # dim should be 12

    # Check T_q maps the lam_p-eigenspace into the lam_p-eigenspace
    nonzero_inv = all(is_in_eigenspace_frac(apply_mat(v, Tq), Tp, lam_p)
                      for v in esp_nonzero)

    # Check T_q maps the 0-eigenspace into the 0-eigenspace
    zero_inv = all(is_in_eigenspace_frac(apply_mat(v, Tq), Tp, 0)
                   for v in esp_zero)

    return {
        "lam_p": lam_p,
        "lam_q": lam_q,
        "dim_eigenspace_lam_p": len(esp_nonzero),
        "dim_eigenspace_0":     len(esp_zero),
        "lam_p_eigenspace_Tq_invariant": nonzero_inv,
        "zero_eigenspace_Tq_invariant":  zero_inv,
        "pass": nonzero_inv and zero_inv,
    }


def main():
    mats, meta = {}, {}
    for p in PRIMES:
        M, op = load_canonical(p)
        mats[p] = M
        meta[p] = {
            "trace":             op["trace"],
            "charpoly_factored": op["charpoly_factored"],
            "snf_class_index":   op["snf_class_index"],
        }

    pairs = [(PRIMES[i], PRIMES[j])
             for i in range(len(PRIMES))
             for j in range(i + 1, len(PRIMES))]

    rows = []
    for p, q in pairs:
        Tp, Tq = mats[p], mats[q]
        lp, lq = meta[p]["trace"], meta[q]["trace"]

        # Diagnostic 1: commutator
        comm = mat_sub(mat_mul(Tp, Tq), mat_mul(Tq, Tp))
        d1_pass = is_zero_mat(comm)

        # Diagnostic 2: eigenspace invariance (both directions)
        inv_pq = eigenspace_invariance_check(Tp, Tq, lp, lq)
        inv_qp = eigenspace_invariance_check(Tq, Tp, lq, lp)
        d2_pass = inv_pq["pass"] and inv_qp["pass"]

        rows.append({
            "p":    p,
            "q":    q,
            "pair": f"(T_{p}, T_{q})",
            "diagnostic_1_commutator": {
                "comm_matrix_is_zero":       d1_pass,
                "comm_frobenius_norm_sq":    frobenius_norm_sq(comm),
                "pass": d1_pass,
            },
            "diagnostic_2_eigenspace_invariance": {
                "Tp_eigenspaces_Tq_invariant": inv_pq["pass"],
                "Tq_eigenspaces_Tp_invariant": inv_qp["pass"],
                "detail_Tp_perspective": inv_pq,
                "detail_Tq_perspective": inv_qp,
                "pass": d2_pass,
            },
            "both_diagnostics_pass": d1_pass and d2_pass,
            "both_diagnostics_agree": d1_pass == d2_pass,
            "Tp_Tq_commute": d1_pass and d2_pass,
        })

    all_commute = all(r["Tp_Tq_commute"] for r in rows)
    all_agree   = all(r["both_diagnostics_agree"] for r in rows)

    out = {
        "description": ("Hecke commute table for Sigma_18 in SL2(Hurwitz); "
                        "canonical SNF T_p for p in {2,3,5,7}"),
        "source":      "DATA/sigma18/hecke/T_p.json (he-0rk2.20)",
        "convention":  "row i = image of e_i; T acts on row vectors v |-> v*T",
        "num_pairs":   len(rows),
        "num_commuting_pairs":           sum(1 for r in rows if r["Tp_Tq_commute"]),
        "all_Hecke_operators_commute":   all_commute,
        "both_diagnostics_always_agree": all_agree,
        "primes":             PRIMES,
        "operator_metadata":  {str(p): meta[p] for p in PRIMES},
        "commute_table":      rows,
    }

    with open(OUT_PATH, "w") as fh:
        json.dump(out, fh, indent=2)
    print(f"Written: {OUT_PATH}")

    print(f"\n{'Pair':<12} {'[Tp,Tq]=0':^12} {'EigenInv':^12} {'Commute':^10} {'Agree':^6}")
    print("-" * 58)
    for r in rows:
        d1 = r["diagnostic_1_commutator"]["pass"]
        d2 = r["diagnostic_2_eigenspace_invariance"]["pass"]
        print(f"{r['pair']:<12} {str(d1):^12} {str(d2):^12} {str(r['Tp_Tq_commute']):^10} {str(r['both_diagnostics_agree']):^6}")

    print(f"\nAll commute: {all_commute}")
    print(f"All diagnostics agree: {all_agree}")


if __name__ == "__main__":
    main()
