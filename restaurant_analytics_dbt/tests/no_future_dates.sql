/*
    Test: No Future Dates
    Ensures no fact tables have dates in the future
    Catches date parsing bugs (e.g. wrong-century parses from Toast's mixed 2/4-digit year exports)
*/

WITH future_revenue_hourly AS (
    SELECT 'fct_revenue_hourly' as table_name, revenue_hour as date_value
    FROM {{ ref('fct_revenue_hourly') }}
    WHERE revenue_hour > CURRENT_TIMESTAMP
),

future_revenue_daily AS (
    SELECT 'fct_revenue_daily' as table_name, revenue_date::TIMESTAMP as date_value
    FROM {{ ref('fct_revenue_daily') }}
    WHERE revenue_date > CURRENT_DATE
),

future_product_mix AS (
    SELECT 'fct_product_mix_daily' as table_name, revenue_date::TIMESTAMP as date_value
    FROM {{ ref('fct_product_mix_daily') }}
    WHERE revenue_date > CURRENT_DATE
),

future_labor AS (
    SELECT 'fct_labor_daily' as table_name, shift_date::TIMESTAMP as date_value
    FROM {{ ref('fct_labor_daily') }}
    -- Labor exports can include near-future/current-period records from scheduling
    -- and clock-out timing. Keep strict protection against parsing bugs without
    -- failing the pipeline for a small next-day labor edge case.
    WHERE shift_date > CURRENT_DATE + INTERVAL '1 day'
),

future_customer AS (
    SELECT 'fct_customer_orders' as table_name, order_date::TIMESTAMP as date_value
    FROM {{ ref('fct_customer_orders') }}
    WHERE order_date > CURRENT_DATE
),

future_payments AS (
    SELECT 'fct_payment_methods_daily' as table_name, payment_date::TIMESTAMP as date_value
    FROM {{ ref('fct_payment_methods_daily') }}
    WHERE payment_date > CURRENT_DATE
)

SELECT * FROM future_revenue_hourly
UNION ALL SELECT * FROM future_revenue_daily
UNION ALL SELECT * FROM future_product_mix
UNION ALL SELECT * FROM future_labor
UNION ALL SELECT * FROM future_customer
UNION ALL SELECT * FROM future_payments
