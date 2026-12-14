-- =====================================================================
-- Business questions, answered from the analytics (star schema) layer.
--
-- Revenue definition used throughout:
--   net_amount = quantity * unit_price * (1 - discount_pct)
--   only lines where is_revenue_line = true (order not cancelled/returned)
--
-- After running each query against YOUR data, replace the
-- "Interpretation" line under it with one sentence about what you saw.
-- =====================================================================


-- ---------------------------------------------------------------------
-- Q1. Monthly revenue and change versus the previous month (CTE + LAG)
-- ---------------------------------------------------------------------
with monthly as (
    select
        d.month_start                          as month,
        sum(f.net_amount)                      as revenue,
        count(distinct f.order_id)             as orders
    from analytics.fct_order_items f
    join analytics.dim_date d on d.date_sk = f.order_date_sk
    where f.is_revenue_line
    group by d.month_start
)
select
    month,
    orders,
    round(revenue, 2)                                           as revenue,
    round(lag(revenue) over (order by month), 2)                as prev_month_revenue,
    round(revenue - lag(revenue) over (order by month), 2)      as change_amount,
    round(100.0 * (revenue - lag(revenue) over (order by month))
          / nullif(lag(revenue) over (order by month), 0), 1)   as change_pct
from monthly
order by month;
-- Interpretation: <e.g. Revenue peaked in ___ at ___; the biggest drop was ___ (___%).>


-- ---------------------------------------------------------------------
-- Q2. Top 5 products by revenue within each category (window ranking)
-- ---------------------------------------------------------------------
with product_revenue as (
    select
        p.category_name,
        p.product_name,
        p.sku,
        sum(f.net_amount)      as revenue,
        sum(f.quantity)        as units_sold
    from analytics.fct_order_items f
    join analytics.dim_product p on p.product_sk = f.product_sk
    where f.is_revenue_line
    group by p.category_name, p.product_name, p.sku
),
ranked as (
    select
        *,
        dense_rank() over (partition by category_name order by revenue desc) as rank_in_category
    from product_revenue
)
select category_name, rank_in_category, product_name, sku, units_sold, round(revenue, 2) as revenue
from ranked
where rank_in_category <= 5
order by category_name, rank_in_category;
-- Interpretation: <e.g. In ___ the top product alone brings in ___% of the category's top-5 revenue.>


-- ---------------------------------------------------------------------
-- Q3. Customer lifetime value and tier (NTILE into thirds)
--     Gold = top third by lifetime value, Silver = middle, Bronze = bottom
-- ---------------------------------------------------------------------
with clv as (
    select
        c.customer_id,
        c.full_name,
        c.region,
        count(distinct f.order_id)     as orders,
        sum(f.net_amount)              as lifetime_value,
        min(f.order_date)::date        as first_order,
        max(f.order_date)::date        as last_order
    from analytics.fct_order_items f
    join analytics.dim_customer c on c.customer_sk = f.customer_sk
    where f.is_revenue_line
      and c.customer_id <> -1                 -- leave out the Unknown customer
    group by c.customer_id, c.full_name, c.region
),
tiered as (
    select *, ntile(3) over (order by lifetime_value desc) as bucket
    from clv
)
select
    customer_id,
    full_name,
    region,
    orders,
    round(lifetime_value, 2) as lifetime_value,
    case bucket when 1 then 'Gold' when 2 then 'Silver' else 'Bronze' end as tier,
    first_order,
    last_order
from tiered
order by lifetime_value desc;

-- Tier summary (handy for the demo)
with clv as (
    select f.customer_sk, sum(f.net_amount) as lifetime_value
    from analytics.fct_order_items f
    join analytics.dim_customer c on c.customer_sk = f.customer_sk
    where f.is_revenue_line and c.customer_id <> -1
    group by f.customer_sk
),
tiered as (
    select *, case ntile(3) over (order by lifetime_value desc)
                  when 1 then 'Gold' when 2 then 'Silver' else 'Bronze' end as tier
    from clv
)
select tier,
       count(*)                                                  as customers,
       round(sum(lifetime_value), 2)                             as total_value,
       round(100.0 * sum(lifetime_value) / sum(sum(lifetime_value)) over (), 1) as pct_of_revenue,
       round(avg(lifetime_value), 2)                             as avg_value
from tiered
group by tier
order by min(case tier when 'Gold' then 1 when 'Silver' then 2 else 3 end);
-- Interpretation: <e.g. Gold customers are a third of buyers but ___% of revenue.>


-- ---------------------------------------------------------------------
-- Q4. Payment success rate by payment method
--     success rate = successful attempts / all attempts
-- ---------------------------------------------------------------------
select
    pm.payment_method_label                                       as payment_method,
    count(*)                                                      as attempts,
    count(*) filter (where p.is_successful)                       as successful,
    count(*) filter (where p.payment_status = 'failed')           as failed,
    round(100.0 * count(*) filter (where p.is_successful) / count(*), 1) as success_rate_pct
from analytics.fct_payments p
join analytics.dim_payment_method pm on pm.payment_method_sk = p.payment_method_sk
group by pm.payment_method_label
order by success_rate_pct desc;
-- Interpretation: <e.g. ___ has the best success rate (___%); ___ fails most often.>


-- ---------------------------------------------------------------------
-- Q5. New versus returning customers each month
--     New = the customer's first ever order is in that month
--     Returning = they had ordered in an earlier month
-- ---------------------------------------------------------------------
with customer_months as (
    select distinct
        f.customer_sk,
        date_trunc('month', f.order_date)::date as order_month
    from analytics.fct_order_items f
    join analytics.dim_customer c on c.customer_sk = f.customer_sk
    where f.order_status <> 'cancelled'
      and c.customer_id <> -1
      and f.order_date is not null
),
first_month as (
    select customer_sk, min(order_month) as first_order_month
    from customer_months
    group by customer_sk
)
select
    cm.order_month                                                           as month,
    count(*) filter (where cm.order_month = fm.first_order_month)            as new_customers,
    count(*) filter (where cm.order_month > fm.first_order_month)            as returning_customers,
    count(*)                                                                 as active_customers,
    round(100.0 * count(*) filter (where cm.order_month > fm.first_order_month)
          / count(*), 1)                                                     as returning_pct
from customer_months cm
join first_month fm on fm.customer_sk = cm.customer_sk
group by cm.order_month
order by cm.order_month;
-- Interpretation: <e.g. Returning customers grew from ___% to ___% of active buyers over the period.>
