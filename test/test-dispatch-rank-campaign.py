"""Test optional rank manifests and failure holds without launching workers."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
HARNESS = r'''
source "$1"
DISPATCH_DIR="$2"
DATA_DIR="$2/DATA"
RANKS_GAMMA0_TARGETS_FILE="$2/targets"
RANKS_GAMMA0_HOLD_ON_FAILURE=true
RANKS_PDET_MAX_D3=34
enum_orders_for_dim() { echo order; }
enum_gamma0_labels() { printf '%s\n' order.23.1 order.24.1 order.25.1 order.34.2 order.35.1; }
item_inflight() { [[ "$3" == order.24.1 ]]; }
log_warn() { :; }
eval "$3"
'''


class RankCampaign(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='hecke-rank-campaign-')
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        (self.root / 'targets').write_text('order.23.1\norder.24.1\norder.34.2\norder.35.1\n')
        (self.root / 'DATA/gamma0/order').mkdir(parents=True)

    def run_shell(self, command):
        return subprocess.run(
            ['bash', '-c', HARNESS, 'test', str(ROOT / 'scripts/dispatch.sh'),
             str(self.root), command], text=True, capture_output=True, check=True,
        ).stdout.splitlines()

    def test_manifest_live_and_bound_filters(self):
        self.assertEqual(self.run_shell('enum_pending_ranks_gamma0 3'),
                         ['order\torder.23.1', 'order\torder.34.2'])

    def test_missing_manifest_fails_closed(self):
        (self.root / 'targets').unlink()
        self.assertEqual(self.run_shell('enum_pending_ranks_gamma0 3'), [])

    def test_no_manifest_preserves_default(self):
        self.assertEqual(self.run_shell('unset RANKS_GAMMA0_TARGETS_FILE; rank_campaign_allows any && echo yes'), ['yes'])

    def test_failure_statuses_hold_lane(self):
        for status in ['ERROR', 'WAIT', 'REAP', 'SILENT_EXIT', 'DONE', 'SKIP']:
            with self.subTest(status=status):
                self.assertEqual(self.run_shell(
                    f'hold_rank_campaign ranks-gamma0 order order.23.1 {status}; '
                    'enum_pending_ranks_gamma0 3'), [])
                self.assertIn(f'status={status}', (self.root / 'ranks-gamma0.hold').read_text())

    def test_success_requires_written_rank(self):
        (self.root / 'DATA/gamma0/order/order.23.1').write_text('[]|x|x|x|x|0|100\n')
        self.assertEqual(self.run_shell(
            'hold_rank_campaign ranks-gamma0 order order.23.1 DONE; enum_pending_ranks_gamma0 3'),
            ['order\torder.34.2'])
        self.assertFalse((self.root / 'ranks-gamma0.hold').exists())

    def test_other_steps_and_disabled_guard_do_not_hold(self):
        self.run_shell('hold_rank_campaign gamma0-pp order order.23.1 ERROR; '
                       'RANKS_GAMMA0_HOLD_ON_FAILURE=false; '
                       'hold_rank_campaign ranks-gamma0 order order.23.1 ERROR')
        self.assertFalse((self.root / 'ranks-gamma0.hold').exists())

    def test_spawn_gate_blocks_without_launch(self):
        self.assertEqual(self.run_shell('spawn_worker 8 ranks-gamma0 order order.25.1 || echo blocked'), ['blocked'])
        (self.root / 'ranks-gamma0.hold').write_text('prior failure\n')
        self.assertEqual(self.run_shell('spawn_worker 8 ranks-gamma0 order order.23.1 || echo blocked'), ['blocked'])

    def test_reaper_holds_on_done_without_a_rank(self):
        (self.root / 'logs').mkdir()
        (self.root / 'logs/worker-999999999.out').write_text(
            'DISPATCH: DONE reason=written item=order.23.1\n')
        (self.root / 'inflight.txt').write_text(
            '999999999|8|ranks-gamma0|order|order.23.1|1\n')
        self.run_shell('INFLIGHT="$DISPATCH_DIR/inflight.txt"; '
                       'STUCK_TIERS_DIR="$DISPATCH_DIR/stuck"; '
                       'log_done() { :; }; lock_release() { :; }; reap_workers')
        self.assertTrue((self.root / 'ranks-gamma0.hold').exists())
        self.assertEqual((self.root / 'inflight.txt').read_text(), '')


if __name__ == '__main__':
    unittest.main()
