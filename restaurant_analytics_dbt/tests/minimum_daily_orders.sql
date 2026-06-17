/*
    Test: Minimum Daily Orders
    Flags days where a location's order count drops below 10% of its
    historical average — adapts per-location so high-volume and new
    locations are measured against their own baseline.
*/

{% set threshold_pct = 0.1 %}
{% set min_history_days = 14 %}
{% set min_locations_reporting_pct = 0.5 %}

WITH location_averages AS (
    SELECT
        location_slug,
        AVG(order_count) AS avg_order_count,
        COUNT(*) AS days_of_data
    FROM {{ ref('fct_revenue_daily') }}
    GROUP BY location_slug
),

-- Total active locations per restaurant (denominator for "is the day's sync complete?")
-- Also captures the restaurant's max revenue_date so single-location restaurants
-- can fall back to "skip the freshest day" (where chain-completeness can't help).
restaurant_location_counts AS (
    SELECT
        restaurant_id,
        COUNT(DISTINCT location_slug) AS total_locations,
        MAX(revenue_date) AS max_revenue_date
    FROM {{ ref('fct_revenue_daily') }}
    GROUP BY restaurant_id
),

-- How many locations actually reported on each (restaurant, date)? Used to skip
-- partial-sync days where Toast incremental hasn't finished landing all locations.
day_completeness AS (
    SELECT
        restaurant_id,
        revenue_date,
        COUNT(DISTINCT location_slug) AS locations_reporting
    FROM {{ ref('fct_revenue_daily') }}
    GROUP BY restaurant_id, revenue_date
)

SELECT
    f.restaurant_id,
    f.location_slug,
    f.revenue_date,
    f.order_count,
    la.avg_order_count
FROM {{ ref('fct_revenue_daily') }} f
JOIN location_averages la USING (location_slug)
JOIN day_completeness dc
    ON dc.restaurant_id = f.restaurant_id
   AND dc.revenue_date = f.revenue_date
JOIN restaurant_location_counts rlc
    ON rlc.restaurant_id = f.restaurant_id
WHERE f.order_count < {{ threshold_pct }} * la.avg_order_count
  AND f.revenue_date >= CURRENT_DATE - INTERVAL '7 days'
  AND la.days_of_data >= {{ min_history_days }}
  -- Skip days where the restaurant's sync is clearly incomplete (partial Toast load).
  -- A real outage at one location will still trip the test on the next run, once
  -- the rest of the chain's data lands.
  AND dc.locations_reporting >= {{ min_locations_reporting_pct }} * rlc.total_locations
  -- Single-location restaurants can't use chain-completeness as a signal, so
  -- fall back to skipping their freshest date (most likely to be mid-sync).
  -- Multi-location chains keep same-day detection.
  AND (rlc.total_locations > 1 OR f.revenue_date < rlc.max_revenue_date)
