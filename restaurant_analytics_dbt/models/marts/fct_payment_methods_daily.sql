{{ config(materialized='table') }}

/*
    Daily payment methods fact table
    Grain: restaurant_id, location_slug, payment_type, date

    Use this for:
    - Payment method mix analysis
    - Cash vs credit trends
    - Tip % by payment type
    - Transaction fee analysis
*/

WITH payments AS (
    SELECT * FROM {{ ref('stg_toast__payments') }}
),

locations AS (
    SELECT * FROM {{ ref('location_mapping') }}
),

payment_methods AS (
    SELECT
        -- Dimensions
        p.restaurant_id,
        p.location_slug,
        COALESCE(l.location_name, CAST(p.location_name AS VARCHAR)) as location_name,
        DATE(p.paid_at) as payment_date,
        EXTRACT(DOW FROM p.paid_at) as day_of_week,
        DAYNAME(p.paid_at) as day_name,

        -- Payment type dimension
        p.payment_type,

        -- Volume metrics
        COUNT(DISTINCT p.payment_id) as payment_count,
        COUNT(DISTINCT p.order_id) as unique_orders,
        COUNT(DISTINCT p.check_id) as unique_checks,

        -- Amount metrics
        ROUND(SUM(p.amount), 2) as total_amount,
        ROUND(SUM(p.tip), 2) as total_tips,
        ROUND(SUM(p.total), 2) as total_payment_value,

        -- Average metrics
        ROUND(AVG(p.amount), 2) as avg_payment_amount,
        ROUND(AVG(p.tip), 2) as avg_tip,

        -- Tip analysis
        ROUND(
            CASE
                WHEN SUM(p.amount) > 0
                THEN (SUM(p.tip) / SUM(p.amount)) * 100
                ELSE 0
            END,
        2) as tip_percentage,

        COUNT(DISTINCT CASE WHEN p.tip > 0 THEN p.payment_id END) as payments_with_tips,
        ROUND(
            COUNT(DISTINCT CASE WHEN p.tip > 0 THEN p.payment_id END)::FLOAT / COUNT(DISTINCT p.payment_id) * 100,
        1) as pct_payments_with_tips,

        -- Refund metrics
        COUNT(DISTINCT CASE WHEN p.refund_date IS NOT NULL THEN p.payment_id END) as refund_count,
        ROUND(SUM(CASE WHEN p.refund_date IS NOT NULL THEN p.total ELSE 0 END), 2) as refund_amount,

        -- Void metrics
        COUNT(DISTINCT CASE WHEN p.void_date IS NOT NULL THEN p.payment_id END) as void_count,

        -- Timing
        MIN(p.paid_at) as first_payment_time,
        MAX(p.paid_at) as last_payment_time

    FROM payments p
    LEFT JOIN locations l
        ON CAST(p.location_name AS VARCHAR) = l.location_id
        AND p.restaurant_id = l.restaurant_id
    WHERE p.status = 'CAPTURED'
      AND p.refund_date IS NULL
      AND p.void_date IS NULL
    GROUP BY
        p.restaurant_id,
        p.location_slug,
        COALESCE(l.location_name, CAST(p.location_name AS VARCHAR)),
        DATE(p.paid_at),
        day_of_week,
        day_name,
        p.payment_type
)

SELECT * FROM payment_methods
