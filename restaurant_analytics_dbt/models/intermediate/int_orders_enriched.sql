{{ config(materialized='table') }}

/*
    Enriched orders model - joins orders with payments and check details
    This is the foundation for revenue fact tables

    Customer Data Handling:
    - Customer info is obtained by joining Orders → Payments → Checks
    - For orders with split bills (0.7% of orders), only the FIRST check's customer is captured
    - The check_numbers field contains comma-separated check numbers (e.g., "105, 123, 124")
      but we don't parse it to avoid complexity
    - All orders (100%) are included for revenue - this only affects customer attribution
    - Future enhancement: Parse check_count to capture all customers on split bills

    Payment Status Filtering (2026-01-23):
    - Only CAPTURED payments are included (actual completed charges)
    - DENIED/PROCESSING/ERROR/etc. are excluded (failed attempts, not real charges)
    - Previously appeared as "duplicate charges" but were actually declined cards retried
    - Excluding them removes payment-count and tender-mix inflation
    - AUTHORIZED payments excluded (pending capture, not yet finalized)
*/

WITH orders AS (
    SELECT * FROM {{ ref('stg_toast__orders') }}
),

payments AS (
    SELECT * FROM {{ ref('stg_toast__payments') }}
),

checks AS (
    SELECT * FROM {{ ref('stg_toast__checks') }}
),

-- Get customer info from checks via payments (first check_id per order)
order_customer AS (
    SELECT DISTINCT ON (p.order_id, p.restaurant_id)
        p.order_id,
        p.restaurant_id,
        p.check_id,
        c.customer_id,
        c.customer_name,
        c.customer_phone,
        c.customer_email
    FROM payments p
    LEFT JOIN checks c
        ON p.check_id = c.check_id
        AND p.restaurant_id = c.restaurant_id
    WHERE p.refund_date IS NULL
      AND p.void_date IS NULL
      AND p.status = 'CAPTURED'
    ORDER BY p.order_id, p.restaurant_id, p.paid_at
),

-- Aggregate payments by order
payments_by_order AS (
    SELECT
        order_id,
        restaurant_id,
        location_slug,

        -- Payment totals
        SUM(amount) as total_payments,
        SUM(tip) as total_tips_from_payments,

        -- Payment method breakdown
        SUM(CASE WHEN payment_type = 'Credit' THEN amount ELSE 0 END) as credit_amount,
        SUM(CASE WHEN payment_type = 'Cash' THEN amount ELSE 0 END) as cash_amount,
        SUM(CASE WHEN payment_type = 'Other' THEN amount ELSE 0 END) as other_amount,
        SUM(CASE WHEN payment_type = 'Gift Card' THEN amount ELSE 0 END) as gift_card_amount,
        SUM(CASE WHEN payment_type = 'House Account' THEN amount ELSE 0 END) as house_account_amount,

        -- Payment counts
        COUNT(DISTINCT payment_id) as payment_count,
        COUNT(DISTINCT payment_type) as unique_payment_types

    FROM payments
    WHERE refund_date IS NULL
      AND void_date IS NULL
      AND status = 'CAPTURED'
    GROUP BY order_id, restaurant_id, location_slug
),

-- Join everything together
enriched AS (
    SELECT
        -- Identifiers
        o.restaurant_id,
        o.location_slug,
        o.location_name,
        o.order_id,
        o.order_number,

        -- Timestamps
        o.opened_at,
        o.paid_at,
        o.closed_at,
        DATE_TRUNC('hour', o.opened_at) as revenue_hour,
        DATE(o.opened_at) as revenue_date,
        EXTRACT(HOUR FROM o.opened_at) as hour_of_day,
        EXTRACT(DOW FROM o.opened_at) as day_of_week,
        DAYNAME(o.opened_at) as day_name,

        -- Order details
        o.check_numbers,
        o.guest_count,
        o.server,
        o.table_name,
        o.order_source,

        -- Revenue from orders table (primary source of truth)
        o.amount as order_amount,
        o.tax as order_tax,
        o.tip as order_tip,
        o.total as order_total,
        o.is_voided,

        -- Payment details
        p.total_payments,
        p.total_tips_from_payments,
        p.credit_amount,
        p.cash_amount,
        p.other_amount,
        p.gift_card_amount,
        p.house_account_amount,
        p.payment_count,
        p.unique_payment_types,

        -- Customer info (from checks via payments)
        oc.check_id,
        oc.customer_id,
        oc.customer_name,
        oc.customer_phone,
        oc.customer_email,

        -- Metadata
        o.ingested_at

    FROM orders o
    LEFT JOIN payments_by_order p
        ON o.order_id = p.order_id
        AND o.restaurant_id = p.restaurant_id
    LEFT JOIN order_customer oc
        ON o.order_id = oc.order_id
        AND o.restaurant_id = oc.restaurant_id

    WHERE NOT o.is_voided
)

SELECT * FROM enriched
