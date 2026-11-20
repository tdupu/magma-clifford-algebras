#!/usr/bin/env bash
# upf-status — ground-truth probe of the UPF (aia-s27) compute layer.
#
# Reads the LIVE machine, NOT beads. This is the reconciler's source of truth
# for the bead-compute-closed-loop (Phase 0). INVARIANT: beads that claim UPF
# state (running / idle / dead / a job in-flight) must be validated against
# THIS probe — never the reverse. A bead is a projection of reality reconciled
# to it; nothing is "done" until the dispatch layer confirms data was produced.
#
# Usage: bash upf-status.sh            # human-readable
#        bash upf-status.sh --raw      # no framing, for a reconciler to parse
#
# Requires: `aia-s27` host alias in ~/.ssh/config (ProxyJump via aia-bastion)
# and, for the dispatch tiers, data-generation.conf in this directory.
set -uo pipefail

if [ ! -f "$(dirname "$0")/data-generation.conf" ]; then
  echo "I'm sorry, I can't do that: data-generation.conf is missing in $(dirname "$0")." >&2
  echo "Run the setup step (copy from ~/repos/hecke/magma/scripts/) or /configure-database." >&2
  exit 3
fi

ssh -o ConnectTimeout=30 -o BatchMode=yes aia-s27 '
  echo "probe_time=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "uptime=$(uptime | sed "s/^ *//")"
  if pgrep -f "dispatch.sh" >/dev/null 2>&1; then
    echo "dispatcher=RUNNING pid=$(pgrep -f dispatch.sh | head -1)"
  else
    echo "dispatcher=DOWN"
  fi
  echo "magma_procs=$(pgrep -c -f magma 2>/dev/null || echo 0)"
  echo "--- magma sample ---"; pgrep -af magma 2>/dev/null | grep -v grep | head -4
  echo "--- tmux ---"; tmux ls 2>/dev/null || echo "  none"
  echo "--- inflight (best-effort) ---"
  for f in ~/hecke/dispatch/inflight.txt ~/hecke/magma/scripts/dispatch/inflight.txt ~/hecke/inflight.txt; do
    [ -f "$f" ] && { echo "found: $f"; sed -n "1,20p" "$f"; break; }
  done
' 2>&1 || { echo "upf-status: SSH to aia-s27 FAILED (network/auth) — reachability itself is ground truth" >&2; exit 1; }
