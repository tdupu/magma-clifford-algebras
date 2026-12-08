"""Exercise real cached-candidate consumers without starting a dispatcher."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
HARNESS = r'''
source "$1"
FIXTURE="$2"
PP_PDET_MAX_D3="$3"
COMP_PDET_MAX_D3="$3"
enum_orders_for_dim() { printf '%s\n' first second; }
refresh_gamma0_pp_candidates() { return 0; }
refresh_gamma0_comp_candidates() { return 0; }
enum_cache_path() { printf '%s/%s/%s\n' "$FIXTURE" "$1" "$2"; }
item_inflight() { [[ "$3" == live ]]; }
gamma0_pp_done() { [[ "$2" == *.done || "$2" == ready.* ]]; }
gamma0_comp_done() { [[ "$2" == *.done ]]; }
enum_pending_gamma0_pp 3
enum_pending_gamma0_comp 3
'''


class CandidateBounds(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="hecke-enum-test-")
        self.addCleanup(self.tmp.cleanup)
        for step in ("gamma0-pp", "gamma0-comp"):
            (Path(self.tmp.name) / step).mkdir()
            for order in ("first", "second"):
                (Path(self.tmp.name) / step / order).write_text("")

    def cache(self, step, order, lines):
        (Path(self.tmp.name) / step / order).write_text("\n".join(lines) + "\n")

    def emitted(self, bound=25):
        result = subprocess.run(
            ["bash", "-c", HARNESS, "test", str(ROOT / "scripts/dispatch.sh"),
             self.tmp.name, str(bound)], text=True, capture_output=True, check=True,
        )
        return result.stdout.splitlines()

    def test_inclusive_bound_and_warm_cache_reconfiguration(self):
        self.cache("gamma0-pp", "first", [
            "# PROGRESS stored pdet_max=49", "pp23\tfirst.23.1",
            "pp25\tfirst.25.1", "pp27\tfirst.27.1"])
        self.cache("gamma0-comp", "first", ["comp24\tfirst.24.1", "comp26\tfirst.26.1"])
        self.assertEqual(self.emitted(), ["first\tpp23", "first\tpp25", "first\tcomp24"])
        self.assertEqual(self.emitted(24), ["first\tpp23", "first\tcomp24"])
        self.assertEqual(self.emitted(49), ["first\tpp23", "first\tpp25", "first\tpp27",
                                           "first\tcomp24", "first\tcomp26"])

    def test_later_orders_are_not_hidden_by_first_order_overflow(self):
        self.cache("gamma0-pp", "first", ["large\tfirst.49.1"])
        self.cache("gamma0-pp", "second", ["small\tsecond.5.1"])
        self.cache("gamma0-comp", "first", ["large\tfirst.26.1"])
        self.cache("gamma0-comp", "second", ["small\tsecond.6.1"])
        self.assertEqual(self.emitted(), ["second\tsmall", "second\tsmall"])

    def test_done_live_prerequisites_and_malformed_labels(self):
        for step in ("gamma0-pp", "gamma0-comp"):
            self.cache(step, "first", ["live\tfirst.5.1", "done\tfirst.5.done",
                                       "bad\tmalformed", "zero\tfirst.0.1"])
        self.cache("gamma0-comp", "second", [
            "blocked\tsecond.6.1\tready.2.1\tmissing.3.1",
            "ready\tsecond.6.2\tready.2.1\tready.3.1",
            "legacy\tsecond.10.1"])
        self.assertEqual(self.emitted(), ["second\tready", "second\tlegacy"])


if __name__ == "__main__":
    unittest.main()
