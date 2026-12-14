# Data quality report

<!-- TODO before submitting: run sql/data_exploration.sql against the real source and
     replace every ___ with the count you found. Delete any row that turned out to be
     zero, and add any new problem you discover. Then delete this comment. -->

Source checked: Supabase `shop` schema, on ___ (date).
Queries used: `sql/data_exploration.sql`.

The rule throughout: staging keeps an exact copy of the source, and all fixing happens in the dbt `stg_*` models. That way any fix can be traced back to the raw value, and changing a rule only means re-running dbt.

| # | Table | Problem found | Rows affected | How it is handled | Where |
|---|---|---|---|---|---|
| 1 | customers | Emails with capital letters or spaces around them | ___ | `lower(trim(email))` | stg_customers |
| 2 | customers | Missing or invalid emails (no `@`, no domain) | ___ | Set to NULL. The customer is kept because their orders are still real | stg_customers |
| 3 | customers | Same email on more than one customer_id | ___ | Kept as separate customers, flagged with `is_duplicate_email`. Merging would mean guessing which account is right and moving their orders | stg_customers |
| 4 | customers | Names with stray spaces or mixed case ("  TUNDE", "smith ") | ___ | `initcap(trim())` | stg_customers |
| 5 | customers / addresses | Rows with NULL `updated_at` | ___ | The first pipeline run reads the whole table by primary key, so these rows still arrive. After that, only rows with an `updated_at` are picked up | src/main.py |
| 6 | orders | Status written many ways ("Delivered ", "SHIPPED", "canceled" vs "cancelled") and some NULL | ___ | Mapped to 7 standard values; anything unrecognised becomes `unknown`. The raw value is kept in `status_raw` | stg_orders |
| 7 | orders | Orders whose customer_id is not in customers | ___ | Kept, linked to the Unknown customer row so revenue totals stay complete | fct_order_items |
| 8 | order_items | Quantity zero or negative | ___ | Line excluded from the fact (`has_invalid_quantity`). A sale of -3 units can't be interpreted reliably | stg_order_items |
| 9 | order_items | Missing unit price | ___ | Falls back to the product's catalogue price | fct_order_items |
| 10 | order_items | Discount stored as a whole percent (15 instead of 0.15) | ___ | Values between 1 and 100 are divided by 100; impossible values (negative, over 100) become 0 | stg_order_items |
| 11 | products | Zero or negative unit price | ___ | Set to NULL | stg_products |
| 12 | products | Missing cost price | ___ | Left NULL, so margin is NULL for those lines rather than overstated | stg_products |
| 13 | products | category_id not in categories | ___ | Category shown as "Uncategorised" | dim_product |
| 14 | addresses | Country written different ways ("NG", "nigeria", "USA") | ___ | Standardised to one name per country | stg_addresses |
| 15 | addresses | City and state in mixed case with spaces | ___ | `initcap(trim())`; states not in the region seed get region "Unknown" | stg_addresses, dim_customer |
| 16 | payments | Method and status written many ways ("Card"/"card", "Bank Transfer"/"bank_transfer", "Success"/"completed") | ___ | Method lower-cased with underscores; status mapped to success / failed / pending / refunded / unknown | stg_payments |
| 17 | payments | Missing payment method | ___ | Labelled `unknown` | stg_payments |
| 18 | payments | Same transaction_ref on more than one payment | ___ | Kept, flagged with `is_duplicate_ref` | stg_payments |
| 19 | orders | `total_amount` doesn't match the sum of its lines | ___ | Not used. Revenue is always calculated from the lines | fct_order_items |

## Tests that guard these rules

- `accepted_values` on `order_status` and `payment_status` fail if a new spelling shows up that the mapping doesn't know.
- `relationships` from both facts to every dimension prove no fact row is orphaned.
- `assert_net_amount_valid` fails if any line has negative revenue or a discount bigger than the line.
- `assert_fact_matches_staging` fails if the incremental model ever skips a valid line.
