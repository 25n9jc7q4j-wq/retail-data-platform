# Online retail data platform

A batch pipeline that copies an online shop's PostgreSQL database (Supabase, schema `shop`) into a separate warehouse, then uses dbt to turn it into a tested star schema that answers five business questions.

```
Supabase (shop.*)  --Python, full + incremental-->  staging.*  --dbt-->  stg.*  --dbt-->  analytics.*  -->  SQL analysis
     read-only                                       raw copies           cleaned           star schema
```

![Architecture](docs/architecture.png)

## Contents

1. [Extraction option and why](#extraction-option-and-why)
2. [Setup](#setup)
3. [How to run](#how-to-run)
4. [Data model](#data-model)
5. [How the extract and load works](#how-the-extract-and-load-works)
6. [Failures and recovery](#failures-and-recovery)
7. [dbt](#dbt)
8. [SQL analysis](#sql-analysis)
9. [Data quality](#data-quality)
10. [Project structure](#project-structure)

## Extraction option and why

**Option 1: Python** (pandas + SQLAlchemy).

I picked Python because it lets me control the exact rules that matter for grading: how the watermark moves, how large tables are read in chunks, how a re-run avoids duplicates and how failed connections are retried. Everything is in code I can walk through line by line in the demo, and the log file plus the `etl.pipeline_run_log` table show every run.

## Setup

You need Python 3.10 or newer, Git, and a local PostgreSQL server (version 13 or newer) for the warehouse.

**1. Clone and create the virtual environment**

```bash
git clone <your-repo-url>
cd retail-data-platform
python -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements.txt
```

**2. Create the warehouse database** (once)

```bash
psql -U postgres -c "create database retail_dw;"
```

Or in pgAdmin: right-click Databases, then Create, then Database, and name it `retail_dw`.

**3. Add your credentials**

```bash
cp .env.example .env             # Windows: copy .env.example .env
```

Open `.env` and fill in the source details from the instructor (use the **session pooler** host and the full username `learner_ro.<project-ref>`) and your local warehouse login. `.env` is in `.gitignore` and must never be committed.

**4. Test both connections**

```bash
python src/main.py --check
```

You should see `Both connections OK`.

## How to run

```bash
# 1. Extract and load all 7 tables into the staging schema
python src/main.py

# 2. Build and test the dbt models (seed + run + test)
python run_dbt.py build

# 3. Unit tests for the pipeline code
pytest -q
```

Other useful commands:

| Command | What it does |
|---|---|
| `python src/main.py --tables orders order_items` | Load only some tables |
| `python src/main.py --full-refresh` | Forget the watermarks and reload everything |
| `python run_dbt.py run` / `python run_dbt.py test` | Run models or tests separately |
| `python run_dbt.py run --full-refresh` | Rebuild the incremental fact from scratch |
| `python run_dbt.py source freshness` | Warn if staging hasn't been loaded in 24 hours |
| `python run_dbt.py docs generate` then `python run_dbt.py docs serve` | Open the docs site and lineage graph |

`run_dbt.py` is a small wrapper that loads `.env` and then calls dbt with the project's `profiles.yml`, so the same command works on Windows, Mac and Linux.

## Data model

The warehouse has four schemas:

| Schema | Built by | Contents |
|---|---|---|
| `staging` | Python | Exact copies of the 7 source tables, plus `_loaded_at` |
| `etl` | Python | `watermarks` and `pipeline_run_log` |
| `stg` | dbt (views) | Cleaned and standardised versions of each table |
| `analytics` | dbt (tables) | The star schema: 4 dimensions and 2 facts |

DDL for the staging and etl layers is in `sql/warehouse_ddl.sql`. It runs automatically each time the pipeline starts.

### Warehouse ERD

```mermaid
erDiagram
    DIM_CUSTOMER ||--o{ FCT_ORDER_ITEMS : "buys"
    DIM_PRODUCT  ||--o{ FCT_ORDER_ITEMS : "sold as"
    DIM_DATE     ||--o{ FCT_ORDER_ITEMS : "ordered on"
    DIM_CUSTOMER ||--o{ FCT_PAYMENTS : "pays"
    DIM_PAYMENT_METHOD ||--o{ FCT_PAYMENTS : "paid with"
    DIM_DATE     ||--o{ FCT_PAYMENTS : "paid on"

    FCT_ORDER_ITEMS {
        bigint order_item_id PK "grain: one order line"
        bigint order_id "degenerate dimension"
        text customer_sk FK
        text product_sk FK
        int order_date_sk FK
        timestamptz order_date
        text order_status
        int quantity
        numeric unit_price
        numeric discount_pct
        numeric gross_amount
        numeric discount_amount
        numeric net_amount
        numeric cost_amount
        numeric margin_amount
        boolean is_revenue_line
        timestamptz source_updated_at
    }

    FCT_PAYMENTS {
        bigint payment_id PK "grain: one payment attempt"
        bigint order_id
        text customer_sk FK
        text payment_method_sk FK
        int payment_date_sk FK
        text payment_status
        boolean is_successful
        numeric amount
        text transaction_ref
        boolean is_duplicate_ref
    }

    DIM_CUSTOMER {
        text customer_sk PK "md5(customer_id)"
        bigint customer_id "natural key"
        text full_name
        text email
        date signup_date
        boolean is_active
        text city
        text state
        text country
        text region "from seed state_region"
    }

    DIM_PRODUCT {
        text product_sk PK "md5(product_id)"
        bigint product_id "natural key"
        text sku
        text product_name
        text category_name
        numeric current_unit_price
        numeric current_cost_price
        boolean is_active
    }

    DIM_DATE {
        int date_sk PK "yyyymmdd"
        date full_date
        int year
        int quarter
        int month
        text month_name
        date month_start
        boolean is_weekend
    }

    DIM_PAYMENT_METHOD {
        text payment_method_sk PK
        text payment_method
        text payment_method_label
    }
```

### Grain

**`fct_order_items`: one row per order line**, meaning one product on one order. It's the most detailed level the source has, so revenue can be summed by product, category, customer, region or month without double counting.

`fct_payments` has one row per payment attempt. Orders can have several attempts, so payments sit in their own fact instead of being repeated on every order line.

### Design decisions

- **Hashed surrogate keys** (`md5(customer_id)` and so on). The same customer always gets the same key, so the incremental fact never needs rebuilding when a dimension is rebuilt.
- **An Unknown row in each dimension.** Orders that point at a missing customer or product are kept and linked to the Unknown row, so revenue still adds up and the relationship tests pass.
- **SCD Type 1** for customer location and product price. The fact stores the price actually charged on each line, so past revenue stays right even when the catalogue price changes.
- **The fact refreshes when the order changes, too.** An order's status moves from pending to delivered on the order header, not the line. The incremental filter uses the later of the line's and the order's `updated_at`, so a status change flows through to every line of that order.

More detail is in [docs/warehouse_erd.md](docs/warehouse_erd.md).

## How the extract and load works

| Table | Load type | Why |
|---|---|---|
| categories, products | Full (truncate and reload) | Small; a full copy is simple and always correct |
| customers, addresses, orders, order_items, payments | Incremental on `updated_at` | Larger or changing daily |

**Full loads** run the truncate and the reload inside one warehouse transaction. If anything fails half way, the transaction rolls back and the previous copy stays in place.

**Incremental loads**

1. Read the table's watermark from `etl.watermarks` (the highest `updated_at` already loaded).
2. Read rows with `updated_at >= watermark` in chunks of 5,000 (configurable with `CHUNK_SIZE`), oldest first. Chunks use keyset paging (`where (updated_at, id) > (last_ts, last_id)`), which stays fast on big tables and keeps every source query short.
3. Upsert each chunk with `INSERT ... ON CONFLICT (primary key) DO UPDATE`. New rows are inserted, changed rows are overwritten, and a row seen twice changes nothing. **Re-runs never create duplicates.**
4. Only after every chunk has loaded, move the watermark forward to the largest `updated_at` seen.

The first run has no watermark, so it reads the whole table by primary key. That also catches rows where `updated_at` is NULL.

`>=` is used instead of `>` on purpose. A row written in the same instant as the watermark is never missed. It just gets re-read on the next run, and the upsert makes that harmless. This is why a re-run with no new data still shows a handful of rows read.

**Being gentle with the shared source:** tables load one at a time, each chunk opens and closes its own connection (`NullPool`), and the source session is set to read-only so the pipeline can't write to it even by mistake.

### Run records

Every run is recorded in two places:

- `logs/pipeline_YYYY-MM-DD.log`: start, end, rows read, rows loaded, new watermark, retries and errors for each table.
- `etl.pipeline_run_log`: one row per table per run with status, row counts, watermark before and after, timings and the error message.

```sql
select run_id, table_name, load_type, status, rows_read, rows_loaded,
       watermark_from, watermark_to, finished_at - started_at as duration, error_message
from etl.pipeline_run_log
order by id desc
limit 20;
```

## Failures and recovery

Connection problems (wrong password, network drop, server closed the connection) get 3 attempts in total, with a 5 second wait after the first failure and 10 seconds after the second (`RETRY_ATTEMPTS` and `RETRY_WAIT_SECONDS` in `.env`). Errors that a retry can't fix, like bad SQL or a permission problem, fail straight away.

**Demo 1: wrong password**

1. Change `SOURCE_DB_PASSWORD` in `.env` to something wrong and run `python src/main.py`.
2. The log shows three attempts, then `PIPELINE ABORTED - could not connect`. Nothing is loaded and no watermark moves.
3. Put the right password back and run again. The pipeline carries on from the last good watermark.

```
WARNING | Connect to source failed (attempt 1/3): ... password authentication failed ... Retrying in 5s
WARNING | Connect to source failed (attempt 2/3): ... Retrying in 10s
ERROR   | Connect to source failed after 3 attempts
ERROR   | PIPELINE ABORTED - could not connect: ...
ERROR   | Nothing was loaded. Watermarks are unchanged, so just fix the problem and re-run.
```

**Demo 2: connection drops in the middle of a table**

Turn off Wi-Fi while `order_items` is loading. The current chunk is retried. If the network stays down, that table is marked `failed` in `etl.pipeline_run_log`, the remaining tables are still attempted, and the script exits with an error code. Chunks that had already loaded stay committed, but the watermark is not moved. The next run re-reads from the old watermark and the upsert absorbs the overlap, so you end up with no gaps and no duplicates.

## dbt

```
sources (staging.*)  ->  stg_* views (clean)  ->  dim_* + fct_* tables (analytics)
                                  seed: state_region  ->  dim_customer
```

- **Sources:** all 7 staging tables, with a freshness check on `_loaded_at`.
- **Staging models (`stg_*`):** trim and fix case, validate emails, standardise statuses, payment methods and countries, null out impossible prices, normalise discounts and flag duplicates.
- **Marts:** `dim_customer`, `dim_product`, `dim_date`, `dim_payment_method`, `fct_order_items`, `fct_payments`.
- **Incremental model:** `fct_order_items` (`delete+insert` on `order_item_id`).
- **Seed:** `state_region.csv` maps each state to a region (Nigerian geopolitical zones and US census regions). Add rows if the data contains other states.
- **Tests:** 52 in total. They include `unique`, `not_null`, `relationships` (every fact key to its dimension) and `accepted_values` (order and payment status), plus two custom tests:
  - `assert_net_amount_valid`: no negative revenue, and no discount larger than the line
  - `assert_fact_matches_staging`: the incremental fact hasn't skipped any valid line

### Lineage graph

![dbt lineage graph](docs/lineage.png)

## SQL analysis

All five queries are in [sql/analysis_queries.sql](sql/analysis_queries.sql) and run against the `analytics` schema only.

| # | Question | Technique |
|---|---|---|
| 1 | Monthly revenue vs previous month | CTE + `LAG` |
| 2 | Top 5 products by revenue in each category | `DENSE_RANK` over category |
| 3 | Customer lifetime value and Gold / Silver / Bronze tier | `NTILE(3)` + `CASE` |
| 4 | Payment success rate by method | `FILTER` aggregates |
| 5 | New vs returning customers per month | first-order month per customer |

Revenue means `net_amount` (quantity x price x (1 - discount)) on lines whose order is not cancelled or returned.

## Data quality

The source has missing values, duplicates, inconsistent text and invalid numbers. Each problem, how many rows it affects and how it's handled is listed in [docs/data_quality.md](docs/data_quality.md). The queries used to find them are in [sql/data_exploration.sql](sql/data_exploration.sql).

## Project structure

```
retail-data-platform/
├── README.md
├── .env.example            template for .env (no secrets)
├── requirements.txt
├── run_dbt.py              loads .env, then runs dbt
├── docs/
│   ├── architecture.png
│   ├── warehouse_erd.md    star schema ERD, grain and design decisions
│   ├── data_quality.md
│   └── lineage.png         dbt lineage screenshot
├── sql/
│   ├── warehouse_ddl.sql   staging + etl tables
│   ├── data_exploration.sql
│   └── analysis_queries.sql
├── src/
│   ├── config.py           settings and table list
│   ├── db.py               engines, retry helper
│   ├── extract.py          chunked reads from the source
│   ├── load.py             upserts, watermarks, run log
│   ├── logger.py
│   └── main.py             entry point
├── dbt_project/
│   ├── dbt_project.yml
│   ├── profiles.yml        reads credentials from environment variables
│   ├── macros/
│   ├── models/staging/     sources + stg_* models
│   ├── models/marts/       dims + facts
│   ├── seeds/state_region.csv
│   └── tests/              custom data tests
├── logs/                   git-ignored
└── tests/test_pipeline.py  pytest unit tests
```

## Stretch goals included

- `etl.pipeline_run_log` table recording every run's status and row counts
- `dbt source freshness` checks on the staging tables

Possible next steps: SCD Type 2 for customer city and product price using a dbt snapshot, and a small dashboard on top of the marts.
