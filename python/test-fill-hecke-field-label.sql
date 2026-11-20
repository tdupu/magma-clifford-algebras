-- test-fill-hecke-field-label.sql
-- #282: Fixture-based test for fill-hecke-field-label.sql logic.
-- Uses temp tables (never touches real eigenform tables).
-- Run against the hecke DB (needs nf_fields in search path).
--
-- Expected output: one row per assertion, all result = 'PASS'.
-- Any 'FAIL' row indicates a broken invariant.
--
-- Usage:
--   psql -d hecke -f test-fill-hecke-field-label.sql

BEGIN;

-- ── Fixture table ──────────────────────────────────────────────────────────

CREATE TEMP TABLE t_eigenforms (
    label             text PRIMARY KEY,
    hecke_field_label text,
    hecke_field_poly  jsonb
) ON COMMIT DROP;

INSERT INTO t_eigenforms VALUES
    -- Case 1: rational (Q) — skip entirely; poly = [0,1] sentinel
    ('case1-rational',      '',        '[0, 1]'),
    -- Case 2: Q(√5) — poly [-1,-1,1] → label '2.2.5.1'
    ('case2-qsqrt5',        '',        '[-1, -1, 1]'),
    -- Case 3: Q(√2) — poly [-2,0,1] → label '2.2.8.1'
    ('case3-qsqrt2',        '',        '[-2, 0, 1]'),
    -- Case 4: already filled — idempotency; UPDATE must not change
    ('case4-already-filled','2.2.5.1', '[-1, -1, 1]'),
    -- Case 5: poly not in nf_fields (synthetic large-prime discriminant)
    ('case5-unknown',       '',        '[999983, 0, 1]');

-- ── Run fill logic (mirrors fill-hecke-field-label.sql verbatim) ───────────

UPDATE t_eigenforms e
SET    hecke_field_label = n.label
FROM   nf_fields n
WHERE  e.hecke_field_label = ''
  AND  e.hecke_field_poly  IS DISTINCT FROM '[0, 1]'::jsonb
  AND  n.degree = jsonb_array_length(e.hecke_field_poly) - 1
  AND  n.coeffs = ARRAY(
           SELECT value::numeric
           FROM   jsonb_array_elements(e.hecke_field_poly)
       );

-- ── Idempotency: second run must change 0 rows ─────────────────────────────

DO $$
DECLARE
    rows_changed integer;
BEGIN
    UPDATE t_eigenforms e
    SET    hecke_field_label = n.label
    FROM   nf_fields n
    WHERE  e.hecke_field_label = ''
      AND  e.hecke_field_poly  IS DISTINCT FROM '[0, 1]'::jsonb
      AND  n.degree = jsonb_array_length(e.hecke_field_poly) - 1
      AND  n.coeffs = ARRAY(
               SELECT value::numeric
               FROM   jsonb_array_elements(e.hecke_field_poly)
           );
    GET DIAGNOSTICS rows_changed = ROW_COUNT;
    IF rows_changed <> 0 THEN
        RAISE EXCEPTION 'idempotency failed: second run changed % row(s)', rows_changed;
    END IF;
END $$;

-- ── Assertions ─────────────────────────────────────────────────────────────

SELECT
    label,
    hecke_field_label AS got,
    CASE label
        WHEN 'case1-rational'       THEN ''
        WHEN 'case2-qsqrt5'         THEN '2.2.5.1'
        WHEN 'case3-qsqrt2'         THEN '2.2.8.1'
        WHEN 'case4-already-filled' THEN '2.2.5.1'
        WHEN 'case5-unknown'        THEN ''
    END AS expected,
    CASE
        WHEN hecke_field_label = CASE label
            WHEN 'case1-rational'       THEN ''
            WHEN 'case2-qsqrt5'         THEN '2.2.5.1'
            WHEN 'case3-qsqrt2'         THEN '2.2.8.1'
            WHEN 'case4-already-filled' THEN '2.2.5.1'
            WHEN 'case5-unknown'        THEN ''
        END THEN 'PASS'
        ELSE 'FAIL'
    END AS result
FROM  t_eigenforms
ORDER BY label;

ROLLBACK;
