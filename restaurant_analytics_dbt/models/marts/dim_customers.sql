{{ config(materialized='table') }}

/*
    Customer dimension table
    Grain: one row per customer_id + restaurant_id

    Use this for:
    - Customer-level metrics (no GROUP BY needed)
    - Retention/LTV analysis
    - First order behavior analysis
    - Churn risk identification
    - Segment breakdowns

    IMPORTANT: Filter to is_trackable_customer = true for retention/LTV analysis.
    ~60% of customer_ids are delivery app placeholders (shared phone/email).
*/

WITH orders_enriched AS (
    SELECT * FROM {{ ref('int_orders_enriched') }}
),

items AS (
    SELECT * FROM {{ ref('stg_toast__items') }}
),

-- Get all orders per customer
customer_orders AS (
    SELECT
        customer_id,
        restaurant_id,
        order_id,
        opened_at,
        revenue_date as order_date,
        order_total,
        order_source,
        customer_name,
        customer_phone,
        customer_email,
        hour_of_day,
        day_of_week,
        ROW_NUMBER() OVER (PARTITION BY customer_id, restaurant_id ORDER BY opened_at) as order_num
    FROM orders_enriched
    WHERE customer_id IS NOT NULL
),

-- Customer lifetime metrics
customer_lifetime AS (
    SELECT
        customer_id,
        restaurant_id,
        
        -- Identity (use most recent non-null values)
        MAX(customer_name) as customer_name,
        MAX(customer_phone) as customer_phone,
        MAX(customer_email) as customer_email,
        
        -- Lifetime metrics
        MIN(order_date) as first_order_date,
        MAX(order_date) as most_recent_order_date,
        COUNT(DISTINCT order_date) as total_order_days,
        COUNT(DISTINCT order_id) as lifetime_order_count,
        ROUND(SUM(order_total), 2) as lifetime_value,
        ROUND(AVG(order_total), 2) as avg_order_value,
        
        -- Days calculations
        DATEDIFF('day', MIN(order_date), MAX(order_date)) as customer_tenure_days,
        DATEDIFF('day', MAX(order_date), CURRENT_DATE) as days_since_last_order,
        
        -- Channel behavior
        COUNT(DISTINCT CASE WHEN order_source = 'Branded Online Ordering' THEN order_id END) as online_order_count,
        COUNT(DISTINCT CASE WHEN order_source = 'In Store' THEN order_id END) as pos_order_count,
        ROUND(
            COUNT(DISTINCT CASE WHEN order_source = 'Branded Online Ordering' THEN order_id END) * 1.0 / 
            NULLIF(COUNT(DISTINCT order_id), 0), 
        3) as pct_orders_online,
        
        -- Daypart behavior
        COUNT(DISTINCT CASE WHEN hour_of_day < 11 THEN order_id END) as breakfast_order_count,
        COUNT(DISTINCT CASE WHEN hour_of_day >= 11 AND hour_of_day < 15 THEN order_id END) as lunch_order_count,
        COUNT(DISTINCT CASE WHEN hour_of_day >= 15 THEN order_id END) as afternoon_order_count,
        ROUND(
            COUNT(DISTINCT CASE WHEN hour_of_day < 11 THEN order_id END) * 1.0 / 
            NULLIF(COUNT(DISTINCT order_id), 0), 
        3) as pct_orders_breakfast,
        
        -- Weekday behavior
        COUNT(DISTINCT CASE WHEN day_of_week NOT IN (0, 6) THEN order_id END) as weekday_order_count,
        ROUND(
            COUNT(DISTINCT CASE WHEN day_of_week NOT IN (0, 6) THEN order_id END) * 1.0 / 
            NULLIF(COUNT(DISTINCT order_id), 0), 
        3) as pct_orders_weekday
        
    FROM customer_orders
    GROUP BY customer_id, restaurant_id
),

-- First order details
first_order AS (
    SELECT
        customer_id,
        restaurant_id,
        order_id as first_order_id,
        order_total as first_order_spent,
        order_source as first_order_source,
        hour_of_day as first_order_hour,
        day_of_week as first_order_day_of_week,
        CASE 
            WHEN hour_of_day < 11 THEN 'Breakfast'
            WHEN hour_of_day < 15 THEN 'Lunch'
            ELSE 'Afternoon'
        END as first_order_daypart,
        CASE 
            WHEN order_source = 'Branded Online Ordering' THEN 'Online'
            WHEN order_source = 'In Store' THEN 'POS'
            ELSE 'Other'
        END as first_order_channel,
        CASE WHEN day_of_week NOT IN (0, 6) THEN TRUE ELSE FALSE END as first_order_is_weekday
    FROM customer_orders
    WHERE order_num = 1
),

-- First order item count
first_order_items AS (
    SELECT
        o.customer_id,
        o.restaurant_id,
        SUM(i.qty) as first_order_item_count,
        MAX(CASE WHEN i.sales_category = 'Beverages' THEN 1 ELSE 0 END) as first_order_had_beverage
    FROM customer_orders o
    JOIN items i
        ON o.order_id = i.order_id
        AND o.restaurant_id = i.restaurant_id
    WHERE o.order_num = 1
      AND NOT i.is_void
      AND i.menu_item != 'Order Notes'
      AND i.qty IS NOT NULL
    GROUP BY o.customer_id, o.restaurant_id
),

-- Second order date (for days to second order)
second_order AS (
    SELECT
        customer_id,
        restaurant_id,
        order_date as second_order_date
    FROM customer_orders
    WHERE order_num = 2
),

-- Favorite menu item
customer_favorites AS (
    SELECT
        customer_id,
        restaurant_id,
        menu_item as favorite_menu_item,
        sales_category as favorite_category
    FROM (
        SELECT
            o.customer_id,
            o.restaurant_id,
            i.menu_item,
            i.sales_category,
            SUM(i.qty) as times_ordered,
            ROW_NUMBER() OVER (PARTITION BY o.customer_id, o.restaurant_id ORDER BY SUM(i.qty) DESC) as rn
        FROM customer_orders o
        JOIN items i
            ON o.order_id = i.order_id
            AND o.restaurant_id = i.restaurant_id
        WHERE NOT i.is_void
          AND i.menu_item != 'Order Notes'
          AND i.qty IS NOT NULL
        GROUP BY o.customer_id, o.restaurant_id, i.menu_item, i.sales_category
    )
    WHERE rn = 1
),

-- Combine everything
final AS (
    SELECT
        -- Identifiers
        cl.customer_id,
        cl.restaurant_id,
        cl.customer_name,
        cl.customer_phone,
        cl.customer_email,
        
        -- First order behavior
        cl.first_order_date,
        fo.first_order_spent,
        COALESCE(foi.first_order_item_count, 0) as first_order_item_count,
        COALESCE(foi.first_order_had_beverage, 0) as first_order_had_beverage,
        fo.first_order_daypart,
        fo.first_order_channel,
        fo.first_order_is_weekday,
        fo.first_order_hour,
        fo.first_order_day_of_week,
        
        -- Current state
        CASE
            WHEN cl.total_order_days = 1 THEN 'New'
            WHEN cl.total_order_days BETWEEN 2 AND 4 THEN 'Casual'
            WHEN cl.total_order_days BETWEEN 5 AND 7 THEN 'Regular'
            WHEN cl.total_order_days >= 8 THEN 'Loyal'
        END as customer_segment,
        cl.lifetime_value,
        cl.lifetime_order_count,
        cl.total_order_days,
        cl.most_recent_order_date,
        cl.days_since_last_order,
        cl.customer_tenure_days,
        cl.avg_order_value,
        
        -- Behavior patterns
        cl.pct_orders_online,
        cl.pct_orders_breakfast,
        cl.pct_orders_weekday,
        cl.online_order_count,
        cl.pos_order_count,
        cl.breakfast_order_count,
        cl.lunch_order_count,
        cl.afternoon_order_count,
        cl.weekday_order_count,
        cf.favorite_menu_item,
        cf.favorite_category,
        
        -- Loyalty journey
        DATEDIFF('day', cl.first_order_date, so.second_order_date) as days_to_second_order,
        
        -- Average days between orders (for repeat customers)
        CASE 
            WHEN cl.total_order_days > 1 
            THEN ROUND(cl.customer_tenure_days * 1.0 / (cl.total_order_days - 1), 1)
            ELSE NULL 
        END as avg_days_between_orders,
        
        -- Order channel (derived)
        CASE 
            WHEN CAST(cl.customer_phone AS VARCHAR) = '8552228111.0' OR cl.customer_email LIKE 'dd.toast.orders%' THEN 'DoorDash'
            WHEN CAST(cl.customer_phone AS VARCHAR) = '2678912738.0' OR cl.customer_email LIKE 'ubersupport%' OR cl.customer_email LIKE '%ubereats%' THEN 'UberEats'
            WHEN cl.customer_email LIKE '%@internal.grubhub.com' THEN 'Grubhub'
            WHEN CAST(cl.customer_phone AS VARCHAR) IN ('8332753287.0', '8775851085.0') OR cl.customer_email LIKE 'dontsend-%' THEN 'Other Delivery'
            ELSE 'Direct'
        END as customer_channel,
        
        -- Trackable customer flag
        CASE 
            WHEN CAST(cl.customer_phone AS VARCHAR) IN ('8552228111.0', '2678912738.0', '8332753287.0', '8775851085.0')
              OR cl.customer_email LIKE 'dd.toast.orders%'
              OR cl.customer_email LIKE 'dontsend-%'
              OR cl.customer_email LIKE '%ubereats%'
              OR cl.customer_email LIKE 'ubersupport%'
              OR cl.customer_email LIKE '%@internal.grubhub.com'
            THEN FALSE 
            ELSE TRUE 
        END as is_trackable_customer,
        
        -- Churn risk
        CASE 
            WHEN cl.days_since_last_order <= 30 THEN 'Active'
            WHEN cl.days_since_last_order BETWEEN 31 AND 60 THEN 'At Risk'
            WHEN cl.days_since_last_order BETWEEN 61 AND 90 THEN 'Critical'
            ELSE 'Lost'
        END as churn_status,
        
        -- Monthly run rate (for "revenue at risk" calculations)
        CASE 
            WHEN cl.customer_tenure_days > 0 
            THEN ROUND(cl.lifetime_value / cl.customer_tenure_days * 30, 2)
            ELSE cl.lifetime_value
        END as monthly_revenue_rate
        
    FROM customer_lifetime cl
    LEFT JOIN first_order fo
        ON cl.customer_id = fo.customer_id
        AND cl.restaurant_id = fo.restaurant_id
    LEFT JOIN first_order_items foi
        ON cl.customer_id = foi.customer_id
        AND cl.restaurant_id = foi.restaurant_id
    LEFT JOIN second_order so
        ON cl.customer_id = so.customer_id
        AND cl.restaurant_id = so.restaurant_id
    LEFT JOIN customer_favorites cf
        ON cl.customer_id = cf.customer_id
        AND cl.restaurant_id = cf.restaurant_id
)

SELECT * FROM final
