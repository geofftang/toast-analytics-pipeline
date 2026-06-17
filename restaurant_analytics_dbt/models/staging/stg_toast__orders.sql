{{ config(
    materialized='incremental',
    unique_key=['order_id', 'restaurant_id']
) }}

WITH source AS (
    SELECT * FROM {{ source('toast_raw', 'orders') }}
    {% if is_incremental() %}
    WHERE _ingestion_timestamp > (SELECT MAX(ingested_at) FROM {{ this }})
    {% endif %}
),

renamed AS (
    SELECT
        -- Metadata (from ingest script)
        restaurant_id,
        _location_slug AS location_slug,
        _export_id AS export_id,
        _ingestion_timestamp AS ingested_at,
        
        -- Identifiers
        "Order Id" AS order_id,
        "Order #"::integer AS order_number,
        
        -- Location
        Location AS location_name,
        
        -- Timestamps (parse non-standard format)
        STRPTIME("Opened", '%m/%d/%y %I:%M %p')::timestamp AS opened_at,
        STRPTIME("Paid", '%m/%d/%y %I:%M %p')::timestamp AS paid_at,
        STRPTIME("Closed", '%m/%d/%y %I:%M %p')::timestamp AS closed_at,
        
        -- Order details
        Checks AS check_numbers,  -- Comma-separated check numbers (e.g., "105" or "105, 123, 124")
        "# of Guests"::integer AS guest_count,
        "Tab Names" AS tab_names,
        Server AS server,
        "Table" AS table_name,
        "Revenue Center" AS revenue_center,
        "Dining Area" AS dining_area,
        Service AS service,
        "Dining Options" AS dining_options,
        "Order Source" AS order_source,
        "Duration (Opened to Paid)" AS duration_opened_to_paid,
        
        -- Amounts
        "Discount Amount"::decimal(10,2) AS discount_amount,
        Amount::decimal(10,2) AS amount,
        Tax::decimal(10,2) AS tax,
        Tip::decimal(10,2) AS tip,
        Gratuity::decimal(10,2) AS gratuity,
        Total::decimal(10,2) AS total,
        
        -- Flags
        "Voided"::boolean AS is_voided
        
    FROM source
),

deduplicated AS (
    SELECT *,
        ROW_NUMBER() OVER (
            PARTITION BY order_id, restaurant_id 
            ORDER BY ingested_at DESC
        ) AS row_num
    FROM renamed
)

SELECT * EXCLUDE (row_num)
FROM deduplicated
WHERE row_num = 1