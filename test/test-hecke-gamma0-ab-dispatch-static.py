#!/usr/bin/env python3
"""Static contract checks for the hecke-gamma0-ab dispatch route."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def read(rel):
    return (ROOT / rel).read_text()


def main():
    worker = read("magma/make/dispatch/dispatch-hecke-gamma0-ab.mag")
    dispatch = read("magma/scripts/dispatch.sh")
    dispatch_add = read("magma/scripts/dispatch-add.sh")
    start_dispatch = read("magma/scripts/start-dispatch-systemd.sh")
    restart_dispatch = read("magma/scripts/restart-dispatch-safely.sh")
    lmfdb = read("magma/package-LMFDB.mag")
    tables = read("magma/scripts/gen-tables.py")

    assert "create_lmfdb_gamma0_hecke_packet" in worker
    assert "write_lmfdb_gamma0_hecke_packet" in worker
    assert "create_lmfdb_cbmf_gamma0_eigenform" not in worker
    assert "write_lmfdb_cbmf_gamma0_eigenform" not in worker

    assert "hecke_operator_gamma0_fast_stored_delta" in lmfdb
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
