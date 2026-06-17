-- Query 1: What does check_count in orders contain?
-- Run: SELECT * FROM query1 LIMIT 20;

WITH query1 AS (
    SELECT
        order_id,
        order_number,
        check_count,
        location_name
    FROM {{ ref('stg_toast__orders') }}
    WHERE check_count IS NOT NULL
    ORDER BY order_number
),

-- Query 2: What's in the checks table?
query2 AS (
    SELECT
        check_id,
        check_number,
        customer_id,
        customer_name
    FROM {{ ref('stg_toast__checks') }}
    ORDER BY check_number
),

-- Query 3: How do payments link orders and checks?
query3 AS (
    SELECT
        order_id,
        order_number,
        check_id,
        check_number
    FROM {{ ref('stg_toast__payments') }}
    WHERE check_id IS NOT NULL
    ORDER BY order_number
)

-- Show all three queries
SELECT '1_ORDERS' as query_name, order_id, order_number::varchar as value1, check_count as value2, location_name as value3
FROM query1
UNION ALL
SELECT '2_CHECKS', check_id, check_number::varchar, customer_id, customer_name
FROM query2
UNION ALL
SELECT '3_PAYMENTS', order_id, order_number::varchar, check_id, check_number::varchar
FROM query3
ORDER BY query_name, value1
LIMIT 60;
