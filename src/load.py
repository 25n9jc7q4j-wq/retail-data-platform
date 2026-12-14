"""Write to the warehouse staging schema and keep the control tables up to date."""
from typing import Optional

import pandas as pd
from sqlalchemy import MetaData, Table, func, text
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.engine import Connection, Engine

from config import DDL_FILE, ETL_SCHEMA, STAGING_SCHEMA, TableSpec

# Postgres allows at most 65,535 parameters in one statement, so a 5,000-row
# chunk is written in smaller sub-batches.
INSERT_BATCH_ROWS = 1000

_metadata = MetaData()


def ensure_warehouse_objects(engine: Engine) -> None:
    """Create the staging and etl schemas/tables if they do not exist yet."""
    ddl = DDL_FILE.read_text(encoding="utf-8")
    with engine.begin() as conn:
        conn.exec_driver_sql(ddl)


def _staging_table(conn: Connection, name: str) -> Table:
    key = f"{STAGING_SCHEMA}.{name}"
    if key not in _metadata.tables:
        Table(name, _metadata, schema=STAGING_SCHEMA, autoload_with=conn)
    return _metadata.tables[key]


def prepare_records(df: pd.DataFrame, primary_key: str) -> list[dict]:
    """Clean a chunk just enough to load it safely.

    - If the same key shows up twice in one chunk we keep the newest version.
      (ON CONFLICT cannot touch the same row twice in one statement.)
    - pandas missing values (NaN, NaT, pd.NA) become None, which is NULL.
    Real cleaning (trimming, fixing case, bad numbers) happens later in dbt,
    so staging stays a faithful copy of the source.
    """
    if df.empty:
        return []
    if "updated_at" in df.columns:
        df = df.sort_values("updated_at", na_position="first", kind="stable")
    df = df.drop_duplicates(subset=[primary_key], keep="last")
    df = df.astype(object).where(pd.notna(df), None)
    return df.to_dict(orient="records")


def upsert(conn: Connection, spec: TableSpec, records: list[dict]) -> int:
    """INSERT ... ON CONFLICT (pk) DO UPDATE. Running it twice changes nothing."""
    if not records:
        return 0
    table = _staging_table(conn, spec.name)
    loaded = 0
    for start in range(0, len(records), INSERT_BATCH_ROWS):
        batch = records[start:start + INSERT_BATCH_ROWS]
        stmt = pg_insert(table).values(batch)
        update_cols = {c: stmt.excluded[c] for c in spec.columns if c != spec.primary_key}
        update_cols["_loaded_at"] = func.now()
        stmt = stmt.on_conflict_do_update(index_elements=[spec.primary_key], set_=update_cols)
        conn.execute(stmt)
        loaded += len(batch)
    return loaded


def truncate(conn: Connection, spec: TableSpec) -> None:
    conn.execute(text(f"truncate table {STAGING_SCHEMA}.{spec.name}"))


# ---------------------------------------------------------------- watermarks

def get_watermark(engine: Engine, table_name: str):
    with engine.connect() as conn:
        return conn.execute(
            text(f"select last_updated_at from {ETL_SCHEMA}.watermarks where table_name = :t"),
            {"t": table_name},
        ).scalar()


def save_watermark(engine: Engine, table_name: str, new_value, run_id: str) -> None:
    """Only ever move the watermark forward."""
    with engine.begin() as conn:
        conn.execute(text(f"""
            insert into {ETL_SCHEMA}.watermarks (table_name, last_updated_at, last_run_id, updated_on)
            values (:t, :v, :r, now())
            on conflict (table_name) do update
               set last_updated_at = greatest({ETL_SCHEMA}.watermarks.last_updated_at, excluded.last_updated_at),
                   last_run_id = excluded.last_run_id,
                   updated_on = now()
        """), {"t": table_name, "v": new_value, "r": run_id})


def reset_watermarks(engine: Engine, table_names: list[str]) -> None:
    with engine.begin() as conn:
        conn.execute(text(f"delete from {ETL_SCHEMA}.watermarks where table_name = any(:t)"),
                     {"t": table_names})


# ------------------------------------------------------------------ run log

def start_run_log(engine: Engine, run_id: str, spec: TableSpec, watermark_from) -> int:
    with engine.begin() as conn:
        return conn.execute(text(f"""
            insert into {ETL_SCHEMA}.pipeline_run_log
                (run_id, table_name, load_type, status, watermark_from)
            values (:run_id, :table, :load_type, 'running', :wm)
            returning id
        """), {"run_id": run_id, "table": spec.name, "load_type": spec.load_type,
               "wm": watermark_from}).scalar_one()


def finish_run_log(engine: Engine, log_id: int, status: str, rows_read: int, rows_loaded: int,
                   watermark_to=None, error: Optional[str] = None) -> None:
    with engine.begin() as conn:
        conn.execute(text(f"""
            update {ETL_SCHEMA}.pipeline_run_log
               set status = :status, rows_read = :rr, rows_loaded = :rl,
                   watermark_to = :wm, finished_at = now(), error_message = :err
             where id = :id
        """), {"status": status, "rr": rows_read, "rl": rows_loaded, "wm": watermark_to,
               "err": (error or "")[:2000] or None, "id": log_id})
