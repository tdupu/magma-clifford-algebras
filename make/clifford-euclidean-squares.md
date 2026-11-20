# Clifford-Euclidean Squares

Tuples `sq` such that `Cl(Q, sq)` admits a norm-Euclidean maximal order, grouped by whether that order is also `*`-invariant. The `*`-invariant lists are what `package-make.mag` (`SQUARES_DIM1/2/3/4`) and the pipeline iterate over.

Source: `make-clifford-euclidean-1/2/3/4/5.mag`, `package-make.mag`, direct survey of `DATA/orders/`, and `test/test-order-euclidean-survey.mag`.

---

## Norm-Euclidean AND *-invariant (used by the pipeline)

These are `SQUARES_DIM1/2/3/4/5` in `package-make.mag`.

### Dim 1 — imaginary quadratic fields Q(√−d) (5 entries, complete)

```
[-1], [-2], [-3], [-7], [-11]
```

All 5 confirmed in `DATA/orders/` as norm-Euclidean and `*`-invariant.

### Dim 2 — quaternion algebras (11 entries, verified)

```
[-1,-1],  [-1,-2],  [-1,-3],  [-2,-2],  [-2,-3],
[-2,-6],  [-1,-7],  [-1,-10], [-2,-10],
[-2,-14], [-2,-26]
```

`[-2,-2]` added: `maximal_orders(Q,[-2,-2])` returns 1 order, confirmed eucl+star (0.05s).
All 11 confirmed via `test/test-order-euclidean-survey.mag`.

### Dim 3 — rank-8 Clifford algebras (21 entries, verified)

```
[-1,-1,-1],  [-1,-1,-2],  [-1,-1,-3],  [-1,-1,-6],
[-1,-2,-2],  [-1,-2,-6],  [-1,-2,-10], [-1,-2,-26],
[-1,-3,-3],  [-1,-3,-6],  [-1,-3,-7],  [-1,-6,-6],  [-1,-6,-22],
[-2,-2,-2],  [-2,-2,-3],  [-2,-2,-6],
[-2,-3,-6],  [-2,-3,-14], [-2,-5,-6],  [-2,-5,-10],
[-3,-3,-3]
```

All 21 confirmed norm-Euclidean and `*`-invariant (at least one truly maximal order).
Note: algebras like `[-1,-3,-3]` and `[-2,-2,-3]` also have maximal orders that are
eucl+not-star — all maximal orders are stored in `DATA/orders/`.

`[-1,-3,-6]` and `[-3,-3,-3]` added 2026-06-11 from ALERT.log `NEW-EUCLIDEAN-DIM3`
entries during the daemon run. Verified via `test/test-new-euclidean-dim3-squares.mag`:
- `sq=[-1,-3,-6]`: 6 maximal orders confirmed eucl+star (`4.1_3_6.1048576.839808.144.1.16.2.1.{1..6}`)
- `sq=[-3,-3,-3]`: 12 maximal orders confirmed eucl+star (`4.3_3_3.5308416.1259712.216.1.81.3.2.{1..12}`)

Both signatures also have maximal orders that are star-invariant but NOT norm-Euclidean
(2 + 8 orders respectively) — stored in `DATA/orders/` for reference but excluded from SQUARES_DIM3.

### Dim 4 — rank-16 Clifford algebras (1 entry, computation in progress)

```
[-1,-1,-1,-1]
```

Present in `make-clifford-euclidean-4.mag`. Computation launched 2026-07-12 (he-vdoi).
No `DATA/orders/5.*` files yet (in-flight).

### Dim 5 — rank-32 Clifford algebras (open question, computation in progress)

```
[-1,-1,-1,-1,-1]
```

Present in `make-clifford-euclidean-5.mag`. Computation launched 2026-07-12 (he-vdoi).
No `DATA/orders/6.*` files yet (in-flight). `SQUARES_DIM5 = []` in `package-make.mag`
pending confirmation that any maximal order is norm-Euclidean and `*`-invariant.

---

## Norm-Euclidean but NOT *-invariant (excluded from pipeline)

These algebras have norm-Euclidean maximal orders, but NO maximal order is `*`-invariant.
Confirmed via `maximal_orders(cl)` in `test/test-order-euclidean-survey.mag`.

### Dim 2 (2 entries)

```
[-1,-6],  [-2,-5]
```

Each has 2 truly maximal orders, both eucl+not-star.
Files in `DATA/orders/3.1_6.*` and `DATA/orders/3.2_5.*`.

### Dim 3 (2 entries)

```
[-1,-1,-5],  [-2,-2,-5]
```

`[-1,-1,-5]`: 2 truly maximal orders (32s), both eucl+not-star. Files: `4.1_1_5.*`.
`[-2,-2,-5]`: 2 truly maximal orders (47s), both eucl+not-star. Files: `4.2_2_5.*`.
Previously listed in `SQUARES_DIM3` in error (based on theoretical expectation);
moved to `SQUARES_NOT_STAR_DIM3` after computational confirmation.
