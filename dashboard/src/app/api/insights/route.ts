import { NextResponse } from "next/server"
import { query } from "@/lib/db"
import { getCached, setCache } from "@/lib/cache"
import { RESTAURANT_ID } from "@/lib/config"

/**
 * Retention analytics for the /insights view: segment value concentration,
 * return-rate by first-order profile, the 14-day-window LTV lift, and a churn
 * funnel. Computed over trackable customers in dim_customers + fct_customer_orders.
 * Synthetic data — behavior is modeled on realistic restaurant patterns (see README).
 */

const N = (v: unknown) => Number(v ?? 0)

export async function GET() {
  const cacheKey = "insights:all"
  const cached = getCached(cacheKey)
  if (cached) return NextResponse.json(cached)

  const R = `restaurant_id = '${RESTAURANT_ID}'`
  const TRACK = `is_trackable_customer = true`

  try {
    // 1. Segment value pyramid — share of customers vs share of revenue.
    const segments = await query(`
      SELECT customer_segment AS segment,
        CASE customer_segment WHEN 'New' THEN 1 WHEN 'Casual' THEN 2 WHEN 'Regular' THEN 3 WHEN 'Loyal' THEN 4 END AS sort_order,
        COUNT(*) AS customers,
        ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 1) AS pct_customers,
        ROUND(AVG(lifetime_value), 0) AS avg_ltv,
        ROUND(SUM(lifetime_value) * 100.0 / SUM(SUM(lifetime_value)) OVER (), 1) AS pct_revenue
      FROM restaurant_analytics.dim_customers
      WHERE ${R} AND ${TRACK}
      GROUP BY 1 ORDER BY sort_order
    `)

    // 2. Return-rate predictors — first-order channel, daypart, beverage.
    // Each row: dimension, value, customers, return_rate. Strongest signal first.
    const predictors = await query(`
      WITH base AS (
        SELECT customer_segment, first_order_channel, first_order_daypart, first_order_had_beverage
        FROM restaurant_analytics.dim_customers WHERE ${R} AND ${TRACK}
      )
      SELECT 'Channel' AS dimension, first_order_channel AS value,
        COUNT(*) AS customers,
        ROUND(COUNT(*) FILTER (WHERE customer_segment <> 'New') * 100.0 / COUNT(*), 1) AS return_rate
      FROM base WHERE first_order_channel IN ('Online', 'POS') GROUP BY 2
      UNION ALL
      SELECT 'Daypart', first_order_daypart, COUNT(*),
        ROUND(COUNT(*) FILTER (WHERE customer_segment <> 'New') * 100.0 / COUNT(*), 1)
      FROM base GROUP BY 2
      UNION ALL
      SELECT 'Beverage', CASE WHEN first_order_had_beverage = 1 THEN 'With beverage' ELSE 'No beverage' END,
        COUNT(*), ROUND(COUNT(*) FILTER (WHERE customer_segment <> 'New') * 100.0 / COUNT(*), 1)
      FROM base GROUP BY 2
      ORDER BY dimension, return_rate DESC
    `)

    // 3. The 14-day window — second order within 14 days vs after → LTV.
    const window14 = await query(`
      WITH first_returners AS (
        SELECT c.customer_id, c.first_order_date, c.lifetime_value,
          MIN(o.order_date) AS second_order_date
        FROM restaurant_analytics.dim_customers c
        JOIN restaurant_analytics.fct_customer_orders o
          ON c.customer_id = o.customer_id AND c.restaurant_id = o.restaurant_id
        WHERE c.${R} AND c.${TRACK} AND c.customer_segment <> 'New'
          AND o.order_date > c.first_order_date
        GROUP BY 1, 2, 3
      )
      SELECT CASE WHEN DATE_DIFF('day', first_order_date, second_order_date) <= 14
                  THEN 'Within 14 days' ELSE 'After 14 days' END AS window,
        COUNT(*) AS customers,
        ROUND(AVG(lifetime_value), 0) AS avg_ltv
      FROM first_returners GROUP BY 1 ORDER BY 1
    `)

    // 4. Churn funnel — repeat customers by recency state + monthly revenue at risk.
    const churn = await query(`
      SELECT churn_status,
        CASE churn_status WHEN 'Active' THEN 1 WHEN 'At Risk' THEN 2 WHEN 'Critical' THEN 3 WHEN 'Lost' THEN 4 END AS sort_order,
        COUNT(*) AS customers,
        ROUND(SUM(monthly_revenue_rate), 0) AS monthly_revenue
      FROM restaurant_analytics.dim_customers
      WHERE ${R} AND ${TRACK} AND customer_segment <> 'New'
      GROUP BY 1 ORDER BY sort_order
    `)

    const payload = {
      segments: segments.map((r) => ({
        segment: r.segment as string,
        customers: N(r.customers),
        pctCustomers: N(r.pct_customers),
        avgLtv: N(r.avg_ltv),
        pctRevenue: N(r.pct_revenue),
      })),
      predictors: predictors.map((r) => ({
        dimension: r.dimension as string,
        value: r.value as string,
        customers: N(r.customers),
        returnRate: N(r.return_rate),
      })),
      window14: window14.map((r) => ({
        window: r.window as string,
        customers: N(r.customers),
        avgLtv: N(r.avg_ltv),
      })),
      churn: churn.map((r) => ({
        status: r.churn_status as string,
        customers: N(r.customers),
        monthlyRevenue: N(r.monthly_revenue),
      })),
      _meta: { generatedAt: new Date().toISOString(), synthetic: true },
    }

    setCache(cacheKey, payload)
    return NextResponse.json(payload)
  } catch (error) {
    console.error("Insights query failed:", error)
    return NextResponse.json({ error: "Failed to load insights" }, { status: 500 })
  }
}
