-- Every valid order line in staging (with a known order) should be in the fact.
-- Catches incremental logic that silently skips rows.
select i.order_item_id
from {{ ref('stg_order_items') }} i
join {{ ref('stg_orders') }} o on o.order_id = i.order_id
left join {{ ref('fct_order_items') }} f on f.order_item_id = i.order_item_id
where not i.has_invalid_quantity
  and f.order_item_id is null
