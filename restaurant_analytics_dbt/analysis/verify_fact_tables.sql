-- Comprehensive Fact Table Verification Queries
-- Run these in MotherDuck after building to validate your fact tables

-- ============================================================================
-- 1. ROW COUNT CHECK - Do fact tables have reasonable row counts?
-- ============================================================================

SELECT
    'stg_toast__orders' as table_name,
    COUNT(*) as row_count,
    MIN(opened_at) as min_date,
    MAX(opened_at) as max_date
FROM {{ ref('stg_toast__orders') }}

UNION ALL

SELECT
    'int_orders_enriched',
    COUNT(*),
    MIN(opened_at),
    MAX(opened_at)
FROM {{ ref('int_orders_enriched') }}

UNION ALL

SELECT
    'fct_revenue_hourly',
    COUNT(*),
    MIN(revenue_hour),
    MAX(revenue_hour)
FROM {{ ref('fct_revenue_hourly') }}

UNION ALL

SELECT
    'fct_revenue_daily',
    COUNT(*),
    MIN(revenue_date),
    MAX(revenue_date)
FROM {{ ref('fct_revenue_daily') }}

UNION ALL

SELECT
    'fct_product_mix_daily',
    COUNT(*),
    MIN(revenue_date),
    MAX(revenue_date)
FROM {{ ref('fct_product_mix_daily') }}

UNION ALL

SELECT
    'fct_customer_orders',
    COUNT(*),
    MIN(order_date),
    MAX(order_date)
FROM {{ ref('fct_customer_orders') }}

UNION ALL

SELECT
    'fct_labor_daily',
    COUNT(*),
    MIN(shift_date),
    MAX(shift_date)
FROM {{ ref('fct_labor_daily') }}

UNION ALL

SELECT
    'fct_payment_methods_daily',
    COUNT(*),
    MIN(payment_date),
    MAX(payment_date)
FROM {{ ref('fct_payment_methods_daily') }};


-- ============================================================================
-- 2. REVENUE RECONCILIATION - Do all tables report the same total revenue?
-- ============================================================================

WITH revenue_sources AS (
    SELECT
        'stg_toast__orders' as source,
        ROUND(SUM(total), 2) as total_revenue,
        COUNT(*) as record_count
    FROM {{ ref('stg_toast__orders') }}
    WHERE NOT is_voided

    UNION ALL

    SELECT
        'int_orders_enriched',
        ROUND(SUM(order_total), 2),
        COUNT(*)
    FROM {{ ref('int_orders_enriched') }}

    UNION ALL

    SELECT
        'fct_revenue_hourly',
        ROUND(SUM(total_revenue), 2),
        SUM(order_count)
    FROM {{ ref('fct_revenue_hourly') }}

    UNION ALL

    SELECT
        'fct_revenue_daily',
        ROUND(SUM(total_revenue), 2),
        SUM(order_count)
    FROM {{ ref('fct_revenue_daily') }}
)
SELECT
    *,
    total_revenue - LAG(total_revenue) OVER (ORDER BY source) as variance_from_previous
FROM revenue_sources;


-- ============================================================================
-- 3. ORDER COUNT RECONCILIATION - Do order counts match?
-- ============================================================================

SELECT
    'Staging Orders' as source,
    COUNT(*) as order_count
FROM {{ ref('stg_toast__orders') }}
WHERE NOT is_voided

UNION ALL

SELECT
    'Enriched Orders',
    COUNT(*)
FROM {{ ref('int_orders_enriched') }}

UNION ALL

SELECT
    'Revenue Hourly (summed)',
    SUM(order_count)
FROM {{ ref('fct_revenue_hourly') }}

UNION ALL

SELECT
    'Revenue Daily (summed)',
    SUM(order_count)
FROM {{ ref('fct_revenue_daily') }};


-- ============================================================================
-- 4. CHECK NULL VALUES - Are there unexpected nulls in key fields?
-- ============================================================================

SELECT
    'int_orders_enriched' as table_name,
    'order_id' as column_name,
    COUNT(*) as null_count
FROM {{ ref('int_orders_enriched') }}
WHERE order_id IS NULL

UNION ALL

SELECT
    'int_orders_enriched',
    'order_total',
    COUNT(*)
FROM {{ ref('int_orders_enriched') }}
WHERE order_total IS NULL

UNION ALL

SELECT
    'int_orders_enriched',
    'customer_id',
    COUNT(*)
FROM {{ ref('int_orders_enriched') }}
WHERE customer_id IS NULL

UNION ALL

SELECT
    'int_orders_enriched',
    'check_id',
    COUNT(*)
FROM {{ ref('int_orders_enriched') }}
WHERE check_id IS NULL;


-- ============================================================================
-- 5. CUSTOMER DATA VALIDATION - Is customer capture rate correct?
-- ============================================================================

SELECT
    COUNT(*) as total_orders,
    COUNT(customer_id) as orders_with_customer,
    COUNT(check_id) as orders_with_check_id,
    ROUND(COUNT(customer_id) * 100.0 / COUNT(*), 2) as customer_capture_pct,
    ROUND(COUNT(check_id) * 100.0 / COUNT(*), 2) as check_id_coverage_pct
FROM {{ ref('int_orders_enriched') }};


-- ============================================================================
-- 6. CHANNEL BREAKDOWN VALIDATION - Do order_source values match raw data?
-- ============================================================================

-- From staging
SELECT
    'Staging' as source,
    order_source,
    COUNT(*) as order_count,
    ROUND(SUM(total), 2) as revenue
FROM {{ ref('stg_toast__orders') }}
WHERE NOT is_voided
GROUP BY order_source
ORDER BY order_count DESC

UNION ALL

-- From enriched
SELECT
    'Enriched',
    order_source,
    COUNT(*),
    ROUND(SUM(order_total), 2)
FROM {{ ref('int_orders_enriched') }}
GROUP BY order_source
ORDER BY order_count DESC;


-- ============================================================================
-- 7. HOURLY vs DAILY ROLLUP - Does daily sum to hourly?
-- ============================================================================

WITH hourly_totals AS (
    SELECT
        revenue_date,
        SUM(order_count) as hourly_order_count,
        ROUND(SUM(total_revenue), 2) as hourly_total_revenue
    FROM {{ ref('fct_revenue_hourly') }}
    GROUP BY revenue_date
),
daily_totals AS (
    SELECT
        revenue_date,
        SUM(order_count) as daily_order_count,
        ROUND(SUM(total_revenue), 2) as daily_total_revenue
    FROM {{ ref('fct_revenue_daily') }}
    GROUP BY revenue_date
)
SELECT
    h.revenue_date,
    h.hourly_order_count,
    d.daily_order_count,
    h.hourly_order_count - d.daily_order_count as order_variance,
    h.hourly_total_revenue,
    d.daily_total_revenue,
    h.hourly_total_revenue - d.daily_total_revenue as revenue_variance
FROM hourly_totals h
JOIN daily_totals d ON h.revenue_date = d.revenue_date
WHERE ABS(h.hourly_order_count - d.daily_order_count) > 0
   OR ABS(h.hourly_total_revenue - d.daily_total_revenue) > 0.01
ORDER BY h.revenue_date DESC
LIMIT 10;


-- ============================================================================
-- 8. PAYMENT TOTALS - Do payment aggregations match orders?
-- ============================================================================

SELECT
    'From Orders' as source,
    ROUND(SUM(order_total), 2) as total,
    ROUND(SUM(order_tip), 2) as tips
FROM {{ ref('int_orders_enriched') }}

UNION ALL

SELECT
    'From Payments (aggregated)',
    ROUND(SUM(total_payments), 2),
    ROUND(SUM(total_tips_from_payments), 2)
FROM {{ ref('int_orders_enriched') }}
WHERE total_payments IS NOT NULL;


-- ============================================================================
-- 9. SAMPLE DATA CHECK - View actual records to spot-check
-- ============================================================================

SELECT
    order_id,
    order_number,
    restaurant_id,
    location_slug,
    opened_at,
    order_total,
    order_source,
    check_id,
    customer_id,
    total_payments,
    payment_count
FROM {{ ref('int_orders_enriched') }}
ORDER BY opened_at DESC
LIMIT 20;


-- ============================================================================
-- 10. DATA QUALITY CHECKS - Find anomalies
-- ============================================================================

-- Negative revenue
SELECT
    'Negative Revenue' as issue,
    COUNT(*) as count
FROM {{ ref('int_orders_enriched') }}
WHERE order_total < 0

UNION ALL

-- Orders with zero total
SELECT
    'Zero Total Orders',
    COUNT(*)
FROM {{ ref('int_orders_enriched') }}
WHERE order_total = 0

UNION ALL

-- Future dates
SELECT
    'Future Dates',
    COUNT(*)
FROM {{ ref('int_orders_enriched') }}
WHERE opened_at > CURRENT_TIMESTAMP

UNION ALL

-- Orders with payments > order total (by more than $1)
SELECT
    'Payment > Order (variance > $1)',
    COUNT(*)
FROM {{ ref('int_orders_enriched') }}
WHERE total_payments IS NOT NULL
  AND total_payments - order_total > 1;
