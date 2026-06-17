{{ config(materialized='table') }}

/*
    Item pair analysis (Market Basket Analysis)
    Grain: item_a + item_b + restaurant_id

    Use this for:
    - Identifying items frequently bought together
    - Creating combo/bundle pricing
    - Training staff on upsell suggestions
    - Menu layout optimization (place paired items near each other)

    Metrics:
    - pair_count: how many orders contain both items
    - support: % of all orders that contain this pair
    - item_a_count/item_b_count: individual item frequencies

    Note: item_a < item_b alphabetically to avoid duplicate pairs (A,B) and (B,A)
*/

WITH valid_items AS (
    -- Filter to valid menu items only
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

-- Get distinct items per order (avoid counting qty)
order_items AS (
    SELECT DISTINCT
        order_id,
        restaurant_id,
        menu_item,
        sales_category
    FROM valid_items
),

-- Self-join to get all pairs within each order
item_pairs AS (
    SELECT
        a.restaurant_id,
        a.menu_item as item_a,
        a.sales_category as category_a,
        b.menu_item as item_b,
        b.sales_category as category_b,
        a.order_id
    FROM order_items a
    JOIN order_items b
        ON a.order_id = b.order_id
        AND a.restaurant_id = b.restaurant_id
        AND a.menu_item < b.menu_item  -- Alphabetical ordering avoids duplicates
),

-- Count pairs
pair_counts AS (
    SELECT
        restaurant_id,
        item_a,
        category_a,
        item_b,
        category_b,
        COUNT(DISTINCT order_id) as pair_count
    FROM item_pairs
    GROUP BY restaurant_id, item_a, category_a, item_b, category_b
),

-- Get individual item counts for support calculation
item_counts AS (
    SELECT
        restaurant_id,
        menu_item,
        COUNT(DISTINCT order_id) as item_order_count
    FROM order_items
    GROUP BY restaurant_id, menu_item
),

-- Get total orders per restaurant
total_orders AS (
    SELECT
        restaurant_id,
        COUNT(DISTINCT order_id) as total_order_count
    FROM order_items
    GROUP BY restaurant_id
)

SELECT
    pc.restaurant_id,
    pc.item_a,
    pc.category_a,
    pc.item_b,
    pc.category_b,
    pc.pair_count,

    -- Support: % of orders containing this pair
    ROUND(pc.pair_count * 100.0 / t.total_order_count, 2) as support_pct,

    -- Individual item frequencies
    ic_a.item_order_count as item_a_orders,
    ic_b.item_order_count as item_b_orders,

    -- Confidence: P(B|A) = P(A and B) / P(A)
    ROUND(pc.pair_count * 100.0 / ic_a.item_order_count, 1) as confidence_a_to_b,
    ROUND(pc.pair_count * 100.0 / ic_b.item_order_count, 1) as confidence_b_to_a,

    -- Lift: how much more likely vs random chance
    ROUND(
        (pc.pair_count * 1.0 / t.total_order_count) /
        ((ic_a.item_order_count * 1.0 / t.total_order_count) *
         (ic_b.item_order_count * 1.0 / t.total_order_count)),
    2) as lift

FROM pair_counts pc
JOIN total_orders t ON pc.restaurant_id = t.restaurant_id
JOIN item_counts ic_a
    ON pc.restaurant_id = ic_a.restaurant_id
    AND pc.item_a = ic_a.menu_item
JOIN item_counts ic_b
    ON pc.restaurant_id = ic_b.restaurant_id
    AND pc.item_b = ic_b.menu_item

-- Filter to meaningful pairs (at least 50 co-occurrences)
WHERE pc.pair_count >= 50

ORDER BY pc.pair_count DESC
