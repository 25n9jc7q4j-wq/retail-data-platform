"""Extract-and-load pipeline: source (Supabase, schema shop) -> warehouse (schema staging).

Usage
    python src/main.py                         # run all 7 tables
    python src/main.py --tables orders payments
    python src/main.py --full-refresh          # ignore watermarks, reload everything
    python src/main.py --check                 # only test both connections
"""
import argparse
import sys
import time
from datetime import datetime

import pandas as pd

from config import CHUNK_SIZE, TABLES, TABLES_BY_NAME, ConfigError, source_config, warehouse_config
from db import check_connection, make_engine
from extract import read_full, read_incremental
from load import (ensure_warehouse_objects, finish_run_log, get_watermark, prepare_records,
                  reset_watermarks, save_watermark, start_run_log, truncate, upsert)
from logger import setup_logger


def run_full_load(src, wh, spec, log):
    """Truncate + reload inside ONE warehouse transaction.

    If anything fails half way, the transaction rolls back and staging keeps
    the previous complete copy. Analysts never see a half-loaded table.
    """
    rows_read = rows_loaded = 0
    with wh.begin() as conn:
        truncate(conn, spec)
        for chunk in read_full(src, spec, CHUNK_SIZE):
            rows_read += len(chunk)
            rows_loaded += upsert(conn, spec, prepare_records(chunk, spec.primary_key))
            log.info("  %s: %d rows so far", spec.name, rows_read)
    return rows_read, rows_loaded, None


def run_incremental_load(src, wh, spec, watermark, log):
    """Upsert only new/changed rows, one committed transaction per chunk.

    The watermark is saved only after every chunk has loaded. If the run dies
    in the middle, the next run starts from the old watermark again and the
    upsert makes the overlap harmless.
    """
    rows_read = rows_loaded = 0
    max_seen = None
    chunks = (read_full(src, spec, CHUNK_SIZE) if watermark is None
              else read_incremental(src, spec, watermark, CHUNK_SIZE))
    for chunk in chunks:
        rows_read += len(chunk)
        with wh.begin() as conn:
            rows_loaded += upsert(conn, spec, prepare_records(chunk, spec.primary_key))
        chunk_max = chunk["updated_at"].max()          # ignores NULLs
        if pd.notna(chunk_max):
            chunk_max = chunk_max.to_pydatetime()
            max_seen = chunk_max if max_seen is None else max(max_seen, chunk_max)
        log.info("  %s: %d rows so far", spec.name, rows_read)
    return rows_read, rows_loaded, max_seen


def process_table(src, wh, spec, run_id, log) -> bool:
    watermark = get_watermark(wh, spec.name) if spec.load_type == "incremental" else None
    if spec.load_type == "incremental":
        log.info("START %s (incremental, watermark=%s)", spec.name,
                 watermark.isoformat() if watermark else "none -> first full read")
    else:
        log.info("START %s (full load)", spec.name)

    log_id = start_run_log(wh, run_id, spec, watermark)
    started = time.monotonic()
    try:
        if spec.load_type == "full":
            rows_read, rows_loaded, new_wm = run_full_load(src, wh, spec, log)
        else:
            rows_read, rows_loaded, new_wm = run_incremental_load(src, wh, spec, watermark, log)
            if new_wm is not None:
                save_watermark(wh, spec.name, new_wm, run_id)
    except Exception as exc:  # noqa: BLE001
        msg = str(exc).strip().splitlines()[0] if str(exc).strip() else type(exc).__name__
        log.error("FAILED %s: %s", spec.name, msg)
        try:
            finish_run_log(wh, log_id, "failed", 0, 0, error=str(exc))
        except Exception:  # warehouse itself may be the thing that is down
            log.error("Could not write failure to etl.pipeline_run_log")
        return False

    finish_run_log(wh, log_id, "success", rows_read, rows_loaded, new_wm)
    log.info("END   %s: rows_read=%d rows_loaded=%d new_watermark=%s (%.1fs)",
             spec.name, rows_read, rows_loaded, new_wm.isoformat() if new_wm else "-",
             time.monotonic() - started)
    return True


def parse_args():
    p = argparse.ArgumentParser(description="Extract from shop.* and load into staging.*")
    p.add_argument("--tables", nargs="+", choices=list(TABLES_BY_NAME), help="only these tables")
    p.add_argument("--full-refresh", action="store_true",
                   help="forget watermarks and re-read the incremental tables completely")
    p.add_argument("--check", action="store_true", help="test connections and exit")
    return p.parse_args()


def main() -> int:
    args = parse_args()
    run_id = datetime.now().strftime("%Y%m%d_%H%M%S")
    log = setup_logger(run_id)
    log.info("=" * 60)
    log.info("PIPELINE START")

    try:
        src_cfg, wh_cfg = source_config(), warehouse_config()
    except ConfigError as exc:
        log.error("%s (copy .env.example to .env and fill it in)", exc)
        return 1

    src = make_engine(src_cfg, read_only=True)
    wh = make_engine(wh_cfg)

    try:
        log.info("Connecting to source %s", src_cfg.safe_description())
        check_connection(src, "source")
        log.info("Connecting to warehouse %s", wh_cfg.safe_description())
        check_connection(wh, "warehouse")
    except Exception as exc:  # noqa: BLE001
        log.error("PIPELINE ABORTED - could not connect: %s", str(exc).strip().splitlines()[0])
        log.error("Nothing was loaded. Watermarks are unchanged, so just fix the problem and re-run.")
        return 1
    log.info("Both connections OK")
    if args.check:
        return 0

    ensure_warehouse_objects(wh)
    specs = [TABLES_BY_NAME[t] for t in args.tables] if args.tables else TABLES

    if args.full_refresh:
        names = [s.name for s in specs if s.load_type == "incremental"]
        reset_watermarks(wh, names)
        log.info("Full refresh requested: watermarks cleared for %s", ", ".join(names) or "none")

    # One table at a time on purpose: the source has a shared connection limit.
    results = {spec.name: process_table(src, wh, spec, run_id, log) for spec in specs}

    failed = [name for name, ok in results.items() if not ok]
    if failed:
        log.error("PIPELINE FINISHED WITH ERRORS. Failed tables: %s", ", ".join(failed))
        log.error("Re-run the same command to recover; it picks up from the last good watermark.")
        return 1
    log.info("PIPELINE FINISHED OK (%d tables)", len(results))
    return 0


if __name__ == "__main__":
    sys.exit(main())
