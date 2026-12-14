with src as (
    select * from {{ source('staging', 'addresses') }}
)

select
    address_id,
    customer_id,
    lower({{ clean_text('address_type') }})          as address_type,
    {{ clean_text('address_line') }}                 as address_line,
    initcap({{ clean_text('city') }})                as city,
    initcap({{ clean_text('state') }})               as state,
    case
        when upper(trim(country)) in ('NG', 'NGA', 'NIGERIA')
            then 'Nigeria'
        when upper(trim(country)) in ('US', 'USA', 'U.S.A.', 'UNITED STATES', 'UNITED STATES OF AMERICA')
            then 'United States'
        when upper(trim(country)) in ('UK', 'GB', 'UNITED KINGDOM', 'GREAT BRITAIN')
            then 'United Kingdom'
        else initcap({{ clean_text('country') }})
    end                                              as country,
    {{ clean_text('postal_code') }}                  as postal_code,
    coalesce(is_default, false)                      as is_default,
    created_at,
    updated_at
from src
