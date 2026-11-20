-- fill-hecke-field-label.sql
-- #282: Back-fill hecke_field_label from nf_fields for non-rational eigenforms.
-- Run once (or repeatedly — idempotent) after any cbmf batch upload that may
-- include K ≠ Q eigenforms.  Only rows with hecke_field_label = '' are touched.
--
-- Requires: lmfdb.clifford_cbmf_{gamma0,sub}_eigenforms populated;
--           nf_fields accessible in the search path (public.nf_fields).
--
-- Degree > 4 fields: LMFDB nf_fields coverage is sparse above degree 4.
-- Un-matched rows are left with hecke_field_label = '' (correct — no label
-- to assign until coverage expands).  Never overwrites a non-empty label.

-- ── gamma0 eigenforms ──────────────────────────────────────────────────────

UPDATE lmfdb.clifford_cbmf_gamma0_eigenforms e
SET    hecke_field_label = n.label
FROM   nf_fields n
WHERE  e.hecke_field_label = ''
  AND  e.hecke_field_poly  IS DISTINCT FROM '[0, 1]'::jsonb
  AND  n.degree = jsonb_array_length(e.hecke_field_poly) - 1
  AND  n.coeffs = ARRAY(
           SELECT value::numeric
           FROM   jsonb_array_elements(e.hecke_field_poly)
       );

-- ── sub eigenforms ─────────────────────────────────────────────────────────

UPDATE lmfdb.clifford_cbmf_sub_eigenforms e
SET    hecke_field_label = n.label
FROM   nf_fields n
WHERE  e.hecke_field_label = ''
  AND  e.hecke_field_poly  IS DISTINCT FROM '[0, 1]'::jsonb
  AND  n.degree = jsonb_array_length(e.hecke_field_poly) - 1
  AND  n.coeffs = ARRAY(
           SELECT value::numeric
           FROM   jsonb_array_elements(e.hecke_field_poly)
       );
