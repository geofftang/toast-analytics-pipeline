{{ config(
    materialized='incremental',
    unique_key=['check_id', 'restaurant_id']
) }}

WITH source AS (
    SELECT * FROM {{ source('toast_raw', 'checks') }}
    {% if is_incremental() %}
    WHERE _ingestion_timestamp > (SELECT MAX(ingested_at) FROM {{ this }})
    {% endif %}
),

renamed AS (
    SELECT
        -- Metadata
        restaurant_id,
        _location_slug AS location_slug,
        _export_id AS export_id,
        _ingestion_timestamp AS ingested_at,
        
        -- Identifiers
        "Check Id" AS check_id,
        "Check #"::integer AS check_number,
        "Customer Id" AS customer_id,
        "Location Code" AS location_code,
        
        -- Customer info
        "Customer" AS customer_name,
        "Customer Phone" AS customer_phone,
        "Customer Email" AS customer_email,
        "Customer Family" AS customer_family,
        
        -- Timestamps (these are split into date/time)
        "Opened Date" AS opened_date,
        "Opened Time" AS opened_time,
        
        -- Order details
        "Item Description" AS item_description,
        "Server" AS server,
        "Tender" AS tender,
        "Table Size"::integer AS table_size,
        "Link" AS link,
        
        -- Amounts
        "Tax"::decimal(10,2) AS tax,
        "Total"::decimal(10,2) AS total,
        "Discount"::decimal(10,2) AS discount,
        "Reason of Discount" AS discount_reason
        
    FROM source
),

deduplicated AS (
    SELECT *,
        ROW_NUMBER() OVER (
            PARTITION BY check_id, restaurant_id 
            ORDER BY ingested_at DESC
        ) AS row_num
    FROM renamed
)

SELECT * EXCLUDE (row_num)
FROM deduplicated
WHERE row_num = 1