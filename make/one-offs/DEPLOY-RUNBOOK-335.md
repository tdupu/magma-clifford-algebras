# hecke#335 cleaning — server deploy runbook (READY FOR REVIEW, pending Taylor go/no-go)

**Status:** Deploy-prep complete 2026-07-07. NO DATA writeback, NO server mutation.
This runbook is the "prepare to deploy" deliverable. Production script
`make-repair-gamma0-generators.mag` has been upgraded with backup gate + dimension
split + DRY_RUN mode. All Steps (A–H) are GATED on explicit Taylor go/no-go and
require a backup before writeback.

## What the cleaning does

Fixes the `Generators(GrpFP)` set-hash-order bug in stored Gamma0 records: the
`matrix_generators`/`fp_generators` lists were serialized in set-hash order while
`relations` use `G.i` index order, so generators don't satisfy relations.

## Routing (per Taylor 2026-07-07)

For each corrupt record, the sweep takes ONE route:

| condition | route | action | cost |
|---|---|---|---|
| certifies clean | ALREADY_CLEAN | skip | ~0 |
| solver finds permutation | REORDER | reorder both gen lists in place (no recompute) | ~fast |
| solver fails & dim 2 (imaginary-quadratic) | RECOMPUTE_IQ | `Gamma0_fp(SL2O, D : redo:=true)` → rewrite | secs–~30 min |
| solver fails & dim ≥ 3 (quaternionic) | DEFER_QUATERNIONIC | quarantine; DO NOT recompute inline | up to ~9 days if forced |

**Hard rule:** never inline-recompute a quaternionic (3.x) record during the
sweep — those recomputes take up to ~9 days. Defer/quarantine them and handle
separately, out of band.

## Disposition inputs (to be filled from read-only disposition runs)

After the disposition sweep completes, extract these from disposition logs:
- **REORDER labels:** grep "|REORDER$" logs/disposition-results.log
- **RECOMPUTE_IQ labels:** grep "|RECOMPUTE_IQ$" logs/disposition-results.log  (dim-2; cheap recompute)
- **DEFER_QUATERNIONIC labels:** grep "|DEFER_QUATERNIONIC$" logs/disposition-results.log  (dim-3; quarantine)
- **EXCEPTION/killed labels:** grep "|EXCEPTION\|KILLED" logs/disposition-results.log (route by dim as above)

The read-only disposition sweep (`run-disposition.sh` + `diag-disposition-one.mag`)
produces these lists WITHOUT touching DATA/gamma0. Run Phase A disposition to completion,
then proceed to the deploy sequence below.

## Pre-flight safety gates (ALL must hold before writeback)

1. **Explicit Taylor go/no-go** recorded (blocking: no automated deploy).
2. **DRY_RUN disposition complete.** Run Step C (DRY_RUN) first to inspect route
   counts. Confirm the split looks correct (no surprise exceptions).
3. **Backup exists and confirmed.** DATA/gamma0 is gitignored (~2.3 GB, not in git).
   The ONLY recovery path is the snapshot created in Step B.
   - Server: tar.gz snapshot of `magma/DATA/gamma0/`
   - Local: pulled via pull-data-from-upf skill
   Do NOT rely on re-pulling from UPF for recovery — UPF is the corrupt source
   being fixed.
4. **Server workers paused** (Step A).
   - Dispatcher paused via `.dispatch-paused` sentinel.
   - No active `ranks-gamma0` workers mid-sweep.
   - The sweep's inflight-skip set covers live rewrites; patchlist redoes them.
5. **Backup gate in sweep** — the script refuses writeback unless
   `I_HAVE_A_BACKUP=1` is set. This is the executable safety check.
6. **Quaternionic defer list identified.** Step D output will show
   defer-quaternionic-list.txt with dim≥3 labels. Confirm NO 3.x recompute
   happens during the sweep (only listing).

## Deploy sequence (he-66vr, GATED on Taylor go/no-go + backup)

### Step A: Server workflow control
```bash
# a1. Stop server workers to avoid races during sweep.
# On the server (aia-s27), pause dispatcher:
ssh aia-s27 'cd ~/hecke && touch .dispatch-paused'

# a2. Verify no active ranks-gamma0 workers are mid-rewrite.
ssh aia-s27 'pgrep -f "ranks-gamma0" || echo "no active ranks-gamma0"'
```

### Step B: Backup (MANDATORY before writeback)
```bash
# b1. Server-side backup of DATA/gamma0 (the corrupt source being fixed).
# Run on server:
ssh aia-s27 'cd ~/hecke && \
  BACKUP_DATE=$(date +%Y-%m-%d_%H%M%S) && \
  mkdir -p ~/gamma0-backup && \
  tar czf ~/gamma0-backup/gamma0-${BACKUP_DATE}.tar.gz magma/DATA/gamma0/ && \
  echo "Backup saved to ~/gamma0-backup/gamma0-${BACKUP_DATE}.tar.gz"'

# b2. Local backup (pull DATA/gamma0 from UPF to local machine):
# Use skill: pull-data-from-upf
# (This creates a local snapshot at ~/hecke/magma/DATA/gamma0/ if not already present)
# Confirm local backup exists:
ls -lh ~/repos/hecke/magma/DATA/gamma0/ | head -3
```

### Step C: DRY_RUN (pre-check disposition without writing)
```bash
# c1. On the server, run DRY_RUN to classify items and generate the disposition lists.
#     IMPORTANT: carry the SAME flags as the real Step D sweep so the route counts
#     match what Step D will actually do (fallback mode + ng threshold). DRY_RUN does
#     NOT need a backup (it writes nothing). DRY_RUN_TIMEB caps the read-only solver
#     per record (default 120s); raise it to reduce RECOMPUTE_IQ over-counting on
#     slow-but-solvable records, lower it to finish faster.
ssh aia-s27 'cd ~/hecke/magma/make/one-offs && \
  DRY_RUN=1 ALLOW_RECOMPUTE_FALLBACK=1 DRY_RUN_TIMEB=120 \
  magma make-repair-gamma0-generators.mag \
    >& logs/dry-run-$(date +%Y-%m-%d_%H%M%S).log && \
  echo "=== DRY_RUN complete ===" && \
  grep -c "route=REORDER"            logs/make-repair-gamma0-generators.log && \
  grep -c "route=RECOMPUTE_IQ"       logs/make-repair-gamma0-generators.log && \
  grep -c "route=DEFER_QUATERNIONIC" logs/make-repair-gamma0-generators.log && \
  tail -30 logs/make-repair-gamma0-generators.log'

# c2. Extract route counts from DRY_RUN output:
#     Count ALREADY_CLEAN, REORDER, RECOMPUTE_IQ, DEFER_QUATERNIONIC in the final log.
# Inspect routes:
ssh aia-s27 'cd ~/hecke/magma/make/one-offs && \
  echo "=== Route summary from DRY_RUN ===" && \
  grep "SUMMARY" logs/make-repair-gamma0-generators.log | tail -1'
```

### Step D: REAL SWEEP (writeback enabled via backup gate)
```bash
# d1. Run the real sweep with ALLOW_RECOMPUTE_FALLBACK=1 and backup confirmation.
#     The backup gate will ABORT if backup is not present.
#     MAX_NG_FOR_SOLVER=20 is the production default (tuned in he-66vr).
ssh aia-s27 'cd ~/hecke/magma/make/one-offs && \
  I_HAVE_A_BACKUP=1 \
  ALLOW_RECOMPUTE_FALLBACK=1 \
  magma make-repair-gamma0-generators.mag \
    >& logs/real-sweep-$(date +%Y-%m-%d_%H%M%S).log && \
  echo "=== REAL SWEEP complete ===" && \
  tail -30 logs/make-repair-gamma0-generators.log'

# d2. Inspect results:
ssh aia-s27 'cd ~/hecke/magma/make/one-offs && \
  echo "=== FINAL SUMMARY ===" && \
  grep "SUMMARY" logs/make-repair-gamma0-generators.log | tail -1 && \
  echo "=== RECOMPUTE_IQ_LIST ===" && \
  wc -l logs/recompute-iq-list.txt 2>/dev/null && \
  echo "=== DEFER_QUATERNIONIC_LIST ===" && \
  wc -l logs/defer-quaternionic-list.txt 2>/dev/null'

# d3. Retrieve the lists for out-of-band processing:
scp aia-s27:~/hecke/magma/make/one-offs/logs/recompute-iq-list.txt ~/tmp/
scp aia-s27:~/hecke/magma/make/one-offs/logs/defer-quaternionic-list.txt ~/tmp/
```

### Step E: Verification spot-check (≥10 random records)
```bash
# e1. Run a spot-check certify on ≥10 items from the swept set.
#     Example: pick 10 items at random from the processed set and verify they
#     are now clean. Use certify_gamma0_stored_matrix_presentation on the server.
ssh aia-s27 'cd ~/hecke/magma/make/one-offs && \
  magma -b <<'EOF'
Z := Integers(); Q := Rationals();
AttachSpec("../../hecke.spec");
SetLMFDBRootFolder("../../");
// Spot-check: verify a few swept items certify cleanly.
// Example labels from the 2.1.m4 order (Gaussian):
test_items := [
  <"2.1.m4.1.2.1.1.2.1.1", "2.1.m4.1.2.1.1.2.1.1.10.1">,
  <"2.1.m4.1.2.1.1.2.1.1", "2.1.m4.1.2.1.1.2.1.1.12.1">
];
for pair in test_items do
  SL2O := clifford_bianchi_group(pair[1]);
  ok, np, nf := certify_gamma0_stored_matrix_presentation(SL2O, pair[2] : verbose := false);
  printf "VERIFY %o: %o (%o/%o)\n", pair[2], ok, np, np + nf;
  if not ok then
    printf "  ERROR: certify failed after sweep!\n";
  end if;
end for;
EOF
'
```

### Step F: Out-of-band recompute scheduling
```bash
# f1. RECOMPUTE_IQ list (dim=2, cheap recompute, secs to ~30 min per item).
#     These can be run in-band on a single machine or parallelized.
#     Example script to recompute one item:
#       ITEM_LABEL=<label>
#       ORDER_LABEL=2.1.m4...  # extract order from item label
#       magma -b <<'EOF'
#       Z := Integers(); Q := Rationals();
#       AttachSpec("../../hecke.spec");
#       SetLMFDBRootFolder("../../");
#       SL2O := clifford_bianchi_group(ORDER_LABEL);
#       Gamma0_fp(SL2O, ITEM_LABEL : redo := true);
#       EOF

# f2. DEFER_QUATERNIONIC list (dim>=3, up to ~9 days per item).
#     DO NOT run these inline during the sweep. Schedule for separate
#     cluster job or dedicated night runs. Flag these for manual scheduling.
#     Store the list: ~/hecke/magma/make/one-offs/logs/defer-quaternionic-list.txt

# To run one deferred quaternionic item (separately, after Phase C is clear):
#       ITEM_LABEL=<label>
#       ORDER_LABEL=3.1_1.m...  # extract order from item label
#       magma -b <<'EOF'
#       Z := Integers(); Q := Rationals();
#       AttachSpec("../../hecke.spec");
#       SetLMFDBRootFolder("../../");
#       SL2O := clifford_bianchi_group(ORDER_LABEL);
#       Gamma0_fp(SL2O, ITEM_LABEL : redo := true);
#       EOF
```

### Step G: Push cleaned DATA back to UPF
```bash
# g1. After sweep and verification, push the cleaned DATA/gamma0 to UPF.
#     Use skill: push-to-upf with explicit fetch+checkout+merge (per memory guidance).
#     This syncs the cleaned records back to the source of truth.

# On server:
ssh aia-s27 'cd ~/hecke && git status'
ssh aia-s27 'cd ~/hecke && git add -A && git commit -m "fix(#335): repair gamma0 generators order via permutation solver (he-66vr)"'
ssh aia-s27 'cd ~/hecke && git fetch origin && git checkout master && git merge - && git push origin master'
```

### Step H: Resume server workers
```bash
# h1. Re-enable dispatcher after cleanup:
ssh aia-s27 'rm -f ~/hecke/.dispatch-paused'

# h2. Run make-repair-gamma0-generators-patchlist.mag to redo any inflight-skipped entries:
# (This is a separate script that reprocesses items that were in-flight during the sweep.)
ssh aia-s27 'cd ~/hecke/magma/make/one-offs && \
  I_HAVE_A_BACKUP=1 magma make-repair-gamma0-generators-patchlist.mag'
```

## Production-script changes COMPLETED

`make-repair-gamma0-generators.mag` has been upgraded (2026-07-07) with:
1. ✅ Dimension split: solver-fails now route to `recompute_iq_list` (dim=2) or
   `defer_quaternionic_list` (dim≥3). Separate log files written.
2. ✅ Backup gate: writeback refuses to proceed unless `I_HAVE_A_BACKUP=1` or
   `BACKUP_DIR=<path-to-backup>` is set and valid. DRY_RUN mode bypasses the gate.
3. ✅ DRY_RUN mode: `DRY_RUN=1` classifies items without writing repairs
   (diagnostic-only pass for verifying disposition before real writeback).
4. ✅ No inline recompute of dim≥3: defer-quaternionic items are only listed;
   recompute is out-of-band and manual.

## Rollback

Restore `DATA/gamma0/` from the step-b backup snapshot. (No git history for DATA —
the snapshot is the sole rollback artifact.) The backup is the ONLY recovery path.

```bash
# Restore from server-side backup (on aia-s27):
ssh aia-s27 'cd ~/hecke && \
  rm -rf magma/DATA/gamma0 && \
  tar xzf ~/gamma0-backup/gamma0-<BACKUP_DATE>.tar.gz && \
  echo "Restored from backup"'

# Alternatively, restore from local backup:
# Copy the backup from ~/repos/hecke/magma/DATA/gamma0/ to the server.

# After restore, resume servers:
ssh aia-s27 'rm -f ~/hecke/.dispatch-paused'
```
