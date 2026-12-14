"""Unit tests for the parts of the pipeline that don't need a database.

Run with:  pytest -q
"""
import sys
from pathlib import Path

import pandas as pd
import psycopg2
import pytest
from sqlalchemy.exc import OperationalError

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import db  # noqa: E402
from config import TABLES_BY_NAME  # noqa: E402
from extract import build_full_query, build_incremental_query  # noqa: E402
from load import prepare_records  # noqa: E402


def test_prepare_records_keeps_newest_duplicate():
    df = pd.DataFrame({
        "order_id": [1, 1, 2],
        "status": ["pending", "delivered", "shipped"],
        "updated_at": pd.to_datetime(["2025-01-01", "2025-01-05", "2025-01-02"], utc=True),
    })
    records = prepare_records(df, "order_id")
    by_id = {r["order_id"]: r for r in records}
    assert len(records) == 2
    assert by_id[1]["status"] == "delivered"


def test_prepare_records_turns_missing_values_into_none():
    df = pd.DataFrame({"order_id": [1], "status": [pd.NA], "total_amount": [float("nan")],
                       "updated_at": [pd.NaT]})
    rec = prepare_records(df, "order_id")[0]
    assert rec["status"] is None and rec["total_amount"] is None and rec["updated_at"] is None


def test_incremental_query_uses_keyset_on_updated_at_and_pk():
    spec = TABLES_BY_NAME["order_items"]
    first = build_incremental_query(spec, first_page=True)
    nxt = build_incremental_query(spec, first_page=False)
    assert "updated_at >= :watermark" in first
    assert "(updated_at, order_item_id) > (:last_ts, :last_key)" in nxt
    assert "order by updated_at, order_item_id" in nxt
    assert first.startswith("select ") and "from shop.order_items" in first


def test_full_query_pages_by_primary_key():
    spec = TABLES_BY_NAME["products"]
    assert "where" not in build_full_query(spec, after_key=False)
    assert "product_id > :last_key" in build_full_query(spec, after_key=True)


def test_retry_gives_up_after_max_attempts(monkeypatch):
    monkeypatch.setattr(db.time, "sleep", lambda s: None)
    calls = {"n": 0}

    def always_fails():
        calls["n"] += 1
        raise OperationalError("select 1", {}, Exception("connection dropped"))

    with pytest.raises(OperationalError):
        db.with_retry(always_fails, "test", attempts=3, wait_seconds=0)
    assert calls["n"] == 3


def test_retry_recovers_when_connection_comes_back(monkeypatch):
    monkeypatch.setattr(db.time, "sleep", lambda s: None)
    calls = {"n": 0}

    def flaky():
        calls["n"] += 1
        if calls["n"] < 2:
            raise OperationalError("select 1", {}, Exception("server closed the connection"))
        return "ok"

    assert db.with_retry(flaky, "test", attempts=3, wait_seconds=0) == "ok"


def test_wrapped_connection_errors_are_still_retried():
    # pandas.read_sql re-raises database errors inside its own exception type
    try:
        try:
            raise psycopg2.OperationalError("server closed the connection unexpectedly")
        except psycopg2.OperationalError as inner:
            raise RuntimeError("Execution failed on sql") from inner
    except RuntimeError as wrapped:
        assert db._is_retryable(wrapped)


def test_sql_errors_are_not_retried(monkeypatch):
    monkeypatch.setattr(db.time, "sleep", lambda s: None)
    calls = {"n": 0}

    def bad_sql():
        calls["n"] += 1
        raise ValueError("syntax error")

    with pytest.raises(ValueError):
        db.with_retry(bad_sql, "test", attempts=3, wait_seconds=0)
    assert calls["n"] == 1
