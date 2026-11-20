#!/usr/bin/env bash
set -euo pipefail

# Backed-up field clear for the four 3.1_7...11.* Gamma0 records whose CBMF
# workers hit manin_rank_identity_violation on 2026-07-29.
#
# This edits only fields 6, 10, and 13 in the pipe-delimited one-line record:
#   6  homological_rank
#   10 manin_rank
#   13 num_cusps

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd "$script_dir/../../.." && pwd)"
cd "$repo_dir"

order="3.1_7.m784.112.56.1.49.7.1.1"
labels=(
  "3.1_7.m784.112.56.1.49.7.1.1.11.2"
  "3.1_7.m784.112.56.1.49.7.1.1.11.3"
  "3.1_7.m784.112.56.1.49.7.1.1.11.4"
  "3.1_7.m784.112.56.1.49.7.1.1.11.5"
)

stamp="$(date +%Y%m%d-%H%M%S)"
backup_dir="dispatch/backups/gamma0-rank-clear-11s-lineedit-$stamp"

for label in "${labels[@]}"; do
  f="magma/DATA/gamma0/$order/$label"
  b="$backup_dir/$order/$label"

  if [[ ! -f "$f" ]]; then
    echo "MISSING $f" >&2
    exit 4
  fi

  mkdir -p "$(dirname "$b")"
  cp -pf "$f" "$b"

  printf 'BEFORE %s ' "$label"
  awk -F'|' 'NR==1 { printf "h=%s manin=%s cusps=%s fields=%s\n", $6, $10, $13, NF }' "$f"

  tmp="$f.tmp.$$"
  awk 'BEGIN { FS=OFS="|" } NF { $6="\\N"; $10="\\N"; $13="\\N" } { print }' "$f" > "$tmp"
  mv -f "$tmp" "$f"

  printf 'AFTER  %s ' "$label"
  awk -F'|' 'NR==1 { printf "h=%s manin=%s cusps=%s fields=%s\n", $6, $10, $13, NF }' "$f"
done

printf 'BACKUP_DIR=%s\n' "$backup_dir"
