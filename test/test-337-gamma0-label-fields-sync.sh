#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS=(
  "$ROOT/make/one-offs/repair-gamma0-labels.mag"
  "$ROOT/make/one-offs/make-relabel-gamma0.mag"
)

fail=0

for SCRIPT in "${SCRIPTS[@]}"; do
  base="$(basename "$SCRIPT")"

  if grep -n "Pipe(\"mv '" "$SCRIPT" >/tmp/test-337-mv-grep.txt; then
    echo "FAIL: $base still uses bare mv in live rename path"
    cat /tmp/test-337-mv-grep.txt
    fail=$((fail+1))
  else
    echo "PASS: $base has no bare mv live rename"
  fi

  if grep -nF 'item_label[n+2..];' "$SCRIPT" >/tmp/test-337-slice-grep.txt; then
    echo "FAIL: $base still uses open-ended item_label slice"
    cat /tmp/test-337-slice-grep.txt
    fail=$((fail+1))
  else
    echo "PASS: $base has bounded item_label slice"
  fi

  if grep -E 'g0`label := new_(lbl|label)' "$SCRIPT" >/dev/null; then
    echo "PASS: $base rewrites serialized label"
  else
    echo "FAIL: $base missing serialized label rewrite"
    fail=$((fail+1))
  fi

  if grep -F 'g0`defining_element_label := new_suffix' "$SCRIPT" >/dev/null; then
    echo "PASS: $base rewrites serialized defining_element_label"
  else
    echo "FAIL: $base missing serialized defining_element_label rewrite"
    fail=$((fail+1))
  fi

  # The record is rewritten either directly or through a verified temp file.
  if grep -F 'WriteLMFDBGamma0(g0 : Overwrite := true)' "$SCRIPT" >/dev/null \
     || grep -F 'PrintFileSafe(tmp_path, SaveLMFDBObject(g0) : Overwrite := true)' "$SCRIPT" >/dev/null; then
    echo "PASS: $base overwrites the Gamma0 record"
  else
    echo "FAIL: $base missing an overwrite of the Gamma0 record"
    fail=$((fail+1))
  fi

  for needle in 'VERIFY FAIL (serialized label)' 'VERIFY FAIL (serialized defining_element_label)'; do
    if grep -F "$needle" "$SCRIPT" >/dev/null; then
      echo "PASS: $base found $needle"
    else
      echo "FAIL: $base missing $needle"
      fail=$((fail+1))
    fi
  done
done

if [[ "$fail" -ne 0 ]]; then
  echo "test-337-gamma0-label-fields-sync: FAIL=$fail"
  exit 1
fi

echo "test-337-gamma0-label-fields-sync: OK"
