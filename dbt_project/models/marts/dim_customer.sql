-- One row per customer, with the location of their main address.
-- SCD Type 1: when a customer moves, the row is overwritten (see README).

with customers as (
    select * from {{ ref('stg_customers') }}
),

ranked_addresses as (
    select
        *,
        row_number() over (
            partition by customer_id
            order by is_default desc,
                     (address_type = 'shipping') desc,
                     updated_at desc nulls last,
                     address_id desc
        ) as rn
    from {{ ref('stg_addresses') }}
),

main_address as (
    select * from ranked_addresses where rn = 1
),

regions as (
    select lower(trim(country)) as country_key, lower(trim(state)) as state_key, region
    from {{ ref('state_region') }}
),

final as (
    select
        {{ surrogate_key(['c.customer_id']) }}       as customer_sk,
        c.customer_id,
        c.first_name,
        c.last_name,
        concat_ws(' ', c.first_name, c.last_name)    as full_name,
        c.email,
        c.phone,
        c.signup_date,
        c.is_active,
        c.is_duplicate_email,
        a.city,
        a.state,
        a.country,
        coalesce(r.region, 'Unknown')                as region,
        c.updated_at                                 as source_updated_at
    from customers c
    left join main_address a on a.customer_id = c.customer_id
    left join regions r
           on r.state_key = lower(a.state)
          and r.country_key = lower(a.country)
)

select * from final

union all

-- "Unknown" member: facts whose customer is missing point here
select
    {{ unknown_key() }}, -1, 'Unknown', 'Customer', 'Unknown Customer',
    null, null, null::date, false, false,
    null, null, null, 'Unknown', null::timestamptz
