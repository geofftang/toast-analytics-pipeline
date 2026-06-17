{{ config(
    materialized='incremental',
    unique_key=['item_selection_id', 'restaurant_id']
) }}

WITH source AS (
    SELECT * FROM {{ source('toast_raw', 'items') }}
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
        "Check Id" AS check_id,
        "Item Selection Id" AS item_selection_id,
        "Item Id" AS item_id,
        "Master Id" AS master_id,
        
        -- Location/Service
        "Location" AS location_name,
        "Server" AS server,
        "Table" AS table_name,
        "Dining Area" AS dining_area,
        "Service" AS service,
        "Dining Option" AS dining_option,
        "Tab Name" AS tab_name,
        
        -- Timestamps
        STRPTIME("Sent Date", '%m/%d/%y %I:%M %p')::timestamp AS sent_at,
        -- NOTE: minute-precision TIMESTAMP despite the `_date` name. Any "daily"
        -- mart MUST wrap this in DATE() before grouping, or the grain explodes to
        -- per-minute (see fct_product_mix_daily). Use int_orders_enriched.revenue_date
        -- (already DATE-truncated) where possible.
        STRPTIME("Order Date", '%m/%d/%y %I:%M %p')::timestamp AS order_date,
        
        -- Item details
        "SKU" AS sku,
        "PLU" AS plu,
        "Menu Item" AS menu_item,
        "Menu Subgroup(s)" AS menu_subgroups,
        "Menu Group" AS menu_group,
        "Menu" AS menu,
        "Sales Category" AS sales_category,
        
        -- Amounts
        TRY_CAST("Gross Price" AS DECIMAL(10,2)) AS gross_price,
        TRY_CAST("Discount" AS DECIMAL(10,2)) AS discount,
        TRY_CAST("Net Price" AS DECIMAL(10,2)) AS net_price,
        TRY_CAST("Qty" AS DECIMAL(10,2)) AS qty,
        TRY_CAST("Tax" AS DECIMAL(10,2)) AS tax,
        
        -- Flags
        "Void?"::boolean AS is_void,
        "Deferred"::boolean AS is_deferred,
        "Tax Exempt"::boolean AS is_tax_exempt,
        "Tax Inclusion Option" AS tax_inclusion_option,
        "Dining Option Tax" AS dining_option_tax
        
    FROM source
),

deduplicated AS (
    SELECT *,
        ROW_NUMBER() OVER (
            PARTITION BY item_selection_id, restaurant_id 
            ORDER BY ingested_at DESC
        ) AS row_num
    FROM renamed
)

SELECT * EXCLUDE (row_num)
FROM deduplicated
WHERE row_num = 1
