with src as (
    select * from {{ source('staging', 'customers') }}
),

cleaned as (
    select
        customer_id,
        initcap({{ clean_text('first_name') }})                     as first_name,
        initcap({{ clean_text('last_name') }})                      as last_name,
        lower({{ clean_text('email') }})                            as email_raw,
        nullif(regexp_replace(phone, '[^0-9+]', '', 'g'), '')       as phone,
        case when signup_date <= current_date then signup_date end  as signup_date,
        coalesce(is_active, false)                                  as is_active,
        created_at,
        updated_at
    from src
)

select
    customer_id,
    first_name,
    last_name,
    -- keep only emails that look like name@domain.tld
    case when email_raw ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then email_raw end as email,
    phone,
    signup_date,
    is_active,
    -- same email on more than one customer_id = probable duplicate account
    (email_raw is not null
     and count(*) over (partition by email_raw) > 1)                as is_duplicate_email,
    created_at,
    updated_at
from cleaned
