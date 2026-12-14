# Warehouse ERD (analytics schema)

This is the star schema dbt builds in the `analytics` schema. There are two fact tables, and they share the customer and date dimensions.

```mermaid
erDiagram
    DIM_CUSTOMER ||--o{ FCT_ORDER_ITEMS : "buys"
    DIM_PRODUCT  ||--o{ FCT_ORDER_ITEMS : "sold as"
    DIM_DATE     ||--o{ FCT_ORDER_ITEMS : "ordered on"
    DIM_CUSTOMER ||--o{ FCT_PAYMENTS : "pays"
    DIM_PAYMENT_METHOD ||--o{ FCT_PAYMENTS : "paid with"
    DIM_DATE     ||--o{ FCT_PAYMENTS : "paid on"

    FCT_ORDER_ITEMS {
        bigint order_item_id PK "grain: one order line"
        bigint order_id "degenerate dimension"
        text customer_sk FK
        text product_sk FK
        int order_date_sk FK
        timestamptz order_date
        text order_status
        int quantity
        numeric unit_price
        numeric discount_pct
        numeric gross_amount
        numeric discount_amount
        numeric net_amount
        numeric cost_amount
        numeric margin_amount
        boolean is_revenue_line
        timestamptz source_updated_at
    }

    FCT_PAYMENTS {
        bigint payment_id PK "grain: one payment attempt"
        bigint order_id
        text customer_sk FK
        text payment_method_sk FK
        int payment_date_sk FK
        text payment_status
        boolean is_successful
        numeric amount
        text transaction_ref
        boolean is_duplicate_ref
    }

    DIM_CUSTOMER {
        text customer_sk PK "md5(customer_id)"
        bigint customer_id "natural key"
        text full_name
        text email
        date signup_date
        boolean is_active
        text city
        text state
        text country
        text region "from seed state_region"
    }

    DIM_PRODUCT {
        text product_sk PK "md5(product_id)"
        bigint product_id "natural key"
        text sku
        text product_name
        text category_name
        numeric current_unit_price
        numeric current_cost_price
        boolean is_active
    }

    DIM_DATE {
        int date_sk PK "yyyymmdd"
        date full_date
        int year
        int quarter
        int month
        text month_name
        date month_start
        boolean is_weekend
    }

    DIM_PAYMENT_METHOD {
        text payment_method_sk PK
        text payment_method
        text payment_method_label
    }
```

## Grain

`fct_order_items`: one row is one product on one order (one row from `shop.order_items`). It's the lowest level the source has, so revenue can be rolled up by product, category, customer, region or month without any double counting.

`fct_payments`: one row is one payment attempt. An order can have several attempts (a failed card, then a successful transfer), so payments get their own fact. Putting them on the order-line fact would repeat each payment once per line.

## Design decisions

**Hashed surrogate keys.** Each dimension key is `md5(natural key)`. The same customer always gets the same key, so the incremental fact never has to be rebuilt when a dimension is rebuilt, and the two facts join to the dimensions the same way.

**An "Unknown" row in every dimension.** Some orders point to customers or products that don't exist in the source. Those facts are not dropped. They point to the Unknown row (`customer_id = -1`), so revenue still adds up and the `relationships` tests pass.

**SCD Type 1 for customers and products.** A customer's city and a product's price are overwritten with the latest value. The fact table stores the price actually charged on each line, so historical revenue stays correct even when the catalogue price changes. Type 2 history (a dbt snapshot) is the obvious next step and is listed under stretch goals in the README.

**Order status lives on the fact.** Status changes over time (pending, then shipped, then delivered). The fact is incremental on the later of the line's and the order's `updated_at`, so a status change on the order header refreshes all of its lines.
