-- One row per product with its category name. SCD Type 1 (current price).

with products as (
    select * from {{ ref('stg_products') }}
),

categories as (
    select * from {{ ref('stg_categories') }}
)

select
    {{ surrogate_key(['p.product_id']) }}            as product_sk,
    p.product_id,
    p.sku,
    p.product_name,
    p.category_id,
    coalesce(c.category_name, 'Uncategorised')       as category_name,
    p.unit_price                                     as current_unit_price,
    p.cost_price                                     as current_cost_price,
    p.is_active,
    p.updated_at                                     as source_updated_at
from products p
left join categories c on c.category_id = p.category_id

union all

select
    {{ unknown_key() }}, -1, null, 'Unknown Product', null, 'Uncategorised',
    null, null, false, null::timestamptz
