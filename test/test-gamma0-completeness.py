"""Cache-relative completeness must count missing rows, not just existing ones."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("gen_tables", ROOT / "scripts/gen-tables.py")
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)


class Completeness(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.cache = Path(tmp.name)
        patcher = patch.object(gen, "DATA_ORDER_SNFS", self.cache)
        patcher.start()
        self.addCleanup(patcher.stop)

    def seed(self, bound=49, buckets=None):
        if buckets is None:
            buckets = [[1, ["identity"]], [23, ["a"]], [24, ["b", "c"]],
                       [25, ["d"]], [27, ["e"]]]
        (self.cache / "order").write_text(f"order|{bound}|[]|{json.dumps(buckets)}|[]\n")

    def row(self, suffix, index=3000):
        return {"label": "order." + suffix, "ab_rank": 1,
                "hom_rank": "\\N", "index": str(index)}

    def test_missing_rows_and_phase_overflow(self):
        self.seed()
        result = gen.gamma0_completeness("order", [self.row("23.1"), self.row("24.1", 10)])
        self.assertEqual(result["expected"], 4)
        self.assertEqual(result["recorded"], 2)
        self.assertEqual(result["missing_prime_power"], ["order.25.1"])
        self.assertEqual(result["missing_composite"], ["order.24.2"])
        self.assertEqual(result["rank_pending_outside_phases"], 1)
        self.assertEqual(result["rank_pending_within_phases"], 1)
        self.assertFalse(result["gamma0_rows_complete"])

    def test_partial_and_missing_caches_cannot_be_complete(self):
        self.assertEqual(gen.gamma0_completeness("absent", [])["cache_status"], "unknown")
        self.seed(23, [[23, ["a"]]])
        result = gen.gamma0_completeness("order", [self.row("23.1")])
        self.assertEqual(result["cache_status"], "partial")
        self.assertFalse(result["gamma0_rows_complete"])

    def test_complete_rows_do_not_assert_ranks_or_eigenforms_complete(self):
        self.seed(25, [[25, ["a"]]])
        result = gen.gamma0_completeness("order", [self.row("25.1")])
        self.assertTrue(result["gamma0_rows_complete"])
        self.assertEqual(result["rank_pending_outside_phases"], 1)

    def test_corrupt_cache_is_unknown(self):
        for buckets in ([[2, ["a"]], [2, ["b"]]], [[2, ["a", "a"]]], [[50, ["a"]]]):
            self.seed(buckets=buckets)
            self.assertEqual(gen.gamma0_completeness("order", [])["cache_status"], "unknown")

    def test_prime_powers(self):
        expected = {2, 3, 4, 5, 7, 8, 9, 11, 13, 16, 17, 19, 23, 25, 27, 29, 31, 32, 37, 41, 43, 47, 49}
        self.assertEqual({n for n in range(50) if gen.is_prime_power_integer(n)}, expected)

    def test_render_includes_non_target_orders_and_unknown_coverage(self):
        self.seed()
        with patch.object(gen, "ORDERS", [("order", 1, "target", "-1, -1")]), \
                patch.object(gen, "DATA_ORDERS", self.cache / "orders"), \
                patch.object(gen, "TABLES", self.cache), \
                patch.object(gen, "all_rows_for_order", return_value=[]):
            gen.DATA_ORDERS.mkdir()
            (gen.DATA_ORDERS / "uncovered").touch()
            gen.write_gamma0_completeness({"order": [self.row("23.1")]})
        result = json.loads((self.cache / "gamma0-completeness.json").read_text())
        self.assertEqual([e["order"] for e in result["orders"]], ["order", "uncovered"])
        self.assertEqual(result["orders"][1]["cache_status"], "unknown")
        self.assertIn("| `uncovered` | no | unknown | ?", (self.cache / "gamma0-completeness.md").read_text())


if __name__ == "__main__":
    unittest.main()
