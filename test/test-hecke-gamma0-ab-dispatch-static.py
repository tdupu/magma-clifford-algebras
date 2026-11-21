#!/usr/bin/env python3
"""Static contract checks for the hecke-gamma0-ab dispatch route."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(rel):
    return (ROOT / rel).read_text()


def main():
    worker = read("make/dispatch/dispatch-hecke-gamma0-ab.mag")
    dispatch = read("scripts/dispatch.sh")
    dispatch_add = read("scripts/dispatch-add.sh")
    start_dispatch = read("scripts/start-dispatch-systemd.sh")
    restart_dispatch = read("scripts/restart-dispatch-safely.sh")
    lmfdb = read("package-LMFDB.mag")
    tables = read("scripts/gen-tables.py")

    assert "CreateLMFDBGamma0HeckePacket" in worker
    assert "WriteLMFDBGamma0HeckePacket" in worker
    assert "CreateLMFDBCBMFGamma0Eigenform" not in worker
    assert "WriteLMFDBCBMFGamma0Eigenform" not in worker

    assert "HeckeOperatorGamma0FastStoredDelta" in lmfdb
    assert "LMFDBGamma0HeckePacket" in lmfdb
    assert "eigenpackets" in lmfdb
    assert '"dimension"' in lmfdb

    assert "hecke-gamma0-ab) script=" in dispatch
    assert "hecke_gamma0_ab_done" in dispatch
    assert "handle_hecke_gamma0_ab" in dispatch_add
    assert "KillMode=process" in start_dispatch
    assert "ensure_systemd_killmode_process" in restart_dispatch
    assert "priority-hecke-gamma0-ab" in tables

    print("test-hecke-gamma0-ab-dispatch-static.py: OK")


if __name__ == "__main__":
    main()
