-- =====================================================================
-- Warehouse DDL
-- Runs automatically at the start of `python src/main.py`.
-- Safe to run many times (everything uses IF NOT EXISTS).
--
-- Layers in the warehouse (database: retail_dw)
--   staging    raw copies of the 7 source tables, loaded by Python
--   etl        pipeline control tables (watermarks + run log)
--   stg        dbt staging views (cleaned)           -> built by dbt
--   analytics  star schema: dims + facts             -> built by dbt
-- =====================================================================

create schema if not exists staging;
create schema if not exists etl;

-- ---------------------------------------------------------------------
-- STAGING: one table per source table. Same columns as the source,
-- plus _loaded_at so we can see when a row last arrived.
-- Primary keys are what make re-runs safe (INSERT ... ON CONFLICT).
-- ---------------------------------------------------------------------

create table if not exists staging.categories (
    category_id     int primary key,
    category_name   text,
    description     text,
    created_at      timestamptz,
    updated_at      timestamptz,
    _loaded_at      timestamptz not null default now()
);

create table if not exists staging.customers (
    customer_id     bigint primary key,
    first_name      text,
    last_name       text,
    email           text,
    phone           text,
    signup_date     date,
    is_active       boolean,
    created_at      timestamptz,
    updated_at      timestamptz,
    _loaded_at      timestamptz not null default now()
);

create table if not exists staging.addresses (
    address_id      bigint primary key,
    customer_id     bigint,
    address_type    text,
    address_line    text,
    city            text,
    state           text,
    country         text,
    postal_code     text,
    is_default      boolean,
    created_at      timestamptz,
    updated_at      timestamptz,
    _loaded_at      timestamptz not null default now()
);

create table if not exists staging.products (
    product_id      bigint primary key,
    category_id     int,
    sku             text,
    product_name    text,
    unit_price      numeric,
    cost_price      numeric,
    is_active       boolean,
    created_at      timestamptz,
    updated_at      timestamptz,
    _loaded_at      timestamptz not null default now()
);

create table if not exists staging.orders (
    order_id            bigint primary key,
    customer_id         bigint,
    shipping_address_id bigint,
    order_date          timestamptz,
    status              text,
    total_amount        numeric,
    created_at          timestamptz,
    updated_at          timestamptz,
    _loaded_at          timestamptz not null default now()
);
create index if not exists ix_stg_orders_updated_at on staging.orders (updated_at);

create table if not exists staging.order_items (
    order_item_id   bigint primary key,
    order_id        bigint,
    product_id      bigint,
    quantity        int,
    unit_price      numeric,
    discount_pct    numeric,
    created_at      timestamptz,
    updated_at      timestamptz,
    _loaded_at      timestamptz not null default now()
);
create index if not exists ix_stg_order_items_order_id on staging.order_items (order_id);

create table if not exists staging.payments (
    payment_id      bigint primary key,
    order_id        bigint,
    payment_method  text,
    payment_status  text,
    amount          numeric,
    transaction_ref text,
    paid_at         timestamptz,
    created_at      timestamptz,
    updated_at      timestamptz,
    _loaded_at      timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- ETL CONTROL TABLES
-- ---------------------------------------------------------------------

-- One row per incremental table: the highest updated_at we have loaded.
create table if not exists etl.watermarks (
    table_name          text primary key,
    last_updated_at     timestamptz,
    last_run_id         text,
    updated_on          timestamptz not null default now()
);

-- One row per table per run. This is the "record of every run".
create table if not exists etl.pipeline_run_log (
    id              bigserial primary key,
    run_id          text not null,
    table_name      text not null,
    load_type       text not null,           -- full | incremental
    status          text not null,           -- running | success | failed
    rows_read       int default 0,
    rows_loaded     int default 0,
    watermark_from  timestamptz,
    watermark_to    timestamptz,
    started_at      timestamptz not null default now(),
    finished_at     timestamptz,
    error_message   text
);

-- ---------------------------------------------------------------------
-- ANALYTICS (production) layer, for reference only.
-- dbt creates and owns these tables; see dbt_project/models/marts.
--
--   analytics.dim_customer     (customer_sk PK, customer_id, names, email, city, state, country, region, ...)
--   analytics.dim_product      (product_sk  PK, product_id, sku, product_name, category_name, unit_price, cost_price, ...)
--   analytics.dim_date         (date_sk int PK yyyymmdd, full_date, year, quarter, month, month_name, ...)
--   analytics.dim_payment_method (payment_method_sk PK, payment_method)
--   analytics.fct_order_items  (order_item_id PK, order_id, customer_sk FK, product_sk FK, order_date_sk FK,
--                               quantity, unit_price, discount_pct, gross_amount, discount_amount,
--                               net_amount, cost_amount, margin_amount, order_status, is_completed_sale)
--   analytics.fct_payments     (payment_id PK, order_id, customer_sk FK, payment_method_sk FK, payment_date_sk FK,
--                               payment_status, amount, is_successful)
-- ---------------------------------------------------------------------
