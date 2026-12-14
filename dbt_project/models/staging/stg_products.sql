select
    product_id,
    category_id,
    upper({{ clean_text('sku') }})                         as sku,
    {{ clean_text('product_name') }}                       as product_name,
    -- prices must be positive; anything else is treated as unknown
    case when unit_price > 0 then unit_price end           as unit_price,
    case when cost_price >= 0 then cost_price end          as cost_price,
    coalesce(is_active, false)                             as is_active,
    created_at,
    updated_at
from {{ source('staging', 'products') }}
