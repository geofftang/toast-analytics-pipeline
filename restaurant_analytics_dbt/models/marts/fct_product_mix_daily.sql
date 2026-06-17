{{ config(materialized='table') }}

/*
    Daily product mix fact table
    Grain: restaurant_id, location_slug, menu_item, sales_category, date

    Use this for:
    - Best/worst selling items
    - Category performance
    - Menu optimization
    - Inventory planning
*/

WITH items AS (
    SELECT * FROM {{ ref('stg_toast__items') }}
),

locations AS (
    SELECT * FROM {{ ref('location_mapping') }}
),

product_mix AS (
    SELECT
        -- Dimensions
        i.restaurant_id,
        i.location_slug,
        COALESCE(l.location_name, CAST(i.location_name AS VARCHAR)) as location_name,
        DATE(i.order_date) as revenue_date,
        EXTRACT(DOW FROM DATE(i.order_date)) as day_of_week,
        DAYNAME(DATE(i.order_date)) as day_name,

        -- Product dimensions
        i.menu_item,
        i.sales_category,
        i.menu_group,

        -- Volume metrics
        COUNT(*) as line_item_count,
        SUM(i.qty) as total_quantity_sold,
        COUNT(DISTINCT i.order_id) as orders_with_item,
        COUNT(DISTINCT i.check_id) as checks_with_item,

        -- Revenue metrics
        ROUND(SUM(i.gross_price), 2) as gross_revenue,
        ROUND(SUM(i.discount), 2) as total_discounts,
        ROUND(SUM(i.net_price), 2) as net_revenue,

        -- Average metrics
        ROUND(AVG(i.net_price / NULLIF(i.qty, 0)), 2) as avg_unit_price,
        ROUND(AVG(i.qty), 2) as avg_quantity_per_order,
        ROUND(AVG(i.discount), 2) as avg_discount_per_item,

        -- Pricing insights
        MIN(i.net_price / NULLIF(i.qty, 0)) as min_unit_price,
        MAX(i.net_price / NULLIF(i.qty, 0)) as max_unit_price,

        -- Data quality
        MIN(i.order_date) as first_sale_timestamp,
        MAX(i.order_date) as last_sale_timestamp

    FROM items i
    LEFT JOIN locations l
        ON CAST(i.location_name AS VARCHAR) = l.location_id
        AND i.restaurant_id = l.restaurant_id
    WHERE NOT i.is_void
      AND i.menu_item != 'Order Notes'  -- Filter out non-revenue items
      AND i.qty IS NOT NULL
      AND i.gross_price IS NOT NULL
      AND i.net_price IS NOT NULL
    GROUP BY
        i.restaurant_id,
        i.location_slug,
        COALESCE(l.location_name, CAST(i.location_name AS VARCHAR)),
        DATE(i.order_date),
        day_of_week,
        day_name,
        i.menu_item,
        i.sales_category,
        i.menu_group
)

SELECT * FROM product_mix
