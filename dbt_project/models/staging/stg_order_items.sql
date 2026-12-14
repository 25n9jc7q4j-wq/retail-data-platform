select
    order_item_id,
    order_id,
    product_id,
    case when quantity > 0 then quantity end                 as quantity,
    case when unit_price > 0 then unit_price end             as unit_price,
    -- discount should be a fraction (0.10 = 10%). Some rows store it as a
    -- whole percent (10), so those are divided by 100. Impossible values -> 0.
    case
        when discount_pct is null                then 0
        when discount_pct between 0 and 1        then discount_pct
        when discount_pct > 1 and discount_pct <= 100 then discount_pct / 100.0
        else 0
    end                                                      as discount_pct,
    discount_pct                                             as discount_pct_raw,
    (quantity is null or quantity <= 0)                      as has_invalid_quantity,
    created_at,
    updated_at
from {{ source('staging', 'order_items') }}
