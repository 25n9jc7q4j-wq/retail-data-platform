select
    order_id,
    customer_id,
    shipping_address_id,
    order_date,
    lower(trim(status))                                      as status_raw,
    case lower(trim(status))
        when 'pending'     then 'pending'
        when 'processing'  then 'processing'
        when 'shipped'     then 'shipped'
        when 'delivered'   then 'delivered'
        when 'completed'   then 'delivered'
        when 'complete'    then 'delivered'
        when 'cancelled'   then 'cancelled'
        when 'canceled'    then 'cancelled'
        when 'returned'    then 'returned'
        when 'refunded'    then 'returned'
        else 'unknown'
    end                                                      as order_status,
    case when total_amount >= 0 then total_amount end        as total_amount,
    created_at,
    updated_at
from {{ source('staging', 'orders') }}
