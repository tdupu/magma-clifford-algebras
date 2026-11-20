#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CLASSIFIER="$ROOT/magma/make/one-offs/classify-gamma0-archive-recovery.mag"
STAGER="$ROOT/magma/make/one-offs/stage-gamma0-archive-recovery.mag"
IMPORTER="$ROOT/magma/make/one-offs/import-gamma0-archive-recovery.mag"

grep -q 'classification := "snf_drift_recompute"' "$CLASSIFIER"
grep -q 'classification := "clean_stage"' "$CLASSIFIER"
grep -q 'classification := "generator_repair_stage"' "$CLASSIFIER"
grep -q 'procedure conjugate_gamma0_to_canonical_snf' "$CLASSIFIER"
grep -q 'g0_stage`defining_element := jsonify_matrix(D_can)' "$CLASSIFIER"
grep -q 'img^(L_fp^-1)' "$CLASSIFIER"
grep -q 'g0_stage`matrix_generators := jsonify_matrix_list' "$CLASSIFIER"
grep -q 'certify_gamma0_transversal(SL2O, D_can, T_can' "$CLASSIFIER"
grep -q 'certify_gamma0_label_consistency(SL2O, g0_relabelled' "$CLASSIFIER"
grep -q 'certify_gamma0_presentation(SL2O, g0_relabelled' "$CLASSIFIER"
grep -q 'certify_gamma0_stored_matrix_presentation(SL2O, g0_relabelled' "$CLASSIFIER"
grep -q 'skip_slow_canonicalize := GetEnv("SKIP_SLOW_CANONICALIZE") eq "1"' "$CLASSIFIER"
grep -q 'slow canonicalization skipped' "$CLASSIFIER"
grep -Fq 'D_json := LoadJsonb(raw_fields[2])' "$CLASSIFIER"
grep -Fq 'phase=read_full_record' "$CLASSIFIER"
grep -q 'defer_full_certification := GetEnv("DEFER_FULL_CERTIFICATION") eq "1"' "$CLASSIFIER"
grep -q 'certification deferred to stager' "$CLASSIFIER"
if grep -Eq 'cp -|mv -|rm -' "$CLASSIFIER"; then
  echo "classifier must be read-only"
  exit 1
fi

grep -q 'STAGE_ROOT is required' "$STAGER"
grep -q 'raw_fields := rewrite_raw_gamma0_identity' "$STAGER"
grep -q 'repair_raw_gamma0_generators(SL2O, ~raw_fields' "$STAGER"
grep -q 'post_presentation_ok := repair_relations_ok' "$STAGER"
grep -q 'post_matrix_ok := repair_relations_ok' "$STAGER"
grep -q 'classification eq "clean_stage" or classification eq "generator_repair_stage"' "$STAGER"
grep -q 'stage_status := "staged_ok"' "$STAGER"
if grep -Eq 'magma/DATA/gamma0|\\.\\./\\.\\./DATA/gamma0' "$STAGER"; then
  echo "stager must not write live DATA/gamma0"
  exit 1
fi

grep -q 'function build_snf_label_lookup' "$CLASSIFIER"
grep -q 'function snf_lookup_label' "$CLASSIFIER"
grep -q 'snfs_by_det, _ := snfs_up_to(O, max_pdet)' "$CLASSIFIER"
grep -q 'canonical_label := snf_lookup_label' "$CLASSIFIER"
grep -q 'canonical_label_in ne expected_label' "$STAGER"
for f in "$CLASSIFIER" "$STAGER"; do
  if grep -q 'get_label(SL2O, D_can)' "$f"; then
    echo "$(basename "$f") must use precomputed SNF labels, not get_label(SL2O, D_can)"
    exit 1
  fi
  if grep -q 'get_label(O, D_can)' "$f"; then
    echo "$(basename "$f") must use precomputed SNF suffixes, not get_label(O, D_can)"
    exit 1
  fi
done

grep -q 'I_HAVE_A_BACKUP=1 is required' "$IMPORTER"
grep -q 'OpenTest(live_path, "r")' "$IMPORTER"
grep -q 'import_status := "skip_exists"' "$IMPORTER"
grep -q 'import_status := "imported"' "$IMPORTER"
grep -q 'write_lmfdb_gamma0(g0_stage : overwrite := false)' "$IMPORTER"
grep -q 'certify_gamma0_label_consistency(SL2O, expected_label' "$IMPORTER"
grep -q 'certify_gamma0_presentation(SL2O, expected_label' "$IMPORTER"
grep -q 'certify_gamma0_stored_matrix_presentation(SL2O, expected_label' "$IMPORTER"
echo "test-gamma0-archive-recovery-static.sh: PASS"
