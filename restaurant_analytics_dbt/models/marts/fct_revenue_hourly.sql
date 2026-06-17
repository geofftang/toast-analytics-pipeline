{{ config(materialized='table') }}

/*
    Hourly revenue fact table
    Grain: restaurant_id, location_slug, revenue_hour

    Use this for:
    - Hourly sales trends
    - Daypart analysis (breakfast/lunch/dinner)
    - Peak hour identification
    - Labor scheduling optimization
*/

WITH orders_enriched AS (
    SELECT * FROM {{ ref('int_orders_enriched') }}
),

locations AS (
    SELECT * FROM {{ ref('location_mapping') }}
),

hourly_revenue AS (
    SELECT
        -- Dimensions
        o.restaurant_id,
        o.location_slug,
        COALESCE(l.location_name, CAST(o.location_name AS VARCHAR)) as location_name,
        o.revenue_hour,
        o.revenue_date,
        o.hour_of_day,
        o.day_of_week,
        o.day_name,

        -- Order counts
        COUNT(DISTINCT o.order_id) as order_count,
        COUNT(DISTINCT o.check_id) as check_count,
        COUNT(DISTINCT o.customer_id) as unique_customers,
        SUM(o.guest_count) as total_guests,

        -- Revenue metrics (from orders table - order_source of truth)
        ROUND(SUM(o.order_amount), 2) as gross_revenue,
        ROUND(SUM(o.order_tax), 2) as total_tax,
        ROUND(SUM(o.order_tip), 2) as total_tips,
        ROUND(SUM(o.order_total), 2) as total_revenue,

        -- Average metrics
        ROUND(AVG(o.order_total), 2) as avg_check_size,
        ROUND(AVG(o.guest_count), 2) as avg_party_size,
        ROUND(AVG(o.order_tip), 2) as avg_tip_per_order,

        -- Payment method breakdown
        ROUND(SUM(o.credit_amount), 2) as credit_revenue,
        ROUND(SUM(o.cash_amount), 2) as cash_revenue,
        ROUND(SUM(o.other_amount), 2) as other_revenue,
        ROUND(SUM(o.gift_card_amount), 2) as gift_card_revenue,

        -- Payment stats
        SUM(o.payment_count) as total_payments,
        ROUND(AVG(o.payment_count), 1) as avg_payments_per_order,

        -- Channel breakdown (4 buckets: branded online, other online, POS, API)
        COUNT(DISTINCT CASE WHEN o.order_source = 'Branded Online Ordering' THEN o.order_id END) as branded_online_orders,
        COUNT(DISTINCT CASE WHEN o.order_source NOT IN ('In Store', 'API', 'Branded Online Ordering') THEN o.order_id END) as other_online_orders,
        COUNT(DISTINCT CASE WHEN o.order_source = 'In Store' THEN o.order_id END) as pos_orders,
        COUNT(DISTINCT CASE WHEN o.order_source = 'API' THEN o.order_id END) as api_orders,
        ROUND(SUM(CASE WHEN o.order_source = 'Branded Online Ordering' THEN o.order_total ELSE 0 END), 2) as branded_online_revenue,
        ROUND(SUM(CASE WHEN o.order_source NOT IN ('In Store', 'API', 'Branded Online Ordering') THEN o.order_total ELSE 0 END), 2) as other_online_revenue,
        ROUND(SUM(CASE WHEN o.order_source = 'In Store' THEN o.order_total ELSE 0 END), 2) as pos_revenue,
        ROUND(SUM(CASE WHEN o.order_source = 'API' THEN o.order_total ELSE 0 END), 2) as api_revenue,

        -- Data quality
        MIN(o.opened_at) as earliest_order_time,
        MAX(o.opened_at) as latest_order_time

    FROM orders_enriched o
    LEFT JOIN locations l
        ON CAST(o.location_name AS VARCHAR) = l.location_id
        AND o.restaurant_id = l.restaurant_id
    GROUP BY
        o.restaurant_id,
        o.location_slug,
        COALESCE(l.location_name, CAST(o.location_name AS VARCHAR)),
        o.revenue_hour,
        o.revenue_date,
        o.hour_of_day,
        o.day_of_week,
        o.day_name
)

SELECT * FROM hourly_revenue
