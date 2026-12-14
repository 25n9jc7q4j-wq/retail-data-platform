-- Fails if any sale line has a negative net amount or a discount bigger than the line.
select order_item_id, gross_amount, discount_amount, net_amount
from {{ ref('fct_order_items') }}
where net_amount < 0
   or discount_amount > gross_amount
