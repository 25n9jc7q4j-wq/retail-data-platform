-- =====================================================================
-- Day 1 exploration of the SOURCE database (read-only, schema shop).
-- Run these in DBeaver / pgAdmin / psql against Supabase BEFORE building.
-- Copy the numbers you find into docs/data_quality.md.
-- =====================================================================

-- 1. Row counts and updated_at coverage per table
select 'categories'  as tbl, count(*) as total_rows, count(*) filter (where updated_at is null) as null_updated_at, min(updated_at), max(updated_at) from shop.categories
union all select 'customers',   count(*), count(*) filter (where updated_at is null), min(updated_at), max(updated_at) from shop.customers
union all select 'addresses',   count(*), count(*) filter (where updated_at is null), min(updated_at), max(updated_at) from shop.addresses
union all select 'products',    count(*), count(*) filter (where updated_at is null), min(updated_at), max(updated_at) from shop.products
union all select 'orders',      count(*), count(*) filter (where updated_at is null), min(updated_at), max(updated_at) from shop.orders
union all select 'order_items', count(*), count(*) filter (where updated_at is null), min(updated_at), max(updated_at) from shop.order_items
union all select 'payments',    count(*), count(*) filter (where updated_at is null), min(updated_at), max(updated_at) from shop.payments;

-- 2. Customers: missing / badly formatted / duplicate emails, names with stray spaces
select
    count(*)                                                                     as customers,
    count(*) filter (where email is null or trim(email) = '')                    as missing_email,
    count(*) filter (where email is not null and email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') as bad_email_format,
    count(*) filter (where email <> lower(trim(email)))                          as email_case_or_spaces,
    count(*) filter (where first_name <> trim(first_name) or last_name <> trim(last_name)) as names_with_spaces,
    count(*) filter (where first_name is null)                                   as missing_first_name,
    count(*) filter (where signup_date > current_date)                           as future_signup
from shop.customers;

select lower(trim(email)) as email, count(*) as customer_ids
from shop.customers
where email is not null
group by 1 having count(*) > 1
order by 2 desc limit 20;

-- 3. Inconsistent text values
select status, count(*) from shop.orders group by 1 order by 2 desc;
select payment_method, count(*) from shop.payments group by 1 order by 2 desc;
select payment_status, count(*) from shop.payments group by 1 order by 2 desc;
select address_type, count(*) from shop.addresses group by 1 order by 2 desc;
select country, count(*) from shop.addresses group by 1 order by 2 desc;
select state, count(*) from shop.addresses group by 1 order by 2 desc;   -- compare with dbt_project/seeds/state_region.csv

-- 4. Invalid numbers
select
    count(*) filter (where unit_price <= 0)        as products_bad_price,
    count(*) filter (where unit_price is null)     as products_null_price,
    count(*) filter (where cost_price < 0 or cost_price is null) as products_bad_cost,
    count(*) filter (where cost_price > unit_price) as cost_above_price
from shop.products;

select
    count(*) filter (where quantity is null or quantity <= 0)        as bad_quantity,
    count(*) filter (where unit_price is null or unit_price <= 0)    as bad_unit_price,
    count(*) filter (where discount_pct < 0)                         as negative_discount,
    count(*) filter (where discount_pct > 1 and discount_pct <= 100) as discount_as_whole_percent,
    count(*) filter (where discount_pct > 100)                       as impossible_discount
from shop.order_items;

select count(*) filter (where amount <= 0 or amount is null) as bad_payment_amount from shop.payments;

-- 5. Broken relationships (orphans)
select count(*) as orders_unknown_customer
from shop.orders o left join shop.customers c on c.customer_id = o.customer_id
where c.customer_id is null;

select count(*) as items_unknown_order
from shop.order_items i left join shop.orders o on o.order_id = i.order_id
where o.order_id is null;

select count(*) as items_unknown_product
from shop.order_items i left join shop.products p on p.product_id = i.product_id
where p.product_id is null;

select count(*) as products_unknown_category
from shop.products p left join shop.categories c on c.category_id = p.category_id
where c.category_id is null;

-- 6. Duplicates
select transaction_ref, count(*) from shop.payments
where transaction_ref is not null group by 1 having count(*) > 1 order by 2 desc limit 20;

select order_id, product_id, count(*) from shop.order_items
group by 1, 2 having count(*) > 1 order by 3 desc limit 20;

-- 7. Does order total_amount match the sum of its lines?
select count(*) as orders_total_mismatch
from shop.orders o
join (select order_id, sum(quantity * unit_price * (1 - coalesce(discount_pct, 0))) as line_total
      from shop.order_items group by 1) l on l.order_id = o.order_id
where abs(o.total_amount - l.line_total) > 1;
