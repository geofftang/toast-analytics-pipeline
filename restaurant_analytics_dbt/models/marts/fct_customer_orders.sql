{{ config(materialized='table') }}

/*
    Customer orders fact table
    Grain: customer_id, order_date

    Use this for:
    - Customer lifetime value analysis
    - Repeat purchase behavior
    - Customer segmentation (online vs in-store)
    - Churn risk identification

    IMPORTANT: Contains is_trackable_customer flag
    Delivery app orders (DoorDash, UberEats, etc.) use placeholder phone/email.
    ~60% of customer_ids are delivery app placeholders - not trackable individuals.
    Filter to is_trackable_customer = true for retention/LTV analysis.
*/

WITH orders_enriched AS (
    SELECT * FROM {{ ref('int_orders_enriched') }}
),

locations AS (
    SELECT * FROM {{ ref('location_mapping') }}
),

items AS (
    SELECT * FROM {{ ref('stg_toast__items') }}
),

-- Get customer order history
customer_orders AS (
    SELECT
        -- Customer dimensions
        o.customer_id,
        o.customer_name,
        o.customer_phone,
        o.customer_email,

        -- Location dimensions
        o.restaurant_id,
        o.location_slug,
        COALESCE(l.location_name, CAST(o.location_name AS VARCHAR)) as location_name,

        -- Date dimensions
        o.revenue_date as order_date,
        o.day_of_week,
        o.day_name,

        -- Order source (for channel derivation)
        -- Take the most common order_source for this customer-date
        MODE(o.order_source) as order_source,

        -- Order counts
        COUNT(DISTINCT o.order_id) as order_count,

        -- Revenue metrics
        ROUND(SUM(o.order_total), 2) as total_spent,
        ROUND(SUM(o.order_tip), 2) as total_tips,
        ROUND(AVG(o.order_total), 2) as avg_order_value,
        ROUND(AVG(o.order_tip), 2) as avg_tip,

        -- Guest metrics
        SUM(o.guest_count) as total_guests,
        ROUND(AVG(o.guest_count), 2) as avg_party_size,

        -- Channel metrics
        COUNT(DISTINCT CASE WHEN o.order_source = 'Branded Online Ordering' THEN o.order_id END) as online_order_count,
        COUNT(DISTINCT CASE WHEN o.order_source = 'In Store' THEN o.order_id END) as pos_order_count,
        ROUND(SUM(CASE WHEN o.order_source = 'Branded Online Ordering' THEN o.order_total ELSE 0 END), 2) as online_spent,
        ROUND(SUM(CASE WHEN o.order_source = 'In Store' THEN o.order_total ELSE 0 END), 2) as pos_spent,

        -- Payment preferences
        ROUND(SUM(o.credit_amount), 2) as credit_payments,
        ROUND(SUM(o.cash_amount), 2) as cash_payments,

        -- Timing
        MIN(o.opened_at) as first_order_time,
        MAX(o.opened_at) as last_order_time

    FROM orders_enriched o
    LEFT JOIN locations l
        ON CAST(o.location_name AS VARCHAR) = l.location_id
        AND o.restaurant_id = l.restaurant_id
    WHERE o.customer_id IS NOT NULL
    GROUP BY
        o.customer_id,
        o.customer_name,
        o.customer_phone,
        o.customer_email,
        o.restaurant_id,
        o.location_slug,
        COALESCE(l.location_name, CAST(o.location_name AS VARCHAR)),
        o.revenue_date,
        o.day_of_week,
        o.day_name
),

-- Calculate customer lifetime metrics
-- Scoped to restaurant_id to avoid cross-restaurant identity merges
-- (a customer_id is only unique within a restaurant; dim_customers does this correctly)
customer_lifetime AS (
    SELECT
        customer_id,
        restaurant_id,
        MIN(order_date) as first_order_date,
        MAX(order_date) as most_recent_order_date,
        COUNT(DISTINCT order_date) as total_order_days,
        SUM(order_count) as lifetime_order_count,
        ROUND(SUM(total_spent), 2) as lifetime_value,
        ROUND(AVG(avg_order_value), 2) as overall_avg_order_value
    FROM customer_orders
    GROUP BY customer_id, restaurant_id
),

-- Get favorite menu items per customer, scoped per restaurant
customer_favorites AS (
    SELECT
        o.customer_id,
        i.restaurant_id,
        i.menu_item,
        i.sales_category,
        SUM(i.qty) as times_ordered,
        ROW_NUMBER() OVER (PARTITION BY o.customer_id, i.restaurant_id ORDER BY SUM(i.qty) DESC) as favorite_rank
    FROM items i
    JOIN orders_enriched o
        ON i.order_id = o.order_id
        AND i.restaurant_id = o.restaurant_id
    WHERE o.customer_id IS NOT NULL
      AND NOT i.is_void
      AND i.menu_item != 'Order Notes'
      AND i.qty IS NOT NULL
    GROUP BY o.customer_id, i.restaurant_id, i.menu_item, i.sales_category
),

-- Final join with all metrics
customer_final AS (
    SELECT
        co.*,

        -- Lifetime metrics
        cl.first_order_date,
        cl.most_recent_order_date,
        cl.lifetime_order_count,
        cl.lifetime_value,
        cl.overall_avg_order_value,

        -- Days since first order
        DATEDIFF('day', cl.first_order_date, co.order_date) as days_since_first_order,

        -- Days since last order (for churn risk)
        DATEDIFF('day', co.order_date, CURRENT_DATE) as days_since_this_order,

        -- Customer segment (based on distinct visit days, not order count)
        -- New: 1 visit (never returned)
        -- Casual: 2-4 visits (trying out)
        -- Regular: 5-7 visits (habit forming, tenure plateaus at 5+)
        -- Loyal: 8+ visits (habitual, tenure stable at 130-175 days)
        CASE
            WHEN cl.total_order_days = 1 THEN 'New'
            WHEN cl.total_order_days BETWEEN 2 AND 4 THEN 'Casual'
            WHEN cl.total_order_days BETWEEN 5 AND 7 THEN 'Regular'
            WHEN cl.total_order_days >= 8 THEN 'Loyal'
        END as customer_segment,

        -- Favorite item (rank 1)
        cf.menu_item as favorite_menu_item,
        cf.sales_category as favorite_category,

        -- Order channel (derived from order_source + phone/email patterns)
        -- Used for channel mix analysis
        CASE 
            WHEN CAST(co.customer_phone AS VARCHAR) = '8552228111.0' OR co.customer_email LIKE 'dd.toast.orders%' THEN 'DoorDash'
            WHEN CAST(co.customer_phone AS VARCHAR) = '2678912738.0' OR co.customer_email LIKE 'ubersupport%' OR co.customer_email LIKE '%ubereats%' THEN 'UberEats'
            WHEN co.customer_email LIKE '%@internal.grubhub.com' THEN 'Grubhub'
            WHEN CAST(co.customer_phone AS VARCHAR) IN ('8332753287.0', '8775851085.0') OR co.customer_email LIKE 'dontsend-%' THEN 'Other Delivery'
            WHEN co.order_source = 'In Store' THEN 'POS'
            WHEN co.order_source = 'Branded Online Ordering' THEN 'Branded Online'
            WHEN co.order_source = 'Toast Pickup App' THEN 'Toast Pickup'
            WHEN co.order_source = 'Toast Local' THEN 'Toast Local'
            ELSE 'Other'
        END as order_channel,

        -- Trackable customer flag
        -- Delivery apps (DoorDash, UberEats, etc.) use placeholder phone/email
        -- These customers can't be tracked individually for retention/LTV analysis
        -- Note: order_channel reflects Toast's classification, is_trackable_customer reflects reality
        -- Some "Branded Online" orders carry delivery-app placeholder phone/emails (mis-tagged in Toast)
        CASE 
            WHEN CAST(co.customer_phone AS VARCHAR) IN ('8552228111.0', '2678912738.0', '8332753287.0', '8775851085.0')
              OR co.customer_email LIKE 'dd.toast.orders%'
              OR co.customer_email LIKE 'dontsend-%'
              OR co.customer_email LIKE '%ubereats%'
              OR co.customer_email LIKE 'ubersupport%'
              OR co.customer_email LIKE '%@internal.grubhub.com'
            THEN FALSE 
            ELSE TRUE 
        END as is_trackable_customer

    FROM customer_orders co
    LEFT JOIN customer_lifetime cl
        ON co.customer_id = cl.customer_id
        AND co.restaurant_id = cl.restaurant_id
    LEFT JOIN customer_favorites cf
        ON co.customer_id = cf.customer_id
        AND co.restaurant_id = cf.restaurant_id
        AND cf.favorite_rank = 1
)

SELECT * FROM customer_final
