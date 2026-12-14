-- Calendar table, one row per day. date_sk is an integer like 20251231.

with days as (
    select d::date as full_date
    from generate_series('2018-01-01'::date, '2030-12-31'::date, interval '1 day') as d
)

select
    to_char(full_date, 'YYYYMMDD')::int              as date_sk,
    full_date,
    extract(year    from full_date)::int             as year,
    extract(quarter from full_date)::int             as quarter,
    extract(month   from full_date)::int             as month,
    trim(to_char(full_date, 'Month'))                as month_name,
    date_trunc('month', full_date)::date             as month_start,
    extract(isodow  from full_date)::int             as day_of_week,
    trim(to_char(full_date, 'Day'))                  as day_name,
    extract(isodow from full_date) in (6, 7)         as is_weekend
from days

union all

select -1, null, null, null, null, 'Unknown', null, null, 'Unknown', null
