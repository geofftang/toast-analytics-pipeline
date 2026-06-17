{{ config(materialized='table') }}

/*
    Daily revenue fact table - rollup from hourly
    Grain: restaurant_id, location_slug, revenue_date

    Use this for:
    - Daily revenue trends
    - Week-over-week comparisons
    - Monthly reporting
    - Faster queries than hourly table
*/

WITH hourly_revenue AS (
    SELECT * FROM {{ ref('fct_revenue_hourly') }}
),

daily_revenue AS (
    SELECT
        -- Dimensions
        h.restaurant_id,
        h.location_slug,
        h.location_name,
        h.revenue_date,
        h.day_of_week,
        h.day_name,

        -- Order counts
        SUM(h.order_count) as order_count,
        SUM(h.check_count) as check_count,
        -- Sum of per-hour unique counts; overcounts customers who visit across multiple hours.
        -- For true daily uniques, query int_orders_enriched at the daily grain.
        SUM(h.unique_customers) as unique_customer_visits,
        SUM(h.total_guests) as total_guests,

        -- Revenue metrics
        ROUND(SUM(h.gross_revenue), 2) as gross_revenue,
        ROUND(SUM(h.total_tax), 2) as total_tax,
        ROUND(SUM(h.total_tips), 2) as total_tips,
        ROUND(SUM(h.total_revenue), 2) as total_revenue,

        -- Average metrics (weighted — divides sums to avoid avg-of-averages across hours)
        ROUND(SUM(h.total_revenue) / NULLIF(SUM(h.order_count), 0), 2) as avg_check_size,
        ROUND(SUM(h.total_guests)  / NULLIF(SUM(h.order_count), 0), 2) as avg_party_size,
        ROUND(SUM(h.total_tips)    / NULLIF(SUM(h.order_count), 0), 2) as avg_tip_per_order,

        -- Payment method breakdown
        ROUND(SUM(h.credit_revenue), 2) as credit_revenue,
        ROUND(SUM(h.cash_revenue), 2) as cash_revenue,
        ROUND(SUM(h.other_revenue), 2) as other_revenue,
        ROUND(SUM(h.gift_card_revenue), 2) as gift_card_revenue,

        -- Payment stats
        SUM(h.total_payments) as total_payments,
        ROUND(SUM(h.total_payments) / NULLIF(SUM(h.order_count), 0), 1) as avg_payments_per_order,

        -- Channel breakdown
        SUM(h.branded_online_orders) as branded_online_orders,
        SUM(h.other_online_orders) as other_online_orders,
        SUM(h.pos_orders) as pos_orders,
        SUM(h.api_orders) as api_orders,
        ROUND(SUM(h.branded_online_revenue), 2) as branded_online_revenue,
        ROUND(SUM(h.other_online_revenue), 2) as other_online_revenue,
        ROUND(SUM(h.pos_revenue), 2) as pos_revenue,
        ROUND(SUM(h.api_revenue), 2) as api_revenue,

        -- Daypart breakdown (calculated from hourly data)
        SUM(CASE WHEN h.hour_of_day BETWEEN 5 AND 10 THEN h.order_count ELSE 0 END) as breakfast_orders,
        SUM(CASE WHEN h.hour_of_day BETWEEN 11 AND 14 THEN h.order_count ELSE 0 END) as lunch_orders,
        SUM(CASE WHEN h.hour_of_day BETWEEN 15 AND 21 THEN h.order_count ELSE 0 END) as dinner_orders,

        ROUND(SUM(CASE WHEN h.hour_of_day BETWEEN 5 AND 10 THEN h.total_revenue ELSE 0 END), 2) as breakfast_revenue,
        ROUND(SUM(CASE WHEN h.hour_of_day BETWEEN 11 AND 14 THEN h.total_revenue ELSE 0 END), 2) as lunch_revenue,
        ROUND(SUM(CASE WHEN h.hour_of_day BETWEEN 15 AND 21 THEN h.total_revenue ELSE 0 END), 2) as dinner_revenue,

        -- Peak hour identification
        MAX(h.order_count) as peak_hour_orders,
        MAX(h.total_revenue) as peak_hour_revenue,

        -- Data quality
        MIN(h.earliest_order_time) as first_order_time,
        MAX(h.latest_order_time) as last_order_time

    FROM hourly_revenue h
    GROUP BY
        h.restaurant_id,
        h.location_slug,
        h.location_name,
        h.revenue_date,
        h.day_of_week,
        h.day_name
)

SELECT * FROM daily_revenue
