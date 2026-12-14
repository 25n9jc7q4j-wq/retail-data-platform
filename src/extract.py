"""Read from the source database in chunks.

We page through tables with "keyset pagination": each query asks for the
next N rows after the last key we saw. Compared with OFFSET this stays fast
on big tables, and each chunk is a short query on its own connection, so
we never hold a source connection open for long.
"""
from typing import Iterator, Optional

import pandas as pd
from sqlalchemy import text
from sqlalchemy.engine import Engine

from config import SOURCE_SCHEMA, TableSpec
from db import with_retry


def _read_chunk(engine: Engine, sql: str, params: dict, description: str) -> pd.DataFrame:
    def _query():
        with engine.connect() as conn:
            return pd.read_sql(text(sql), conn, params=params,
                               coerce_float=False, dtype_backend="numpy_nullable")
    return with_retry(_query, description)


def build_full_query(spec: TableSpec, after_key: bool) -> str:
    cols = ", ".join(spec.columns)
    where = f"where {spec.primary_key} > :last_key" if after_key else ""
    return (f"select {cols} from {SOURCE_SCHEMA}.{spec.name} {where} "
            f"order by {spec.primary_key} limit :limit")


def build_incremental_query(spec: TableSpec, first_page: bool) -> str:
    cols = ", ".join(spec.columns)
    pk = spec.primary_key
    if first_page:
        # >= (not >) so a row written in the same instant as the watermark
        # is never skipped. Re-reading it is harmless because loads upsert.
        where = "updated_at >= :watermark"
    else:
        where = f"(updated_at, {pk}) > (:last_ts, :last_key)"
    return (f"select {cols} from {SOURCE_SCHEMA}.{spec.name} where {where} "
            f"order by updated_at, {pk} limit :limit")


def read_full(engine: Engine, spec: TableSpec, chunk_size: int) -> Iterator[pd.DataFrame]:
    """Every row of the table, ordered by primary key."""
    last_key = None
    page = 0
    while True:
        page += 1
        params = {"limit": chunk_size}
        if last_key is not None:
            params["last_key"] = last_key
        df = _read_chunk(engine, build_full_query(spec, last_key is not None), params,
                         f"Read {spec.name} page {page}")
        if df.empty:
            return
        yield df
        if len(df) < chunk_size:
            return
        last_key = int(df[spec.primary_key].iloc[-1])


def read_incremental(engine: Engine, spec: TableSpec, watermark, chunk_size: int
                     ) -> Iterator[pd.DataFrame]:
    """Rows whose updated_at is at or after the watermark, oldest first."""
    last_ts: Optional[pd.Timestamp] = None
    last_key = None
    page = 0
    while True:
        page += 1
        if last_ts is None:
            sql = build_incremental_query(spec, first_page=True)
            params = {"watermark": watermark, "limit": chunk_size}
        else:
            sql = build_incremental_query(spec, first_page=False)
            params = {"last_ts": last_ts.to_pydatetime(), "last_key": last_key, "limit": chunk_size}
        df = _read_chunk(engine, sql, params, f"Read {spec.name} page {page}")
        if df.empty:
            return
        yield df
        if len(df) < chunk_size:
            return
        last_ts = df["updated_at"].iloc[-1]
        last_key = int(df[spec.primary_key].iloc[-1])
