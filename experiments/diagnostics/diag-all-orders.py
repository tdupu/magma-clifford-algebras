#!/usr/bin/env python3
"""
diag-all-orders.py — survey relator structure of all Gamma0 items across all orders.

Reads stored fp_generators and relations fields directly from disk (no Magma needed).
Produces output in the same format as diag-hurwitz-all.log.

Field layout (current, 17-field format — alphabetically sorted ATTRS):
  0: abelianization
  1: defining_element
  2: defining_element_label
  3: fp_coset_representatives
  4: fp_generators            <-- number of generators
  5: homological_rank
  6: index
  7: label
  8: level_norm
  9: manin_rank
 10: matrix_coset_representatives
 11: matrix_generators
 12: num_cusps
 13: order
 14: rank
 15: relations                <-- relator words
 16: timing

Legacy 14-field format (missing homological_rank, manin_rank, num_cusps):
  4: fp_generators
 12: relations

Run from magma/make/one-offs/ or supply full paths.
"""

import json
import os
import sys

BINLEN = 16  # binary-relation length threshold (same as diag-hurwitz-all.mag)

GAMMA0_DIR = os.path.join(os.path.dirname(__file__), "../../DATA/gamma0")

# All order directories to process (excluding none — run all).
# These match the DATA/gamma0/ subdirectory names exactly.
ORDERS = sorted(os.listdir(GAMMA0_DIR))


def analyse_file(fpath):
    """Return (item_lbl, ng, stats_dict) for a single gamma0 data file."""
    raw = open(fpath).read().strip()
    # A file may contain duplicate records (two lines). Use the first non-empty.
    lines = [l for l in raw.split("\n") if l.strip()]
    if not lines:
        return None
    line = lines[0]
    parts = line.split("|")
    nf = len(parts)
    if nf == 17:
        fp_gen_idx = 4
        rel_idx = 15
    elif nf == 14:
        # Legacy format (missing homological_rank, manin_rank, num_cusps)
        fp_gen_idx = 4
        rel_idx = 12
    else:
        # Unknown format — try to locate relations by scanning
        raise ValueError(f"Unexpected field count {nf} in {fpath}")

    fp_gens = json.loads(parts[fp_gen_idx])
    rels_raw = json.loads(parts[rel_idx])
    ng = len(fp_gens)
    nrels = len(rels_raw)

    nun = nbin = nbinlong = nter = nlong = 0
    longcnt = []
    for w in rels_raw:
        gs = set(abs(x) for x in w)
        if len(gs) == 1:
            nun += 1
        elif len(gs) == 2 and len(w) <= BINLEN:
            nbin += 1
        elif len(gs) == 2:
            nbinlong += 1
            longcnt.append(2)
        elif len(gs) == 3:
            nter += 1
        else:
            nlong += 1
            longcnt.append(len(gs))
    longcnt.sort()

    item_lbl = os.path.basename(fpath)
    return {
        "item": item_lbl,
        "ng": ng,
        "nrels": nrels,
        "unary": nun,
        "binary": nbin,
        "binlong": nbinlong,
        "ternary": nter,
        "long": nlong,
        "longspans": longcnt,
    }


def format_longspans(spans):
    """Format longspans list like Magma's Sort(longcnt) output."""
    if not spans:
        return "[ ]"
    return "[ " + ", ".join(str(x) for x in spans) + " ]"


def run():
    log_path = os.path.join(os.path.dirname(__file__), "logs/diag-all-orders.log")
    os.makedirs(os.path.dirname(log_path), exist_ok=True)

    # Per-order summary accumulators
    order_summaries = {}

    total_slow = 0   # ng > 20 or ternary > 10
    total_highrisk = 0  # ng > 25

    with open(log_path, "w") as out:
        for order_lbl in ORDERS:
            order_dir = os.path.join(GAMMA0_DIR, order_lbl)
            if not os.path.isdir(order_dir):
                continue
            item_files = sorted(os.listdir(order_dir))
            if not item_files:
                continue

            order_max_ng = 0
            order_max_nrels = 0
            order_max_ternary = 0
            order_slow = 0
            order_highrisk = 0

            print(f"# ORDER {order_lbl}  ({len(item_files)} items)", file=out)
            for fname in item_files:
                fpath = os.path.join(order_dir, fname)
                try:
                    r = analyse_file(fpath)
                except Exception as e:
                    print(f"ERROR processing {fpath}: {e}", file=out)
                    continue
                if r is None:
                    continue

                slow_flag = (r["ng"] > 20 or r["ternary"] > 10)
                highrisk_flag = r["ng"] > 25
                flag = ""
                if highrisk_flag:
                    flag = " [HIGH-RISK]"
                    order_highrisk += 1
                    total_highrisk += 1
                elif slow_flag:
                    flag = " [SLOW]"
                    order_slow += 1
                    total_slow += 1

                spans_str = format_longspans(r["longspans"])
                print(
                    f"ITEM={r['item']} ng={r['ng']} nrels={r['nrels']} "
                    f"unary={r['unary']} binary={r['binary']} binlong={r['binlong']} "
                    f"ternary={r['ternary']} long={r['long']} longspans={spans_str}"
                    f"{flag}",
                    file=out,
                )

                order_max_ng = max(order_max_ng, r["ng"])
                order_max_nrels = max(order_max_nrels, r["nrels"])
                order_max_ternary = max(order_max_ternary, r["ternary"])

            order_summaries[order_lbl] = {
                "nitems": len(item_files),
                "max_ng": order_max_ng,
                "max_nrels": order_max_nrels,
                "max_ternary": order_max_ternary,
                "slow": order_slow,
                "highrisk": order_highrisk,
            }
            print("", file=out)  # blank line between orders

        # Write summary at the end
        print("=" * 80, file=out)
        print("SUMMARY BY ORDER", file=out)
        print("=" * 80, file=out)
        hdr = f"{'ORDER':<45} {'N':>5} {'max_ng':>6} {'max_nrels':>9} {'max_tern':>8} {'slow':>5} {'hiRisk':>6}"
        print(hdr, file=out)
        print("-" * len(hdr), file=out)
        for order_lbl, s in order_summaries.items():
            print(
                f"{order_lbl:<45} {s['nitems']:>5} {s['max_ng']:>6} "
                f"{s['max_nrels']:>9} {s['max_ternary']:>8} "
                f"{s['slow']:>5} {s['highrisk']:>6}",
                file=out,
            )
        print("-" * len(hdr), file=out)
        print(f"Totals: slow={total_slow}  high-risk={total_highrisk}", file=out)
        print("", file=out)
        print("Flags: [SLOW]=ng>20 or ternary>10; [HIGH-RISK]=ng>25", file=out)

    return log_path, order_summaries, total_slow, total_highrisk


if __name__ == "__main__":
    log_path, order_summaries, total_slow, total_highrisk = run()
    print(f"Wrote: {log_path}")
    print()
    print("=== SUMMARY ===")
    for order_lbl, s in order_summaries.items():
        flags = []
        if s["highrisk"]:
            flags.append(f"{s['highrisk']} high-risk")
        if s["slow"]:
            flags.append(f"{s['slow']} slow")
        flag_str = f"  *** {', '.join(flags)}" if flags else ""
        print(
            f"  {order_lbl:<45} n={s['nitems']:>4}  max_ng={s['max_ng']:>3}"
            f"  max_ternary={s['max_ternary']:>3}{flag_str}"
        )
    print()
    print(f"Total potentially-slow (ng>20 or ternary>10): {total_slow}")
    print(f"Total high-risk (ng>25):                       {total_highrisk}")
