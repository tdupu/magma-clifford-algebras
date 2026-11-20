#!/usr/bin/env python3
import os
import psycopg2


def get_connection(**overrides):
    params = dict(
        host=os.getenv("PGHOST", "localhost"),
        port=int(os.getenv("PGPORT", 5432)),
        dbname=os.getenv("PGDATABASE", "clifford_bianchi_local"),
        user=os.getenv("PGUSER", os.getenv("USER", "")),
        password=os.getenv("PGPASSWORD", ""),
    )
    params.update(overrides)
    return psycopg2.connect(**params)
