{{ config(materialized='table') }}

/*
    Daily labor fact table
    Grain: restaurant_id, location_slug, employee_id, shift_date

    Use this for:
    - Labor cost analysis
    - Labor % of sales
    - Overtime tracking
    - Tip pooling analysis
*/

WITH time_entries AS (
    SELECT * FROM {{ ref('stg_toast__timeentries') }}
),

locations AS (
    SELECT * FROM {{ ref('location_mapping') }}
),

daily_revenue AS (
    SELECT * FROM {{ ref('fct_revenue_daily') }}
),

labor_daily AS (
    SELECT
        -- Dimensions
        te.restaurant_id,
        te.location_slug,
        COALESCE(l.location_name, CAST(te.location_name AS VARCHAR)) as location_name,
        DATE(te.clock_in_at) as shift_date,
        EXTRACT(DOW FROM te.clock_in_at) as day_of_week,
        DAYNAME(te.clock_in_at) as day_name,

        -- Employee dimensions
        te.employee_id,
        te.employee_guid,
        te.employee_name,
        te.job_title,
        te.job_code,

        -- Shift counts
        COUNT(DISTINCT te.id) as shift_count,
        COUNT(DISTINCT CASE WHEN te.auto_clockout = 'Yes' THEN te.id END) as auto_clockout_count,

        -- Hours worked
        ROUND(SUM(te.total_hours), 2) as total_hours,
        ROUND(SUM(te.regular_hours), 2) as regular_hours,
        ROUND(SUM(te.overtime_hours), 2) as overtime_hours,
        ROUND(SUM(te.payable_hours), 2) as payable_hours,
        ROUND(SUM(te.unpaid_break_hours), 2) as unpaid_break_hours,
        ROUND(SUM(te.paid_break_hours), 2) as paid_break_hours,

        -- Average shift length
        ROUND(AVG(te.total_hours), 2) as avg_shift_hours,
        ROUND(AVG(te.regular_hours), 2) as avg_regular_hours,

        -- Pay
        ROUND(AVG(te.wage), 2) as avg_wage,
        ROUND(SUM(te.regular_pay), 2) as total_regular_pay,
        ROUND(SUM(te.overtime_pay), 2) as total_overtime_pay,
        ROUND(SUM(te.total_pay), 2) as total_pay,

        -- Tips
        ROUND(SUM(te.cash_tips_declared), 2) as cash_tips_declared,
        ROUND(SUM(te.non_cash_tips), 2) as non_cash_tips,
        ROUND(SUM(te.total_tips), 2) as total_tips,
        ROUND(SUM(te.tips_withheld), 2) as tips_withheld,
        ROUND(SUM(te.total_gratuity), 2) as total_gratuity,

        -- Average tips per shift
        ROUND(AVG(te.total_tips), 2) as avg_tips_per_shift,

        -- Shift timing
        MIN(te.clock_in_at) as first_clock_in,
        MAX(te.clock_out_at) as last_clock_out

    FROM time_entries te
    LEFT JOIN locations l
        ON CAST(te.location_name AS VARCHAR) = l.location_id
        AND te.restaurant_id = l.restaurant_id
    WHERE te.regular_hours > 0  -- Filter out zero-hour entries (likely data errors)
    GROUP BY
        te.restaurant_id,
        te.location_slug,
        COALESCE(l.location_name, CAST(te.location_name AS VARCHAR)),
        DATE(te.clock_in_at),
        day_of_week,
        day_name,
        te.employee_id,
        te.employee_guid,
        te.employee_name,
        te.job_title,
        te.job_code
),

-- Join with revenue to calculate labor %
labor_with_metrics AS (
    SELECT
        l.*,

        -- Revenue for labor % calculation
        COALESCE(r.total_revenue, 0) as location_revenue,
        COALESCE(r.order_count, 0) as location_order_count,

        -- Labor % of sales
        ROUND(
            CASE
                WHEN COALESCE(r.total_revenue, 0) > 0
                THEN (l.total_pay / r.total_revenue) * 100
                ELSE NULL
            END,
        2) as labor_pct_of_sales,

        -- Sales per labor hour
        ROUND(
            CASE
                WHEN l.payable_hours > 0
                THEN r.total_revenue / l.payable_hours
                ELSE NULL
            END,
        2) as sales_per_labor_hour,

        -- Orders per labor hour
        ROUND(
            CASE
                WHEN l.payable_hours > 0
                THEN r.order_count::FLOAT / l.payable_hours
                ELSE NULL
            END,
        2) as orders_per_labor_hour

    FROM labor_daily l
    LEFT JOIN daily_revenue r
        ON l.restaurant_id = r.restaurant_id
        AND l.location_slug = r.location_slug
        AND l.shift_date = r.revenue_date
)

SELECT * FROM labor_with_metrics
