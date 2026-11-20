#!/usr/bin/env python3
"""Exact rational enclosures for finite-generator hyperbolic polytopes.

Input JSON: {"metric": [[...]], "vertices": [[...]], "tolerance": "1/10"}.
Alternatively supply "rays" with positive first coordinate. Rational entries
must be integers or strings, never JSON floats. Curvature is -1; dimension>=2.
The printed interval is certified, including the discarded ideal caps.
"""
from __future__ import annotations

import argparse
from fractions import Fraction as F
from heapq import heappush, heappop
from itertools import combinations
from math import gcd, isqrt, lcm
import json


def rat(x):
    if isinstance(x, (float, bool)):
        raise ValueError("Use exact rational strings or integers, not floats/bools")
    return F(x)


def dot(a, b):
    return sum((x*y for x, y in zip(a, b)), F(0))


def rref(rows, n):
    a = [list(row) for row in rows]
    piv = []
    for j in range(n):
        k = next((k for k in range(len(piv), len(a)) if a[k][j]), None)
        if k is None:
            continue
        i = len(piv)
        a[i], a[k] = a[k], a[i]
        t = a[i][j]
        a[i] = [x/t for x in a[i]]
        for k in range(len(a)):
            if k != i and a[k][j]:
                t = a[k][j]
                a[k] = [x-t*y for x, y in zip(a[k], a[i])]
        piv.append(j)
    return a, piv


def determinant(matrix):
    a = [list(row) for row in matrix]
    out = F(1)
    for i in range(len(a)):
        k = next((k for k in range(i, len(a)) if a[k][i]), None)
        if k is None:
            return F(0)
        if k != i:
            a[i], a[k] = a[k], a[i]
            out = -out
        t = a[i][i]
        out *= t
        for k in range(i+1, len(a)):
            scale = a[k][i]/t
            for j in range(i+1, len(a)):
                a[k][j] -= scale*a[i][j]
    return out


def primitive(row):
    den = lcm(*(x.denominator for x in row))
    vals = [int(x*den) for x in row]
    g = gcd(*vals)
    if not g:
        raise ValueError("Zero supporting hyperplane")
    return tuple(F(x//g) for x in vals)


def facets(vertices):
    m = len(vertices[0])
    out = set()
    for face in combinations(vertices, m):
        a, piv = rref([list(v)+[F(1)] for v in face], m+1)
        if len(piv) != m:
            continue
        free = next(j for j in range(m+1) if j not in piv)
        n = [F(0)]*(m+1)
        n[free] = F(1)
        for i, j in enumerate(piv):
            n[j] = -a[i][free]
        values = [dot(n[:-1], v)+n[-1] for v in vertices]
        if max(values) <= 0:
            pass
        elif min(values) >= 0:
            n = [-x for x in n]
        else:
            continue
        # Stored inequality a.x <= b, normalized by positive scaling only.
        out.add(primitive(n[:-1]+[-n[-1]]))
    return sorted(out)


def active_vertices(rows, m):
    out = set()
    for chosen in combinations(rows, m):
        a, piv = rref(chosen, m)
        if len(piv) != m:
            continue
        v = tuple(a[i][-1] for i in range(m))
        if all(dot(row[:-1], v) <= row[-1] for row in rows):
            out.add(v)
    return sorted(out)


def sqrt_enclosure(x, accuracy):
    if x < 0 or accuracy <= 0:
        raise ValueError("Invalid square-root enclosure input")
    lo, hi = F(0), F(max(1, isqrt(x.numerator//x.denominator)+1))
    while hi-lo > accuracy:
        mid = (lo+hi)/2
        if mid*mid <= x:
            lo = mid
        else:
            hi = mid
    return lo, hi


def prepare(metric, vertices, tolerance):
    D = [tuple(map(rat, row)) for row in metric]
    m = len(D)
    if m < 2 or any(len(row) != m for row in D):
        raise ValueError("Metric must be a square matrix of dimension >=2")
    if any(D[i][j] != D[j][i] for i in range(m) for j in range(m)):
        raise ValueError("Metric must be symmetric")
    if any(determinant([row[:k] for row in D[:k]]) <= 0
           for k in range(1, m+1)):
        raise ValueError("Metric must be positive definite")
    V = sorted(set(tuple(map(rat, v)) for v in vertices))
    if not V or any(len(v) != m for v in V):
        raise ValueError("Wrong vertex dimensions")
    tau = rat(tolerance)
    if tau <= 0:
        raise ValueError("Tolerance must be positive")
    def bil(v, w):
        return sum((v[i]*D[i][j]*w[j] for i in range(m)
                    for j in range(m)), F(0))
    if any(bil(v, v) > 1 for v in V):
        raise ValueError("A vertex lies outside the closed Klein ball")
    if len(rref([list(v)+[F(1)] for v in V], m+1)[1]) != m+1:
        raise ValueError("Vertex hull must have full dimension")
    rows = facets(V)
    center = tuple(sum(v[i] for v in V)/len(V) for i in range(m))
    ideal = [v for v in V if bil(v, v) == 1]
    caps = []
    for v in ideal:
        r2 = max((bil(w, w)-bil(v, w)**2)/(1-bil(v, w))**2
                 for w in V if w != v)
        rv = max(1, isqrt(r2.numerator//r2.denominator))
        while rv*rv < r2:
            rv += 1
        caps.append((v, rv))
    k, epsilon, tail = 0, F(1), F(0)
    if caps:
        while True:
            epsilon = F(1, 4**k)
            tail = sum((F(2*(2*rv)**(m-1), m-1)*F(1, 2**(k*(m-1)))
                        for _, rv in caps), F(0))
            if tail < tau/3 and all(epsilon < 1-bil(v, center)
                    and epsilon <= F(1, 1+rv*rv) for v, rv in caps):
                break
            k += 1
        for v, _ in caps:
            rows.append(tuple(sum(v[i]*D[i][j] for i in range(m))
                              for j in range(m))+(1-epsilon,))
        K = active_vertices(rows, m)
    else:
        K = V
    if not K:
        raise ArithmeticError("Strict interior truncation unexpectedly empty")
    rho = max(bil(v, v) for v in K)
    if not 0 <= rho < 1:
        raise ArithmeticError("Compact truncation margin not certified")
    lo = tuple(min(v[i] for v in K) for i in range(m))
    hi = tuple(max(v[i] for v in K) for i in range(m))
    volume = F(1)
    for a, b in zip(lo, hi):
        volume *= b-a
    if volume <= 0:
        raise ArithmeticError("Full-dimensional truncation lost")
    return D, rows, lo, hi, rho, tail, tau, {
        "dimension": m, "metric": D, "input_vertices": V,
        "inequalities": rows, "truncated_vertices": K,
        "ideal_cap_radii": [rv for _, rv in caps],
        "cap_exponent": k if caps else None,
        "cap_epsilon": epsilon if caps else None,
        "tail_upper": tail, "margin": 1-rho,
        "bounding_volume": volume,
    }


def certified_volume(metric, vertices, tolerance, max_boxes=None):
    D, rows, lo, hi, rho, tail, tau, record = prepare(metric, vertices, tolerance)
    m, det = len(D), determinant(D)
    accuracy = tau/(12*record["bounding_volume"])
    def cell(lo, hi):
        inside = True
        for row in rows:
            mn = sum(a*(l if a >= 0 else h)
                     for a, l, h in zip(row[:-1], lo, hi))
            if mn > row[-1]:
                return F(0), F(0)
            mx = sum(a*(h if a >= 0 else l)
                     for a, l, h in zip(row[:-1], lo, hi))
            if mx > row[-1]:
                inside = False
        c = [(a+b)/2 for a, b in zip(lo, hi)]
        h = [(b-a)/2 for a, b in zip(lo, hi)]
        wc = sum(c[i]*D[i][j]*c[j] for i in range(m) for j in range(m))
        error = sum(abs(D[i][j])*(abs(c[i])*h[j]+h[i]*abs(c[j])+h[i]*h[j])
                    for i in range(m) for j in range(m))
        low = max(F(0), wc-error)
        if low > rho:
            return F(0), F(0)
        high = min(rho, wc+error)
        vol = F(1)
        for a, b in zip(lo, hi):
            vol *= b-a
        upper = sqrt_enclosure(det/(1-high)**(m+1), accuracy)[1]*vol
        lower = (sqrt_enclosure(det/(1-low)**(m+1), accuracy)[0]*vol
                 if inside else F(0))
        return lower, upper
    lower, upper = cell(lo, hi)
    heap, serial, evaluated = [], 0, 1
    heappush(heap, (lower-upper, serial, lo, hi, lower, upper))
    while upper+tail-lower > tau:
        if max_boxes is not None and evaluated+2 > max_boxes:
            raise RuntimeError(f"Incomplete: box limit {max_boxes}; no answer certified")
        _, _, lo, hi, old_l, old_u = heappop(heap)
        lower -= old_l
        upper -= old_u
        axis = max(range(m), key=lambda i: hi[i]-lo[i])
        middle = (lo[axis]+hi[axis])/2
        mid_hi, mid_lo = list(hi), list(lo)
        mid_hi[axis] = mid_lo[axis] = middle
        for a, b in ((lo, tuple(mid_hi)), (tuple(mid_lo), hi)):
            l, u = cell(a, b)
            lower += l
            upper += u
            serial += 1
            evaluated += 1
            if u > l:
                heappush(heap, (l-u, serial, a, b, l, u))
        if not heap and upper+tail-lower > tau:
            raise ArithmeticError("No positive-width cells despite unresolved gap")
    record.update(lower=lower, upper=upper+tail, width=upper+tail-lower,
                  requested_tolerance=tau, boxes_evaluated=evaluated,
                  sqrt_endpoint_accuracy=accuracy,
                  method="exact-rational-adaptive-klein-v1")
    return record


def from_rays(rays):
    rows = [tuple(map(rat, ray)) for ray in rays]
    if any(not row or row[0] <= 0 for row in rows):
        raise ValueError("Cone rays must be future-oriented with positive first coordinate")
    return [tuple(x/row[0] for x in row[1:]) for row in rows]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", help="JSON input file")
    parser.add_argument("--max-boxes", type=int, default=None)
    args = parser.parse_args()
    with open(args.input) as stream:
        data = json.load(stream)
    if ("vertices" in data) == ("rays" in data):
        raise ValueError("Supply exactly one of vertices or rays")
    vertices = data["vertices"] if "vertices" in data else from_rays(data["rays"])
    record = certified_volume(data["metric"], vertices, data["tolerance"], args.max_boxes)
    print(json.dumps(record, default=str, indent=2))


if __name__ == "__main__":
    main()
