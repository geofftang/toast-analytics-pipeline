/*
    Test: Revenue Reconciliation
    Ensures fct_revenue_daily totals match fct_revenue_hourly rollups

    Fails if daily totals don't match hourly aggregations (data quality issue)
*/

WITH hourly_rollup AS (
    SELECT
        restaurant_id,
        location_slug,
        revenue_date,
        SUM(total_revenue) as hourly_total_revenue,
        SUM(order_count) as hourly_order_count
    FROM {{ ref('fct_revenue_hourly') }}
    GROUP BY restaurant_id, location_slug, revenue_date
),

daily_totals AS (
    SELECT
        restaurant_id,
        location_slug,
        revenue_date,
        total_revenue as daily_total_revenue,
        order_count as daily_order_count
    FROM {{ ref('fct_revenue_daily') }}
),

variance AS (
    SELECT
        h.restaurant_id,
        h.location_slug,
        h.revenue_date,
        h.hourly_total_revenue,
        d.daily_total_revenue,
        ABS(h.hourly_total_revenue - d.daily_total_revenue) as revenue_variance,
        h.hourly_order_count,
        d.daily_order_count,
        ABS(h.hourly_order_count - d.daily_order_count) as order_count_variance
    FROM hourly_rollup h
    FULL OUTER JOIN daily_totals d
        ON h.restaurant_id = d.restaurant_id
        AND h.location_slug = d.location_slug
        AND h.revenue_date = d.revenue_date
)

-- Fail if variance > $0.01 (allow for rounding)
SELECT *
FROM variance
WHERE revenue_variance > 0.01
   OR order_count_variance > 0
