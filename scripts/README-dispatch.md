# dispatch.sh — operational reference

The Magma dispatcher daemon for the Clifford-Bianchi compute pipeline on
`aia-s27`. This file documents the operational workflows for deploying
code changes, configuring runtime behavior, and restarting the daemon
without losing in-flight work.

## What it does

`dispatch.sh` is a long-running bash daemon that:
1. Polls every ~30s (configurable via `POLL_INTERVAL`)
2. Reads pending work via per-tier `enum_pending_*` functions
3. Spawns Magma workers (`dispatch-*.mag`) up to `TARGET` concurrent slots
4. Reaps completed workers and records `[DONE]`/`[ERROR]`/`[SKIP]`/`[WAIT]` in `dispatch/history.log`
5. Hot-reloads `dispatch/dispatch.conf` periodically — but **only config values, not function bodies**

On `aia-s27`, the intended launcher is the transient user systemd unit
`hecke-dispatch`, started by `magma/scripts/start-dispatch-systemd.sh`.
Check liveness with `systemctl --user status hecke-dispatch`, `pgrep`, and
the heartbeat file. Tmux is a fallback launcher only.

## Current Gamma0 rank-discovery campaign

The July 2026 campaign is:

```text
positive abelianization rank
-> compute Gamma0 homological_rank (= cuspidal_rank)
-> pull-data-from-upf
-> update-symbol-tables
-> queue cbmf only for positive homological_rank rows
```

The `ranks-gamma0` pass must compute `homological_rank` on the stored
Gamma0/transversal fast path and must not write an inferred `manin_rank`.
It may compute `num_cusps`; it clears stale `manin_rank` with `None()`.
The later gold-standard Manin path writes `manin_rank` only after an
independently computed Manin rank agrees with
`homological_rank + num_cusps - 1`.

Stored Gamma0 `defining_element` values are expected to be canonical Smith
normal form representatives. Rank and CBMF consumers should fail loudly if a
stored record is not canonical, rather than silently loading by a different key.

Gamma0 label consistency is a hard precondition for the stored fast path.
`load_Gamma0_fp(SL2O, alpha)` derives `DATA/gamma0/<order>/<canonical-gamma0-label>`
from `get_label(O, smith_normal_form_canonical(alpha, O))`; if a prior relabel
only renamed files or only rewrote serialized labels, the loader can miss an
otherwise valid stored record and fall off the intended path. Before releasing
the Gamma0 rank queue, run `magma -b test-337-gamma0-label-consistency-cache.mag`
to check filename/serialized-field consistency. Run the stronger
`CHECK_SNF_CACHE=1 magma -b test-337-gamma0-label-consistency-cache.mag` audit
against authoritative `DATA/order_snfs` records; missing or undersized
`order_snfs` records must be fixed before releasing the queue.

### Validation expectations

Tests for dispatch and rank-discovery contracts live under `magma/test`.
Package-level rank/CBMF contract changes should have Magma-language coverage,
not only shell greps. The current no-DATA structural guard is:

```bash
cd magma/test
magma -b test-336-dispatch-fastpath-contract.mag
magma -b test-3vx5-manin-rank-guard.mag
```

Shell tests are still appropriate for Bash dispatcher behavior such as priority
queue caps and SL2 pre-checks. A Magma attach smoke only proves the package
parses; it is not behavioral coverage for rank discovery.

## Two-layer hot-reload model — the key gotcha

`dispatch.sh` has two distinct kinds of state:

1. **Config values** in `~/hecke/dispatch/dispatch.conf` — `TIER_*_MAX`, `TIER_*_MIN`, `MAX_ITEM_ERRORS`, `TARGET`, etc. These are read by `source $CONF` on every poll cycle, so changes take effect within ~30s.
2. **Function definitions** in `magma/scripts/dispatch.sh` itself — `fill_slots`, `spawn_worker`, `record_error_and_check_max`, etc. These are parsed by bash **once at process startup**. Editing dispatch.sh on disk and pushing to UPF does NOT update the running daemon.

So when a merged commit changes function behavior, the running daemon keeps using the OLD behavior until restart. Past examples:
- Phase 2 slot caps (#273), #278 reaper, #285 retry guard all sat dormant for ~1 day after merge until the daemon was restarted.

**Rule of thumb:** if your merge touches `dispatch.sh`, plan to restart the daemon. If your merge only touches `dispatch.conf` defaults (via `write_default_conf`), the hand-patched UPF conf takes effect on next reload.

## Post-merge deployment workflow

For any merge to `master` that touches `magma/scripts/dispatch.sh`:

```bash
# 1. Sync the code to UPF
ssh aia-s27 'cd ~/hecke && git fetch origin && git checkout master && git merge --ff-only origin/master'

# 2. If the merge added new TIER_*_MAX / TIER_*_MIN / MAX_ITEM_ERRORS vars,
#    hand-patch ~/hecke/dispatch/dispatch.conf with the prod values
#    (see #283 — `write_default_conf` only writes the template if dispatch.conf
#    does not exist).

# 3. Restart the daemon safely
ssh aia-s27 'bash ~/hecke/magma/scripts/restart-dispatch-safely.sh'
```

## restart-dispatch-safely.sh — why and how

Naive restart of the dispatcher process can kill or orphan work if the worker
processes are not detached correctly. Older tmux restarts used
`tmux kill-session -t dispatch`, which sent SIGHUP through the dispatcher's
shell; on 2026-06-11 this lost ~55 ranks-gamma0 workers, some at 24h+ elapsed.

`restart-dispatch-safely.sh` mitigates this by:
1. Touching `$DISPATCH_DIR/PAUSE` — dispatcher stops spawning new workers
2. Waiting for cbmf-gamma0 + cbmf-sub workers to drain (with a configurable timeout, default 4hr)
3. Stopping the `hecke-dispatch` systemd unit, or killing the tmux session only if systemd is unavailable
4. Verifying long-running ranks-gamma0 / ranks-subs workers are still alive
5. Relaunching `dispatch.sh` via `start-dispatch-systemd.sh`, or tmux only as fallback
6. Removing the PAUSE sentinel

The setsid-based spawn pattern is the load-bearing piece — without it, step 3 still kills every worker, and the wrapper is just a slower way to lose work.

### setsid-based worker spawn (#287)

`spawn_worker()` uses `setsid bash -c '...' &` instead of `( ... ) &`. This:
- Creates a new session (and process group) for the worker
- Decouples the worker from the dispatcher's process group
- Makes SIGHUP from tmux-kill-session NOT propagate

Verified by `magma/test/test-287-setsid-survival.sh`:
- Case A: child explicitly survives parent SIGTERM
- Case B: child's session ID differs from parent's

`setsid` is part of GNU coreutils on Linux. **Not available on macOS** — but the daemon only runs on UPF (Linux), so this is fine in practice.

### Configuration

```bash
DISPATCH_DIR=$HOME/hecke/dispatch    # default — usually fine
HECKE_ROOT=$HOME/hecke               # default
UNIT=hecke-dispatch                  # systemd unit name
TMUX_SESSION=dispatch                # fallback session name only
DRAIN_TIMEOUT_SEC=14400              # 4 hr — long enough for most cbmf workers
DRAIN_POLL_SEC=30                    # check inflight every 30s
DRY_RUN=0                            # set 1 to print plan without acting
```

DRY_RUN is recommended for first invocation after each restart-script change.

## OOM resilience and liveness monitoring (gt-3egd)

`dispatch.sh` on `aia-s27` should be launched by `systemd-run --user` as
`hecke-dispatch` with `OOMPolicy=continue` and `Restart=always`. Older tmux
launches lived inside `session.slice`; that cgroup had much less headroom than
the box's 1.7 TiB total RAM, so a large worker wave could silently kill the
entire tmux session with no log entry in `history.log`.

Three hardening layers are in place.

### Layer 1: Heartbeat file

`dispatch.sh` writes the current Unix epoch to `$DISPATCH_DIR/heartbeat` on every
main-loop iteration (~every 5s). This disambiguates "saturated and healthy" from
"OOM-killed and gone" — previously both looked identical from the outside.

The heartbeat file is at `~/hecke/dispatch/heartbeat` on aia-s27.

### Layer 2: Cron watchdog (`dispatch-watchdog.sh`)

`magma/scripts/dispatch-watchdog.sh` checks every 5 minutes:
1. Is a `dispatch.sh` process running (`pgrep`)?
2. Is the heartbeat file fresher than 5 minutes?

If the process is dead OR the heartbeat is stale, the watchdog kills any wedged PID
and restarts dispatch via `setsid nohup`. This is now a fallback safety net;
operator-initiated starts and restarts should use `start-dispatch-systemd.sh` /
`restart-dispatch-safely.sh` so the daemon is owned by `hecke-dispatch`.

**Install on aia-s27:**

```bash
crontab -e
# Add these two lines:
@reboot         cd /home/tdupuy/hecke && bash magma/scripts/dispatch-watchdog.sh
*/5 * * * *     cd /home/tdupuy/hecke && bash magma/scripts/dispatch-watchdog.sh
```

Watchdog restart log: `~/hecke/dispatch/watchdog.log`
Watchdog nohup output: `~/hecke/dispatch/dispatch-nohup.{out,err}`

**Verify installation:**

```bash
ssh aia-s27 'crontab -l | grep watchdog'
ssh aia-s27 'cat ~/hecke/dispatch/watchdog.log 2>/dev/null | tail -5'
```

### Layer 3: Tmux scrollback cap (fallback only)

If dispatch is launched through the tmux fallback, verbose worker output can
accumulate in the tmux scrollback buffer and hold gigabytes. Cap it to prevent
the buffer from contributing to `session.slice` RAM pressure:

```bash
# On aia-s27, add to ~/.tmux.conf:
echo 'set -g history-limit 5000' >> ~/.tmux.conf
# Reload if tmux is already running:
tmux source-file ~/.tmux.conf
```

### Note on systemd user units

`start-dispatch-systemd.sh` uses `systemd-run --user`, which does not require
sudo or `loginctl enable-linger`. The unit is tied to the user manager lifetime;
if the user manager is unavailable, `restart-dispatch-safely.sh` falls back to
tmux.

## Related operational docs

- **#283 doc note in dispatch.sh** — `write_default_conf` template vs running conf workflow (lines ~150 of dispatch.sh)
- **#278 detect_orphans_and_stuck** — warns on Magma processes outside the tracked inflight set
- **#285 MAX_ITEM_ERRORS** — per-item retry guard; sets `.skip` sentinel after N errors

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Items cycling with same ERROR every ~1.9 hr | #285 guard not in effect | Restart daemon (function body not loaded); verify `dispatch/error-counts/` exists after first ERROR post-restart |
| Tier monopoly (one tier saturates TARGET) | Phase 2 caps not in effect | Restart daemon (same root cause as above) |
| Orphan Magma processes | Daemon never had #278 reaper, or worker was started outside the daemon | Restart daemon to enable reaper; `pgrep -af 'magma.*dispatch-.*\.mag'` shows all candidates |
| `Runtime error: Undefined reference 'LoadElt'` etc. | Stale `.sig` files | `find ~/hecke/magma -name '*.sig' -delete` then re-run |
| dispatch.sh PAUSED with workers still inflight | PAUSE sentinel set | `rm $DISPATCH_DIR/PAUSE` or wait for `restart-dispatch-safely.sh` to finish |
| dispatch process running but heartbeat stale > 5 min | Daemon is wedged (no poll progress) | Watchdog auto-restarts; manually: `kill -9 $(pgrep -f 'bash.*dispatch.sh')` then let watchdog restart |
| dispatch died silently, no `history.log` entries | OOM kill or external SIGKILL | Watchdog auto-restarts via cron; check `dispatch/watchdog.log` for restart events |

## data-inventory.sh — local DATA coverage report (#242)

`dispatch.sh` and the make-scripts tell you what's *being computed* right now; `data-inventory.sh` tells you what's *already on disk*. The two are complementary — the `status-report` skill (Step 2b) glues them together into one report.

Invoke against the local `magma/DATA/` tree:

```bash
bash magma/scripts/data-inventory.sh           # plain-text tables
bash magma/scripts/data-inventory.sh --json    # JSON for downstream tools
DATA_DIR=/path/to/DATA bash magma/scripts/data-inventory.sh
```

Output sections:

| Section | Source dirs walked | Per-algebra columns |
|---|---|---|
| Orders / SL2 summary | `DATA/orders/`, `DATA/sl2/` | total · with-SL2 · coverage % · per-dimension breakdown |
| Subgroups by algebra | `DATA/subgroups/<algebra>.*/`, `DATA/cbmf_sub_eigenforms/<algebra>.*/` | orders · subs · rk% · hr>0 · max_idx · cbmf_s · cbmf% |
| Gamma0 by algebra | `DATA/gamma0/<algebra>.*/`, `DATA/cbmf_gamma0_eigenforms/<algebra>.*/` | orders · g0s · max_pdet · max_idx · rk% · hr>0 · cbmf_g · cbmf% |

Field positions read from each pipe-separated LMFDB textfile (see `magma/package-LMFDB.mag` for the canonical schemas):

- Subgroups (`LMFDBPSL2GrpCliffSub_ATTRS`, 24 fields): field 6 = `homological_rank`, field 7 = `index`
- Gamma0 (`LMFDBGrpSL2CliffGamma0_ATTRS`, 17 fields): field 6 = `homological_rank`, field 7 = `index`, field 9 = `level_norm`

A field value of `\N` (or empty) means "not yet computed" — those rows contribute to the denominator of `rk%` but not the numerator.

Notes on the metrics:
- `rk%` = files with `homological_rank` set / total files. Drives the dispatcher's ranks tiers.
- `hr>0` = files with `homological_rank > 0`. These are the symbols where eigenforms *can* exist mathematically.
- `cbmf%` = cbmf eigenform files / `hr>0`. **Can exceed 100%** because each hr>0 symbol can produce multiple eigenforms (one per Hecke-eigenspace orbit). Treat it as a saturation indicator, not a probability.
- Compatible with bash 3.2 (macOS system bash) and later. Exits 0 even when DATA is missing or empty (absence is itself signal).

## File layout

```
magma/scripts/
├── dispatch.sh                      # the daemon
├── dispatch-watchdog.sh             # cron liveness watchdog (gt-3egd)
├── restart-dispatch-safely.sh       # safe-restart wrapper (#287)
├── data-inventory.sh                # local DATA coverage report (#242)
└── README-dispatch.md               # this file

magma/make/dispatch/                 # dispatcher-spawned Magma scripts
├── dispatch-cbmf.mag
├── dispatch-ranks.mag
├── dispatch-gamma0.mag
├── dispatch-subs.mag
├── dispatch-sl2.mag
└── dispatch-orders.mag

~/hecke/dispatch/                    # runtime state (on aia-s27)
├── dispatch.conf                    # hot-reloaded config (operator-managed)
├── inflight.txt                     # pid|tier|step|order|item|epoch lines
├── history.log                      # [START]/[DONE]/[ERROR]/[SKIP]/[WARN]
├── heartbeat                        # Unix epoch written every ~5s (gt-3egd)
├── watchdog.log                     # restart events from dispatch-watchdog.sh
├── dispatch-nohup.{out,err}         # watchdog-launched daemon stdout/stderr
├── locks/<step>/<order>/<item>/     # mutex per inflight item
├── error-counts/<step>/<order>/<item>{,.skip}   # #285 per-item retry state
├── logs/worker-<pid>.{out,err}      # worker stdio (#0 stderr split — Phase 0)
└── PAUSE                            # sentinel: if exists, stop spawning
```
