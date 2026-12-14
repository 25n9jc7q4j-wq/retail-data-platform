"""Database engines and a small retry helper."""
import logging
import time

import psycopg2
from sqlalchemy import create_engine, event, text
from sqlalchemy.engine import Engine
from sqlalchemy.exc import DBAPIError, OperationalError
from sqlalchemy.pool import NullPool

from config import RETRY_ATTEMPTS, RETRY_WAIT_SECONDS, DBConfig

log = logging.getLogger("pipeline")


def make_engine(cfg: DBConfig, read_only: bool = False) -> Engine:
    """Create an engine.

    NullPool means a connection is really closed as soon as we leave the
    `with engine.connect()` block. The source database has a small shared
    connection limit, so we never keep idle connections open.
    """
    engine = create_engine(
        cfg.url(),
        poolclass=NullPool,
        connect_args={
            "sslmode": cfg.sslmode,
            "connect_timeout": 15,
            "application_name": "retail_dw_etl",
        },
    )

    if read_only:
        # Belt and braces: even if someone writes a bad query, the session
        # itself refuses to write to the source.
        @event.listens_for(engine, "connect")
        def _set_read_only(dbapi_conn, _record):
            cur = dbapi_conn.cursor()
            cur.execute("set session characteristics as transaction read only")
            cur.close()

    return engine


def _is_retryable(exc: BaseException) -> bool:
    """True for connection problems. pandas wraps database errors in its own
    exception, so we also look at the original error underneath."""
    while exc is not None:
        if isinstance(exc, (OperationalError, psycopg2.OperationalError)):
            return True
        if isinstance(exc, DBAPIError) and exc.connection_invalidated:
            return True
        exc = exc.__cause__ or exc.__context__
    return False


def with_retry(action, description: str, attempts: int = RETRY_ATTEMPTS,
               wait_seconds: float = RETRY_WAIT_SECONDS):
    """Run `action()`; on connection problems wait and try again.

    Waits grow each time (5s, then 10s, ...). Errors that are not about the
    connection (bad SQL, constraint errors) fail straight away, because
    retrying them would not help.
    """
    for attempt in range(1, attempts + 1):
        try:
            return action()
        except Exception as exc:  # noqa: BLE001
            if not _is_retryable(exc) or attempt == attempts:
                if _is_retryable(exc):
                    log.error("%s failed after %d attempts", description, attempts)
                raise
            wait = wait_seconds * attempt
            first_line = str(exc).strip().splitlines()[0] if str(exc).strip() else type(exc).__name__
            log.warning("%s failed (attempt %d/%d): %s. Retrying in %.0fs",
                        description, attempt, attempts, first_line, wait)
            time.sleep(wait)


def check_connection(engine: Engine, label: str) -> None:
    def _ping():
        with engine.connect() as conn:
            conn.execute(text("select 1"))
    with_retry(_ping, f"Connect to {label}")
