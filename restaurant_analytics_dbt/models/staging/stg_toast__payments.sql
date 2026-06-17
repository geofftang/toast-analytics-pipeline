{{ config(
    materialized='incremental',
    unique_key=['payment_id', 'restaurant_id']
) }}

WITH source AS (
    SELECT * FROM {{ source('toast_raw', 'payments') }}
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
        "Payment Id" AS payment_id,
        "Order Id" AS order_id,
        "Order #"::integer AS order_number,
        "Check Id" AS check_id,
        "Check #"::integer AS check_number,
        TRY_CAST("House Acct #" AS VARCHAR) AS house_account_number,
        
        -- Location/Service
        "Location" AS location_name,
        "Server" AS server,
        "Table" AS table_name,
        "Dining Area" AS dining_area,
        "Service" AS service,
        "Dining Option" AS dining_option,
        "Tab Name" AS tab_name,
        
        -- Timestamps (handle both 2-digit and 4-digit year formats)
        -- Issue: %Y pattern incorrectly accepts 2-digit years (interprets "25" as year 0025)
        -- Solution: Check if year portion has 2 or 4 digits by looking for "/20" or "/19"
        CASE
            WHEN "Paid Date" LIKE '%/20__ %' OR "Paid Date" LIKE '%/19__ %'
                THEN TRY_CAST(STRPTIME("Paid Date", '%m/%d/%Y %I:%M %p') AS TIMESTAMP)
            ELSE TRY_CAST(STRPTIME("Paid Date", '%m/%d/%y %I:%M %p') AS TIMESTAMP)
        END AS paid_at,
        CASE
            WHEN "Order Date" LIKE '%/20__ %' OR "Order Date" LIKE '%/19__ %'
                THEN TRY_CAST(STRPTIME("Order Date", '%m/%d/%Y %I:%M %p') AS TIMESTAMP)
            ELSE TRY_CAST(STRPTIME("Order Date", '%m/%d/%y %I:%M %p') AS TIMESTAMP)
        END AS order_date,
        CASE
            WHEN TRY_CAST("Refund Date" AS VARCHAR) LIKE '%/20__ %' OR TRY_CAST("Refund Date" AS VARCHAR) LIKE '%/19__ %'
                THEN TRY_CAST(STRPTIME(TRY_CAST("Refund Date" AS VARCHAR), '%m/%d/%Y %I:%M %p') AS TIMESTAMP)
            ELSE TRY_CAST(STRPTIME(TRY_CAST("Refund Date" AS VARCHAR), '%m/%d/%y %I:%M %p') AS TIMESTAMP)
        END AS refund_date,
        CASE
            WHEN TRY_CAST("Void Date" AS VARCHAR) LIKE '%/20__ %' OR TRY_CAST("Void Date" AS VARCHAR) LIKE '%/19__ %'
                THEN TRY_CAST(STRPTIME(TRY_CAST("Void Date" AS VARCHAR), '%m/%d/%Y %I:%M %p') AS TIMESTAMP)
            ELSE TRY_CAST(STRPTIME(TRY_CAST("Void Date" AS VARCHAR), '%m/%d/%y %I:%M %p') AS TIMESTAMP)
        END AS void_date,
        
        -- Amounts
        TRY_CAST("Amount" AS DECIMAL(10,2)) AS amount,
        TRY_CAST("Tip" AS DECIMAL(10,2)) AS tip,
        TRY_CAST("Gratuity" AS DECIMAL(10,2)) AS gratuity,
        TRY_CAST("Total" AS DECIMAL(10,2)) AS total,
        TRY_CAST("Swiped Card Amount" AS DECIMAL(10,2)) AS swiped_card_amount,
        TRY_CAST("Keyed Card Amount" AS DECIMAL(10,2)) AS keyed_card_amount,
        TRY_CAST("Amount Tendered" AS DECIMAL(10,2)) AS amount_tendered,
        TRY_CAST("Refund Amount" AS DECIMAL(10,2)) AS refund_amount,
        TRY_CAST("Refund Tip Amount" AS DECIMAL(10,2)) AS refund_tip_amount,
        TRY_CAST("V/MC/D Fees" AS VARCHAR) AS card_fees,
        
        -- Payment details
        TRY_CAST("Status" AS VARCHAR) AS status,
        TRY_CAST("Type" AS VARCHAR) AS payment_type,
        TRY_CAST("Cash Drawer" AS VARCHAR) AS cash_drawer,
        TRY_CAST("Card Type" AS VARCHAR) AS card_type,
        TRY_CAST("Other Type" AS VARCHAR) AS other_type,
        TRY_CAST("Last 4 Card Digits" AS VARCHAR) AS last_4_digits,
        TRY_CAST("Last 4 Gift Card Digits" AS VARCHAR) AS last_4_gift_card,
        TRY_CAST("First 5 Gift Card Digits" AS VARCHAR) AS first_5_gift_card,
        
        -- Refund/Void info (these are the problematic ones)
        TRY_CAST("Refunded" AS VARCHAR) AS refunded,
        TRY_CAST("Void User" AS VARCHAR) AS void_user,
        TRY_CAST("Void Approver" AS VARCHAR) AS void_approver,
        
        -- Contact
        TRY_CAST("Email" AS VARCHAR) AS email,
        TRY_CAST("Phone" AS VARCHAR) AS phone,
        TRY_CAST("Room Info" AS VARCHAR) AS room_info,
        TRY_CAST("Receipt" AS VARCHAR) AS receipt,
        TRY_CAST("Source" AS VARCHAR) AS source
        
    FROM source
),

deduplicated AS (
    SELECT *,
        ROW_NUMBER() OVER (
            PARTITION BY payment_id, restaurant_id 
            ORDER BY ingested_at DESC
        ) AS row_num
    FROM renamed
)

SELECT * EXCLUDE (row_num)
FROM deduplicated
WHERE row_num = 1