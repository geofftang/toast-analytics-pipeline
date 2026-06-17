{{ config(materialized='table') }}

/*
    First order item analysis
    Grain: menu_item + restaurant_id

    Use this for:
    - Understanding which items convert new customers to repeat customers
    - Menu optimization for customer acquisition
    - Identifying "gateway" items that drive retention

    Why this matters:
    - On first visit, no one is loyal yet
    - What they order is influenced by menu, recommendations, etc.
    - If customers who order item X first return at higher rates,
      that's a signal the item creates a good first impression

    Metrics:
    - first_order_count: how many customers ordered this on their first visit
    - return_rate: % of those customers who came back
    - avg_ltv: average lifetime value of customers who ordered this first

    IMPORTANT: Only includes trackable customers (is_trackable_customer = true).
*/

WITH customers AS (
    SELECT
        customer_id,
        restaurant_id,
        first_order_date,
        lifetime_order_count,
        lifetime_value,
        customer_segment,
        is_trackable_customer
    FROM {{ ref('dim_customers') }}
    WHERE is_trackable_customer = true
),

orders AS (
    SELECT
        order_id,
        customer_id,
        restaurant_id,
        revenue_date,
        opened_at
    FROM {{ ref('int_orders_enriched') }}
    WHERE customer_id IS NOT NULL
),

items AS (
    SELECT
        order_id,
        restaurant_id,
        menu_item,
        sales_category
    FROM {{ ref('stg_toast__items') }}
    WHERE NOT is_void
      AND menu_item NOT IN ('Order Notes', 'Meal Deal Discount', 'Loyalty Reward')
      AND menu_item IS NOT NULL
      AND sales_category IS NOT NULL
),

-- Get the customer's first order — earliest by timestamp on their first order day
-- (ordering by opened_at, not order_id, since IDs are UUIDs with no chronological order;
-- the QUALIFY picks one row per customer when multiple orders land on the first day)
first_orders AS (
    SELECT
        c.customer_id,
        c.restaurant_id,
        c.first_order_date,
        c.lifetime_order_count,
        c.lifetime_value,
        c.customer_segment,
        o.order_id as first_order_id
    FROM customers c
    JOIN orders o
        ON c.customer_id = o.customer_id
        AND c.restaurant_id = o.restaurant_id
        AND c.first_order_date = o.revenue_date
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY c.customer_id, c.restaurant_id
        ORDER BY o.opened_at
    ) = 1
),

-- Get items from first orders
first_order_items AS (
    SELECT DISTINCT
        fo.customer_id,
        fo.restaurant_id,
        fo.lifetime_order_count,
        fo.lifetime_value,
        fo.customer_segment,
        i.menu_item,
        i.sales_category
    FROM first_orders fo
    JOIN items i
        ON fo.first_order_id = i.order_id
        AND fo.restaurant_id = i.restaurant_id
),

-- Aggregate by menu item
item_metrics AS (
    SELECT
        restaurant_id,
        menu_item,
        sales_category,

        -- Volume
        COUNT(DISTINCT customer_id) as first_order_count,

        -- Return rate (customer came back at least once)
        COUNT(DISTINCT CASE WHEN lifetime_order_count > 1 THEN customer_id END) as returned_count,
        ROUND(
            COUNT(DISTINCT CASE WHEN lifetime_order_count > 1 THEN customer_id END) * 100.0 /
            NULLIF(COUNT(DISTINCT customer_id), 0),
        1) as return_rate,

        -- LTV metrics
        ROUND(AVG(lifetime_value), 2) as avg_ltv,
        ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY lifetime_value), 2) as median_ltv,

        -- Segment breakdown
        COUNT(DISTINCT CASE WHEN customer_segment = 'New' THEN customer_id END) as stayed_new,
        COUNT(DISTINCT CASE WHEN customer_segment = 'Casual' THEN customer_id END) as became_casual,
        COUNT(DISTINCT CASE WHEN customer_segment = 'Regular' THEN customer_id END) as became_regular,
        COUNT(DISTINCT CASE WHEN customer_segment = 'Loyal' THEN customer_id END) as became_loyal,

        -- Loyalty conversion rate (became Regular or Loyal)
        ROUND(
            COUNT(DISTINCT CASE WHEN customer_segment IN ('Regular', 'Loyal') THEN customer_id END) * 100.0 /
            NULLIF(COUNT(DISTINCT customer_id), 0),
        1) as loyalty_conversion_rate

    FROM first_order_items
    GROUP BY restaurant_id, menu_item, sales_category
)

SELECT
    restaurant_id,
    menu_item,
    sales_category,
    first_order_count,
    returned_count,
    return_rate,
    avg_ltv,
    median_ltv,
    stayed_new,
    became_casual,
    became_regular,
    became_loyal,
    loyalty_conversion_rate

FROM item_metrics

-- Filter to items with meaningful sample size
WHERE first_order_count >= 30

ORDER BY first_order_count DESC
