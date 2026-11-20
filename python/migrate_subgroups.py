"""
Migrate legacy subgroup flat files to current DATA/subgroups/ layout.

- Source: DATA/data-legacy-01/data-upf/subgroups/<old_order_label>/*.txt
- Target: DATA/subgroups/<new_order_label>/<new_label>.txt

Changes per file:
  - Insert \\N for three new fields: coset_table (pos 1), prelabel (pos 15),
    provisional_ordinals (pos 16)
  - Replace old order label in 'label' field and 'order' field
  - Rename file to use new order label prefix
"""

import os
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LEGACY_BASE = os.path.join(REPO, "DATA", "data-legacy-01", "data-upf", "subgroups")
TARGET_BASE = os.path.join(REPO, "DATA", "subgroups")

LABEL_MAP = {
    "2.1.m4.1W6TEV":    "2.1.m4.1.2.1.1.2.1.1",
    "2.2.m8.1xUxWd":    "2.2.m8.2.4.1.2.4.1.1",
    "2.3.m3.1brKKZ":    "2.3.m3.12.6.1.3.3.1.1",
    "2.7.m7.1PUyAB":    "2.7.m7.28.14.1.7.7.1.1",
    "2.b.m11.4veH9L":   "2.b.m11.44.22.1.11.11.1.1",
    "3.1_1.m64.42cfVP": "3.1_1.m64.1.2.1.4.2.1.1",
}

# Legacy 19-field alphabetical order:
#  0  abelian_rank
#  1  cusp_representatives
#  2  generators_fp
#  3  generators_matrix
#  4  homological_rank
#  5  index
#  6  known_conjugate_intersection
#  7  known_gamma0_level
#  8  known_level_pdet
#  9  label                          ← relabel
# 10  low_index_number
# 11  manin_rank
# 12  num_cusps
# 13  order                          ← relabel
# 14  relations
# 15  right_transversal_fp
# 16  right_transversal_matrix
# 17  timing
# 18  torsion
#
# Current 22-field alphabetical order inserts:
#  1  coset_table          \N
# 15  prelabel             \N
# 16  provisional_ordinals \N

total = 0
errors = 0

for old_lbl, new_lbl in LABEL_MAP.items():
    src_dir = os.path.join(LEGACY_BASE, old_lbl)
    if not os.path.isdir(src_dir):
        print(f"SKIP {old_lbl}: source dir not found")
        continue

    dst_dir = os.path.join(TARGET_BASE, new_lbl)
    os.makedirs(dst_dir, exist_ok=True)

    count = 0
    for fname in sorted(os.listdir(src_dir)):
        if not fname.endswith(".txt"):
            continue

        with open(os.path.join(src_dir, fname)) as f:
            line = f.read().strip()

        fields = line.split("|")
        if len(fields) != 19:
            print(f"ERROR: {fname}: expected 19 fields, got {len(fields)}")
            errors += 1
            continue

        # Relabel label (field 9) and order (field 13)
        new_label_val = fields[9].replace(old_lbl, new_lbl, 1)
        fields[9]  = new_label_val
        fields[13] = new_lbl

        # Build 22-field line
        new_fields = (
            [fields[0]]       # abelian_rank
            + [r"\N"]         # coset_table  (NEW)
            + fields[1:9]     # cusp_representatives .. known_level_pdet
            + [fields[9]]     # label (relabeled)
            + fields[10:13]   # low_index_number, manin_rank, num_cusps
            + [fields[13]]    # order (relabeled)
            + [r"\N"]         # prelabel  (NEW)
            + [r"\N"]         # provisional_ordinals  (NEW)
            + fields[14:19]   # relations .. torsion
        )

        assert len(new_fields) == 22, f"{fname}: built {len(new_fields)} fields"

        new_fname = fname.replace(old_lbl, new_lbl, 1)
        with open(os.path.join(dst_dir, new_fname), "w") as f:
            f.write("|".join(new_fields) + "\n")

        count += 1
        total += 1

    print(f"{old_lbl} → {new_lbl}: {count} files")

print(f"\nTotal: {total} files migrated, {errors} errors")
