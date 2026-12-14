-- GRAIN: one row per payment attempt.

with payments as (
    select * from {{ ref('stg_payments') }}
),

orders as (
    select order_id, customer_id from {{ ref('stg_orders') }}
)

select
    p.payment_id,
    p.order_id,
    coalesce(dc.customer_sk, {{ unknown_key() }})                      as customer_sk,
    pm.payment_method_sk,
    p.payment_method,
    coalesce(to_char(coalesce(p.paid_at, p.created_at), 'YYYYMMDD')::int, -1) as payment_date_sk,
    p.payment_status,
    p.payment_status = 'success'                                       as is_successful,
    p.amount,
    p.transaction_ref,
    p.is_duplicate_ref,
    coalesce(p.paid_at, p.created_at)                                  as paid_at
from payments p
left join orders o on o.order_id = p.order_id
left join {{ ref('dim_customer') }} dc on dc.customer_id = o.customer_id
left join {{ ref('dim_payment_method') }} pm on pm.payment_method = p.payment_method
