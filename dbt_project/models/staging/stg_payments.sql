with src as (
    select * from {{ source('staging', 'payments') }}
)

select
    payment_id,
    order_id,
    coalesce(
        nullif(regexp_replace(lower(trim(payment_method)), '[\s-]+', '_', 'g'), ''),
        'unknown'
    )                                                        as payment_method,
    lower(trim(payment_status))                              as payment_status_raw,
    case lower(trim(payment_status))
        when 'success'     then 'success'
        when 'successful'  then 'success'
        when 'completed'   then 'success'
        when 'paid'        then 'success'
        when 'failed'      then 'failed'
        when 'declined'    then 'failed'
        when 'error'       then 'failed'
        when 'pending'     then 'pending'
        when 'refunded'    then 'refunded'
        else 'unknown'
    end                                                      as payment_status,
    case when amount > 0 then amount end                     as amount,
    {{ clean_text('transaction_ref') }}                      as transaction_ref,
    (transaction_ref is not null
     and count(*) over (partition by trim(transaction_ref)) > 1) as is_duplicate_ref,
    paid_at,
    created_at,
    updated_at
from src
