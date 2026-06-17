{{ config(
    materialized='incremental',
    unique_key=['id', 'restaurant_id']
) }}

WITH source AS (
    SELECT * FROM {{ source('toast_raw', 'timeentries') }}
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
        "Id" AS id,
        "GUID" AS guid,
        "Employee Id" AS employee_id,
        "Employee GUID" AS employee_guid,
        "Employee External Id" AS employee_external_id,
        "Job Id" AS job_id,
        "Job GUID" AS job_guid,
        "Job Code" AS job_code,
        
        -- Location
        "Location" AS location_name,
        "Location Code" AS location_code,
        
        -- Employee details
        "Employee" AS employee_name,
        "Job Title" AS job_title,
        
        -- Timestamps
        STRPTIME("In Date", '%m/%d/%y %I:%M %p')::timestamp AS clock_in_at,
        STRPTIME("Out Date", '%m/%d/%y %I:%M %p')::timestamp AS clock_out_at,
        "Auto Clock-out" AS auto_clockout,
        
        -- Hours
        "Total Hours"::decimal(10,2) AS total_hours,
        "Unpaid Break Time"::decimal(10,2) AS unpaid_break_hours,
        "Paid Break Time"::decimal(10,2) AS paid_break_hours,
        "Payable Hours"::decimal(10,2) AS payable_hours,
        "Regular Hours"::decimal(10,2) AS regular_hours,
        "Overtime Hours"::decimal(10,2) AS overtime_hours,
        
        -- Tips
        "Cash Tips Declared"::decimal(10,2) AS cash_tips_declared,
        "Non Cash Tips"::decimal(10,2) AS non_cash_tips,
        "Total Gratuity"::decimal(10,2) AS total_gratuity,
        "Total Tips"::decimal(10,2) AS total_tips,
        "Tips Withheld"::decimal(10,2) AS tips_withheld,
        
        -- Pay
        "Wage"::decimal(10,2) AS wage,
        "Regular Pay"::decimal(10,2) AS regular_pay,
        "Overtime Pay"::decimal(10,2) AS overtime_pay,
        "Total Pay"::decimal(10,2) AS total_pay
        
    FROM source
),

deduplicated AS (
    SELECT *,
        ROW_NUMBER() OVER (
            PARTITION BY id, restaurant_id 
            ORDER BY ingested_at DESC
        ) AS row_num
    FROM renamed
)

SELECT * EXCLUDE (row_num)
FROM deduplicated
WHERE row_num = 1