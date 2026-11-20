"""
Pytest suite for the Clifford-Bianchi database pipeline.

Tests run against a throw-away PostgreSQL database (clifford_bianchi_test) and
use synthetic pipe-delimited data, so no Magma installation or DATA/ files are
required for the unit tests.

Tests are designed to run in order: schema → load → ledger → promote → idempotency.
Integration tests (marked with @pytest.mark.integration) require --data-dir.

Run:
    pytest test_db_pipeline.py -v
    pytest test_db_pipeline.py -v -m integration --data-dir /path/to/hecke/magma/DATA
"""

import os
import pathlib

import psycopg2
import pytest

import db_config
import db_load
import db_migrate

HERE = pathlib.Path(__file__).parent
TEST_DB = "clifford_bianchi_test"

# ── LMFDB-format labels used in synthetic data ────────────────────────────────
_ORDER_LABEL = "2.m1.m4.4.4.1.16.4.1.1"
_GAMMA0_LABEL = "2.m1.m4.4.4.1.16.4.1.1.2.3"
_SUB_LABEL = "2.m1.m4.4.4.1.16.4.1.1.6.A"


# ── Session fixture: throw-away test database ─────────────────────────────────

@pytest.fixture(scope="session")
def test_db():
    """Create clifford_bianchi_test, apply schemas, yield connection, drop on teardown."""
    orig = os.environ.get("PGDATABASE")
    os.environ["PGDATABASE"] = TEST_DB

    def _admin():
        conn = psycopg2.connect(
            dbname="postgres",
            host=os.environ.get("PGHOST", "localhost"),
            port=int(os.environ.get("PGPORT", 5432)),
            user=os.environ.get("PGUSER", os.environ.get("USER", "")),
            password=os.environ.get("PGPASSWORD", ""),
        )
        conn.autocommit = True
        return conn

    admin = _admin()
    with admin.cursor() as cur:
        cur.execute(f"DROP DATABASE IF EXISTS {TEST_DB}")
        cur.execute(f"CREATE DATABASE {TEST_DB}")
    admin.close()

    conn = db_config.get_connection()
    for sql_file in ["db_schema_staging.sql", "db_schema_lmfdb.sql"]:
        sql = (HERE / sql_file).read_text()
        with conn.cursor() as cur:
            cur.execute(sql)
        conn.commit()

    yield conn

    conn.close()
    if orig is None:
        os.environ.pop("PGDATABASE", None)
    else:
        os.environ["PGDATABASE"] = orig

    admin = _admin()
    with admin.cursor() as cur:
        cur.execute(f"DROP DATABASE IF EXISTS {TEST_DB}")
    admin.close()


# ── Synthetic data helpers ────────────────────────────────────────────────────
# jsonb fields use outer double-quotes to simulate SaveJsonb double-encoding.
# _preprocess_field in db_load.py must strip one layer — that's what we're testing.

def _write_orders(tmp_path):
    d = tmp_path / "orders"
    d.mkdir(parents=True, exist_ok=True)
    # ORDERS_ATTRS order (alphabetical): basis, clifford_algebra, dimension, discriminant,
    #   is_maximal, is_norm_euclidean, is_star_invariant, label, timing
    (d / "2.1").write_text(
        f'"[[1,0,0,0]]"|"[[1,0],[1]]"|4|-64|t|t|t|{_ORDER_LABEL}|0.5\n'
    )
    return d


def _write_sl2(tmp_path):
    d = tmp_path / "sl2"
    d.mkdir(parents=True, exist_ok=True)
    # SL2_ATTRS order: label, matrix_generators, matrix_to_fpgroup, order, relations, timing
    (d / "2.1").write_text(
        f'{_ORDER_LABEL}|"[[[1,0],[0,1]]]"|"[]"|{_ORDER_LABEL}|"[]"|1.2\n'
    )
    return d


def _write_gamma0(tmp_path):
    d = tmp_path / "gamma0" / _ORDER_LABEL
    d.mkdir(parents=True, exist_ok=True)
    # GAMMA0_ATTRS order: abelianization, defining_element, defining_element_label,
    #   fp_coset_representatives, fp_generators, index, label, level_norm,
    #   matrix_coset_representatives, matrix_generators, order, rank, relations, timing
    (d / _GAMMA0_LABEL).write_text(
        f'"[2]"|"[[[1,0],[0,1]]]"|2.3|"[[1]]"|"[[1,2]]"|6|{_GAMMA0_LABEL}'
        f'|4|"[[[1,0],[0,1]]]"|"[[[1,0],[0,1]]]"|{_ORDER_LABEL}|1|"[[1,2,-1]]"|5.2\n'
    )
    return tmp_path / "gamma0"


def _write_subgroups(tmp_path):
    d = tmp_path / "subgroups" / _ORDER_LABEL
    d.mkdir(parents=True, exist_ok=True)
    # SUBGROUPS_ATTRS order (alphabetical, 22 fields):
    #   abelian_rank, coset_table, cusp_representatives, generators_fp, generators_matrix,
    #   homological_rank, index, known_conjugate_intersection, known_gamma0_level,
    #   known_level_pdet, label, low_index_number, manin_rank, num_cusps, order,
    #   prelabel, provisional_ordinals, relations, right_transversal_fp,
    #   right_transversal_matrix, timing, torsion
    (d / "sub.txt").write_text(
        f'1|L|"[[1,0]]"|"[[1,0]]"|"[[[1,0],[0,1]]]"|1|6|\\N|\\N|\\N|{_SUB_LABEL}'
        f'|1|3|2|{_ORDER_LABEL}|L|"[1]"|"[[1,2,-1]]"|"[[1]]"|"[[[1,0],[0,1]]]"|6.0|"[]"\n'
    )
    return tmp_path / "subgroups"


# ── Unit tests ────────────────────────────────────────────────────────────────

def test_schema_exists(test_db):
    with test_db.cursor() as cur:
        cur.execute("SELECT schema_name FROM information_schema.schemata")
        schemas = {row[0] for row in cur.fetchall()}
    assert {"staging", "migration", "lmfdb"} <= schemas

    with test_db.cursor() as cur:
        cur.execute("""
            SELECT table_schema || '.' || table_name
            FROM information_schema.tables
            WHERE table_schema IN ('staging', 'migration', 'lmfdb')
        """)
        tables = {row[0] for row in cur.fetchall()}
    expected = {
        "staging.orders_src", "staging.sl2_src", "staging.gamma0_src",
        "staging.subgroups_local", "staging.subgroups_upf",
        "migration.ledger",
        "lmfdb.clifford_orders", "lmfdb.clifford_sl2",
        "lmfdb.clifford_gamma0", "lmfdb.clifford_subgroups",
    }
    assert expected <= tables


def test_load_orders(test_db, tmp_path):
    orders_dir = _write_orders(tmp_path)
    db_load.load_orders_file(test_db, str(orders_dir / "2.1"))

    with test_db.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM staging.orders_src")
        assert cur.fetchone()[0] == 1

        # Key check: SaveJsonb double-quoting fix — basis must be a jsonb array, not string
        cur.execute("SELECT jsonb_typeof(basis) FROM staging.orders_src")
        assert cur.fetchone()[0] == "array", \
            "basis stored as jsonb string — _preprocess_field double-quoting fix failed"


def test_load_sl2(test_db, tmp_path):
    sl2_dir = _write_sl2(tmp_path)
    db_load.load_sl2_file(test_db, str(sl2_dir / "2.1"))

    with test_db.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM staging.sl2_src")
        assert cur.fetchone()[0] == 1

        cur.execute("SELECT jsonb_typeof(matrix_generators) FROM staging.sl2_src")
        assert cur.fetchone()[0] == "array"


def test_load_gamma0(test_db, tmp_path):
    gamma0_dir = _write_gamma0(tmp_path)
    db_load.load_gamma0_dir(test_db, str(gamma0_dir))

    with test_db.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM staging.gamma0_src")
        assert cur.fetchone()[0] == 1

        cur.execute("SELECT jsonb_typeof(abelianization) FROM staging.gamma0_src")
        assert cur.fetchone()[0] == "array"


def test_load_subgroups(test_db, tmp_path):
    subs_dir = _write_subgroups(tmp_path)
    db_load.load_subgroups_dir(test_db, str(subs_dir))

    with test_db.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM staging.subgroups_local")
        assert cur.fetchone()[0] == 1

        cur.execute("SELECT jsonb_typeof(generators_matrix) FROM staging.subgroups_local")
        assert cur.fetchone()[0] == "array"

        cur.execute("SELECT coset_table, prelabel FROM staging.subgroups_local")
        row = cur.fetchone()
        assert row[0] == "L"
        assert row[1] == "L"


def test_relabel_orders(test_db):
    # Synthetic labels are already 10-component LMFDB format — should not raise.
    db_migrate.relabel_orders(test_db)

    with test_db.cursor() as cur:
        cur.execute("""
            SELECT COUNT(*) FROM migration.ledger
            WHERE object_type = 'order' AND status = 'relabeled'
        """)
        # No ledger rows yet at this point in the session (populate_ledger runs later),
        # so we just verify the function completes without error.


def test_relabel_gamma0_and_subgroups(test_db):
    # After relabeling, gamma0 label should be order_label.level_norm.index
    # Synthetic data: level_norm=4, index=6 → suffix ".4.6"
    db_migrate.relabel_gamma0(test_db)

    with test_db.cursor() as cur:
        cur.execute("SELECT label FROM staging.gamma0_src")
        label = cur.fetchone()[0]
    assert label.endswith(".4.6"), f"Expected gamma0 label to end in .4.6, got {label!r}"
    assert label.startswith(_ORDER_LABEL), f"Expected gamma0 label to start with order label, got {label!r}"

    # After relabeling, subgroup label should be order_label.index.hash_suffix
    # Synthetic data: index=6, old label ends in ".A" → new label ends in ".6.A"
    db_migrate.relabel_subgroups(test_db)

    with test_db.cursor() as cur:
        cur.execute("SELECT label FROM staging.subgroups_local")
        sub_label = cur.fetchone()[0]
    assert sub_label.endswith(".6.A"), f"Expected subgroup label to end in .6.A, got {sub_label!r}"
    assert sub_label.startswith(_ORDER_LABEL), f"Expected subgroup label to start with order label"


def test_populate_ledger(test_db):
    db_migrate.populate_ledger(test_db)

    with test_db.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM migration.ledger")
        count = cur.fetchone()[0]
    assert count == 4  # one row each: orders, sl2, gamma0, subgroups_local

    with test_db.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM migration.ledger WHERE status = 'pending'")
        assert cur.fetchone()[0] == count


def test_promote_to_lmfdb(test_db):
    db_migrate.promote_to_lmfdb(test_db)

    with test_db.cursor() as cur:
        for table in ["clifford_orders", "clifford_sl2", "clifford_gamma0", "clifford_subgroups"]:
            cur.execute(f"SELECT COUNT(*) FROM lmfdb.{table}")
            assert cur.fetchone()[0] == 1, f"Expected 1 row in lmfdb.{table}"

    with test_db.cursor() as cur:
        cur.execute("""
            SELECT COUNT(*) FROM lmfdb.clifford_sl2
            WHERE order_label NOT IN (SELECT label FROM lmfdb.clifford_orders)
        """)
        assert cur.fetchone()[0] == 0, "FK violation: clifford_sl2.order_label not in clifford_orders"

        cur.execute("""
            SELECT COUNT(*) FROM lmfdb.clifford_subgroups
            WHERE order_label NOT IN (SELECT label FROM lmfdb.clifford_orders)
        """)
        assert cur.fetchone()[0] == 0, "FK violation: clifford_subgroups.order_label not in clifford_orders"


def test_idempotency(test_db, tmp_path):
    # Re-load same synthetic data and re-promote; lmfdb row counts must stay at 1.
    db_load.load_orders_file(test_db, str(_write_orders(tmp_path) / "2.1"))
    db_load.load_sl2_file(test_db, str(_write_sl2(tmp_path) / "2.1"))
    db_load.load_gamma0_dir(test_db, str(_write_gamma0(tmp_path)))
    db_load.load_subgroups_dir(test_db, str(_write_subgroups(tmp_path)))

    db_migrate.relabel_orders(test_db)
    db_migrate.relabel_gamma0(test_db)
    db_migrate.relabel_subgroups(test_db)
    db_migrate.populate_ledger(test_db)
    db_migrate.promote_to_lmfdb(test_db)

    with test_db.cursor() as cur:
        for table in ["clifford_orders", "clifford_sl2", "clifford_gamma0", "clifford_subgroups"]:
            cur.execute(f"SELECT COUNT(*) FROM lmfdb.{table}")
            assert cur.fetchone()[0] == 1, f"Idempotency failed: lmfdb.{table} has duplicates"


def test_stubs_raise(test_db):
    with pytest.raises(NotImplementedError):
        db_migrate.enrich_subgroups(test_db)


# ── Integration tests (require --data-dir) ────────────────────────────────────

@pytest.mark.integration
def test_real_orders_load(test_db, data_dir):
    orders_dir = data_dir / "orders"
    for path in sorted(orders_dir.iterdir()):
        if path.is_file():
            db_load.load_orders_file(test_db, str(path))

    with test_db.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM staging.orders_src")
        assert cur.fetchone()[0] > 0

        cur.execute(
            "SELECT COUNT(*) FROM staging.orders_src WHERE jsonb_typeof(basis) != 'array'"
        )
        bad = cur.fetchone()[0]
        assert bad == 0, f"{bad} orders have double-quoted basis (SaveJsonb bug not fixed)"


@pytest.mark.integration
def test_real_fk_integrity(test_db, data_dir):
    db_migrate.promote_to_lmfdb(test_db)

    with test_db.cursor() as cur:
        for fk_table, ref in [
            ("clifford_sl2", "clifford_orders"),
            ("clifford_gamma0", "clifford_orders"),
            ("clifford_subgroups", "clifford_orders"),
        ]:
            cur.execute(f"""
                SELECT COUNT(*) FROM lmfdb.{fk_table}
                WHERE order_label NOT IN (SELECT label FROM lmfdb.{ref})
            """)
            assert cur.fetchone()[0] == 0, f"FK violation in lmfdb.{fk_table}"
