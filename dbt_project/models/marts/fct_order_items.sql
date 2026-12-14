{{
    config(
        materialized = 'incremental',
        unique_key = 'order_item_id',
        incremental_strategy = 'delete+insert',
        on_schema_change = 'append_new_columns'
    )
}}

-- GRAIN: one row per order line (one product on one order).
--
-- Incremental logic: a line must be refreshed when the line changes OR when
-- its order header changes (e.g. status pending -> delivered). So the
-- change-tracking column is the later of the two updated_at values.

with items as (
    select * from {{ ref('stg_order_items') }}
    where not has_invalid_quantity          -- see docs/data_quality.md
),

orders as (
    select * from {{ ref('stg_orders') }}
),

products as (
    select product_id, unit_price, cost_price from {{ ref('stg_products') }}
),

joined as (
    select
        i.order_item_id,
        i.order_id,
        o.customer_id,
        i.product_id,
        o.order_date,
        o.order_status,
        i.quantity,
        -- if the line has no valid price, fall back to the catalogue price
        coalesce(i.unit_price, p.unit_price)                    as unit_price,
        i.discount_pct,
        p.cost_price,
        greatest(i.updated_at, o.updated_at)                    as source_updated_at
    from items i
    join orders o on o.order_id = i.order_id
    left join products p on p.product_id = i.product_id
)

select
    j.order_item_id,
    j.order_id,
    coalesce(dc.customer_sk, {{ unknown_key() }})               as customer_sk,
    coalesce(dp.product_sk,  {{ unknown_key() }})               as product_sk,
    coalesce(to_char(j.order_date, 'YYYYMMDD')::int, -1)        as order_date_sk,
    j.order_date,
    j.order_status,
    j.quantity,
    j.unit_price,
    j.discount_pct,
    round(j.quantity * j.unit_price, 2)                         as gross_amount,
    round(j.quantity * j.unit_price * j.discount_pct, 2)        as discount_amount,
    round(j.quantity * j.unit_price * (1 - j.discount_pct), 2)  as net_amount,
    round(j.quantity * j.cost_price, 2)                         as cost_amount,
    round(j.quantity * j.unit_price * (1 - j.discount_pct)
          - j.quantity * j.cost_price, 2)                       as margin_amount,
    j.order_status not in ('cancelled', 'returned')             as is_revenue_line,
    j.source_updated_at,
    now()                                                       as dbt_loaded_at
from joined j
left join {{ ref('dim_customer') }} dc on dc.customer_id = j.customer_id
left join {{ ref('dim_product') }}  dp on dp.product_id  = j.product_id

{% if is_incremental() %}
-- only lines (or orders) changed since the last build; >= so nothing on
-- the boundary is missed, delete+insert on order_item_id prevents dupes
where j.source_updated_at >= (
    select coalesce(max(source_updated_at), '1900-01-01'::timestamptz) from {{ this }}
)
{% endif %}
