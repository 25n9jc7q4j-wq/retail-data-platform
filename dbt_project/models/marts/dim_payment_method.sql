select distinct
    {{ surrogate_key(['payment_method']) }}           as payment_method_sk,
    payment_method,
    initcap(replace(payment_method, '_', ' '))        as payment_method_label
from {{ ref('stg_payments') }}
