/*
    Test: Labor % Sanity Check
    Ensures labor % of sales is within reasonable bounds
    Typical restaurant labor should be 20-40%

    Values outside 0-100% indicate data quality issues
    Values consistently >60% or <10% warrant investigation
*/

SELECT
    restaurant_id,
    location_slug,
    shift_date,
    labor_pct_of_sales,
    total_pay,
    location_revenue
FROM {{ ref('fct_labor_daily') }}
WHERE labor_pct_of_sales IS NOT NULL
  AND (
      labor_pct_of_sales < 0
      OR labor_pct_of_sales > 100
  )
