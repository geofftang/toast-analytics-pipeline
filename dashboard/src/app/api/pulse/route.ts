import { NextRequest, NextResponse } from "next/server"
import { query } from "@/lib/db"
import { getCached, setCache } from "@/lib/cache"
import { RESTAURANT_ID, validateLocation, getLocationFilter } from "@/lib/config"

export async function GET(request: NextRequest) {
  const searchParams = request.nextUrl.searchParams
  const locationId = validateLocation(searchParams.get("location"))
  const cacheKey = `pulse:${locationId}`

  // Check cache first
  const cached = getCached(cacheKey)
  if (cached) {
    return NextResponse.json(cached)
  }

  const locFilter = getLocationFilter(locationId)
  const locFilterAliased = getLocationFilter(locationId, "p")

  try {
    // Batched query using CTEs - one connection instead of 10
    const results = await query<Record<string, unknown>>(`
      WITH params AS (
        SELECT
          MAX(revenue_date) as max_date,
          DATE_TRUNC('week', MAX(revenue_date)) as week_start,
          DATE_TRUNC('month', MAX(revenue_date)) as month_start,
          DATE_TRUNC('year', MAX(revenue_date)) as year_start
        FROM restaurant_analytics.fct_revenue_daily
        WHERE restaurant_id = '${RESTAURANT_ID}'
      ),

      today_metrics AS (
        SELECT
          f.revenue_date,
          f.day_name,
          SUM(f.total_revenue) as revenue,
          SUM(f.order_count) as orders,
          ROUND(SUM(f.total_revenue) / NULLIF(SUM(f.order_count), 0), 2) as avg_check,
          SUM(f.unique_customer_visits) as customers
        FROM restaurant_analytics.fct_revenue_daily f, params p
        WHERE f.restaurant_id = '${RESTAURANT_ID}'
          AND f.revenue_date = p.max_date
          ${locFilter}
        GROUP BY f.revenue_date, f.day_name
      ),

      last_week_same_day AS (
        SELECT SUM(f.total_revenue) as revenue
        FROM restaurant_analytics.fct_revenue_daily f, params p
        WHERE f.restaurant_id = '${RESTAURANT_ID}'
          AND f.revenue_date = p.max_date - INTERVAL 7 DAY
          ${locFilter}
      ),

      wtd_metrics AS (
        SELECT
          SUM(CASE WHEN f.revenue_date >= p.week_start THEN f.total_revenue END) as this_week,
          SUM(CASE WHEN f.revenue_date >= p.week_start - INTERVAL 7 DAY
                    AND f.revenue_date < p.week_start THEN f.total_revenue END) as last_week
        FROM restaurant_analytics.fct_revenue_daily f, params p
        WHERE f.restaurant_id = '${RESTAURANT_ID}'
          AND f.revenue_date >= p.week_start - INTERVAL 7 DAY
          ${locFilter}
      ),

      mtd_metrics AS (
        SELECT
          SUM(CASE WHEN f.revenue_date >= p.month_start THEN f.total_revenue END) as this_month,
          SUM(CASE WHEN f.revenue_date >= p.month_start - INTERVAL 1 MONTH
                    AND f.revenue_date < p.month_start
                    AND DAYOFMONTH(f.revenue_date) <= DAYOFMONTH(p.max_date) THEN f.total_revenue END) as last_month
        FROM restaurant_analytics.fct_revenue_daily f, params p
        WHERE f.restaurant_id = '${RESTAURANT_ID}'
          AND f.revenue_date >= p.month_start - INTERVAL 1 MONTH
          ${locFilter}
      ),

      ytd_metrics AS (
        SELECT SUM(f.total_revenue) as revenue
        FROM restaurant_analytics.fct_revenue_daily f, params p
        WHERE f.restaurant_id = '${RESTAURANT_ID}'
          AND f.revenue_date >= p.year_start
          ${locFilter}
      )

      SELECT
        (SELECT revenue_date FROM today_metrics) as today_date,
        (SELECT day_name FROM today_metrics) as today_day_name,
        (SELECT revenue FROM today_metrics) as today_revenue,
        (SELECT orders FROM today_metrics) as today_orders,
        (SELECT avg_check FROM today_metrics) as today_avg_check,
        (SELECT customers FROM today_metrics) as today_customers,
        (SELECT revenue FROM last_week_same_day) as last_week_revenue,
        (SELECT this_week FROM wtd_metrics) as wtd_this,
        (SELECT last_week FROM wtd_metrics) as wtd_last,
        (SELECT this_month FROM mtd_metrics) as mtd_this,
        (SELECT last_month FROM mtd_metrics) as mtd_last,
        (SELECT revenue FROM ytd_metrics) as ytd
    `)

    // Separate queries for arrays (harder to batch into scalar query)
    const [thisWeekByDay, lastWeekByDay, risingItems, fallingItems, channelMix, daypartMix] =
      await Promise.all([
        // This week by day
        query(`
          WITH params AS (
            SELECT MAX(revenue_date) as max_date
            FROM restaurant_analytics.fct_revenue_daily
            WHERE restaurant_id = '${RESTAURANT_ID}'
          )
          SELECT
            DAYNAME(f.revenue_date) as day_name,
            DAYOFWEEK(f.revenue_date) as day_num,
            SUM(f.total_revenue) as revenue
          FROM restaurant_analytics.fct_revenue_daily f, params p
          WHERE f.restaurant_id = '${RESTAURANT_ID}'
            AND f.revenue_date >= DATE_TRUNC('week', p.max_date)
            AND f.revenue_date <= p.max_date
            ${locFilter}
          GROUP BY DAYNAME(f.revenue_date), DAYOFWEEK(f.revenue_date)
          ORDER BY DAYOFWEEK(f.revenue_date)
        `),

        // Last week by day
        query(`
          WITH params AS (
            SELECT MAX(revenue_date) as max_date
            FROM restaurant_analytics.fct_revenue_daily
            WHERE restaurant_id = '${RESTAURANT_ID}'
          ),
          this_week_days AS (
            SELECT DISTINCT DAYOFWEEK(f.revenue_date) as dow
            FROM restaurant_analytics.fct_revenue_daily f, params p
            WHERE f.restaurant_id = '${RESTAURANT_ID}'
              AND f.revenue_date >= DATE_TRUNC('week', p.max_date)
              AND f.revenue_date <= p.max_date
          )
          SELECT
            DAYNAME(f.revenue_date) as day_name,
            DAYOFWEEK(f.revenue_date) as day_num,
            SUM(f.total_revenue) as revenue
          FROM restaurant_analytics.fct_revenue_daily f, params p
          WHERE f.restaurant_id = '${RESTAURANT_ID}'
            AND f.revenue_date >= DATE_TRUNC('week', p.max_date) - INTERVAL 7 DAY
            AND f.revenue_date < DATE_TRUNC('week', p.max_date)
            AND DAYOFWEEK(f.revenue_date) IN (SELECT dow FROM this_week_days)
            ${locFilter}
          GROUP BY DAYNAME(f.revenue_date), DAYOFWEEK(f.revenue_date)
          ORDER BY DAYOFWEEK(f.revenue_date)
        `),

        // Rising items
        query(`
          WITH params AS (
            SELECT MAX(revenue_date) as max_date
            FROM restaurant_analytics.fct_revenue_daily
            WHERE restaurant_id = '${RESTAURANT_ID}'
          ),
          this_week_days AS (
            SELECT DISTINCT DAYOFWEEK(revenue_date) as dow
            FROM restaurant_analytics.fct_revenue_daily, params
            WHERE restaurant_id = '${RESTAURANT_ID}'
              AND revenue_date >= DATE_TRUNC('week', params.max_date)
              AND revenue_date <= params.max_date
          )
          SELECT
            menu_item as item,
            ROUND(this_wk, 0) as this_week,
            ROUND(last_wk, 0) as last_week,
            ROUND(this_wk - last_wk, 0) as change,
            ROUND((this_wk - last_wk) / NULLIF(last_wk, 0) * 100, 0) as pct_change
          FROM (
            SELECT
              p.menu_item,
              SUM(CASE WHEN p.revenue_date >= DATE_TRUNC('week', m.max_date) THEN p.total_quantity_sold ELSE 0 END) as this_wk,
              SUM(CASE WHEN p.revenue_date >= DATE_TRUNC('week', m.max_date) - INTERVAL 7 DAY
                        AND p.revenue_date < DATE_TRUNC('week', m.max_date)
                        AND DAYOFWEEK(p.revenue_date) IN (SELECT dow FROM this_week_days)
                       THEN p.total_quantity_sold ELSE 0 END) as last_wk
            FROM restaurant_analytics.fct_product_mix_daily p, params m
            WHERE p.restaurant_id = '${RESTAURANT_ID}'
              AND p.revenue_date >= DATE_TRUNC('week', m.max_date) - INTERVAL 7 DAY
              ${locFilterAliased}
            GROUP BY p.menu_item
          )
          WHERE this_wk > last_wk AND last_wk > 0
          ORDER BY change DESC
          LIMIT 5
        `),

        // Falling items
        query(`
          WITH params AS (
            SELECT MAX(revenue_date) as max_date
            FROM restaurant_analytics.fct_revenue_daily
            WHERE restaurant_id = '${RESTAURANT_ID}'
          ),
          this_week_days AS (
            SELECT DISTINCT DAYOFWEEK(revenue_date) as dow
            FROM restaurant_analytics.fct_revenue_daily, params
            WHERE restaurant_id = '${RESTAURANT_ID}'
              AND revenue_date >= DATE_TRUNC('week', params.max_date)
              AND revenue_date <= params.max_date
          )
          SELECT
            menu_item as item,
            ROUND(this_wk, 0) as this_week,
            ROUND(last_wk, 0) as last_week,
            ROUND(this_wk - last_wk, 0) as change,
            ROUND((this_wk - last_wk) / NULLIF(last_wk, 0) * 100, 0) as pct_change
          FROM (
            SELECT
              p.menu_item,
              SUM(CASE WHEN p.revenue_date >= DATE_TRUNC('week', m.max_date) THEN p.total_quantity_sold ELSE 0 END) as this_wk,
              SUM(CASE WHEN p.revenue_date >= DATE_TRUNC('week', m.max_date) - INTERVAL 7 DAY
                        AND p.revenue_date < DATE_TRUNC('week', m.max_date)
                        AND DAYOFWEEK(p.revenue_date) IN (SELECT dow FROM this_week_days)
                       THEN p.total_quantity_sold ELSE 0 END) as last_wk
            FROM restaurant_analytics.fct_product_mix_daily p, params m
            WHERE p.restaurant_id = '${RESTAURANT_ID}'
              AND p.revenue_date >= DATE_TRUNC('week', m.max_date) - INTERVAL 7 DAY
              ${locFilterAliased}
            GROUP BY p.menu_item
          )
          WHERE this_wk < last_wk AND last_wk > 0
          ORDER BY change ASC
          LIMIT 5
        `),

        // Channel mix
        query(`
          WITH params AS (
            SELECT DATE_TRUNC('week', MAX(revenue_date)) as week_start
            FROM restaurant_analytics.fct_revenue_daily
            WHERE restaurant_id = '${RESTAURANT_ID}'
          )
          SELECT label, SUM(value) as value FROM (
            SELECT 'Online' as label, SUM(branded_online_revenue + other_online_revenue) as value
            FROM restaurant_analytics.fct_revenue_daily f, params p
            WHERE f.restaurant_id = '${RESTAURANT_ID}' AND f.revenue_date >= p.week_start ${locFilter}
            UNION ALL
            SELECT 'In-Store', SUM(pos_revenue)
            FROM restaurant_analytics.fct_revenue_daily f, params p
            WHERE f.restaurant_id = '${RESTAURANT_ID}' AND f.revenue_date >= p.week_start ${locFilter}
            UNION ALL
            SELECT 'Delivery Apps', SUM(api_revenue)
            FROM restaurant_analytics.fct_revenue_daily f, params p
            WHERE f.restaurant_id = '${RESTAURANT_ID}' AND f.revenue_date >= p.week_start ${locFilter}
          ) GROUP BY label
        `),

        // Daypart mix
        query(`
          WITH params AS (
            SELECT DATE_TRUNC('week', MAX(revenue_date)) as week_start
            FROM restaurant_analytics.fct_revenue_daily
            WHERE restaurant_id = '${RESTAURANT_ID}'
          )
          SELECT label, SUM(value) as value FROM (
            SELECT 'Breakfast' as label, SUM(breakfast_revenue) as value
            FROM restaurant_analytics.fct_revenue_daily f, params p
            WHERE f.restaurant_id = '${RESTAURANT_ID}' AND f.revenue_date >= p.week_start ${locFilter}
            UNION ALL
            SELECT 'Lunch', SUM(lunch_revenue)
            FROM restaurant_analytics.fct_revenue_daily f, params p
            WHERE f.restaurant_id = '${RESTAURANT_ID}' AND f.revenue_date >= p.week_start ${locFilter}
            UNION ALL
            SELECT 'Afternoon', SUM(dinner_revenue)
            FROM restaurant_analytics.fct_revenue_daily f, params p
            WHERE f.restaurant_id = '${RESTAURANT_ID}' AND f.revenue_date >= p.week_start ${locFilter}
          ) GROUP BY label
        `),
      ])

    const metrics = results[0] || {}

    // Build week comparison with actual last week data
    const thisWeekMap = new Map(
      (thisWeekByDay as Array<{ day_name: string; day_num: number; revenue: number }>).map((d) => [
        d.day_num,
        { day: d.day_name?.substring(0, 3), revenue: Number(d.revenue) || 0 },
      ])
    )
    const lastWeekMap = new Map(
      (lastWeekByDay as Array<{ day_name: string; day_num: number; revenue: number }>).map((d) => [
        d.day_num,
        Number(d.revenue) || 0,
      ])
    )

    const weekComparison = Array.from(thisWeekMap.entries())
      .sort((a, b) => a[0] - b[0])
      .map(([dayNum, data]) => ({
        date: data.day,
        thisWeek: data.revenue,
        lastWeek: lastWeekMap.get(dayNum) || 0,
      }))

    // Calculate vs last week
    const todayRevenue = Number(metrics.today_revenue) || 0
    const lastWeekRevenue = Number(metrics.last_week_revenue) || 0
    const vsLastWeek = lastWeekRevenue > 0 ? (todayRevenue - lastWeekRevenue) / lastWeekRevenue : 0

    // Calculate period changes
    const wtdThis = Number(metrics.wtd_this) || 0
    const wtdLast = Number(metrics.wtd_last) || 0
    const mtdThis = Number(metrics.mtd_this) || 0
    const mtdLast = Number(metrics.mtd_last) || 0

    const response = {
      today: {
        revenue: todayRevenue,
        orders: Number(metrics.today_orders) || 0,
        avgCheck: Number(metrics.today_avg_check) || 0,
        customers: Number(metrics.today_customers) || 0,
        vsLastWeek,
        dayName: metrics.today_day_name || "",
        date: metrics.today_date || "",
      },
      period: {
        wtd: wtdThis,
        wtdChange: wtdLast > 0 ? (wtdThis - wtdLast) / wtdLast : 0,
        mtd: mtdThis,
        mtdChange: mtdLast > 0 ? (mtdThis - mtdLast) / mtdLast : 0,
        ytd: Number(metrics.ytd) || 0,
      },
      weekComparison,
      rising: (risingItems as Array<Record<string, unknown>>).map((r) => ({
        item: r.item,
        thisWeek: Number(r.this_week) || 0,
        lastWeek: Number(r.last_week) || 0,
        change: Number(r.change) || 0,
        pctChange: Number(r.pct_change) || 0,
      })),
      falling: (fallingItems as Array<Record<string, unknown>>).map((r) => ({
        item: r.item,
        thisWeek: Number(r.this_week) || 0,
        lastWeek: Number(r.last_week) || 0,
        change: Number(r.change) || 0,
        pctChange: Number(r.pct_change) || 0,
      })),
      channelMix: (channelMix as Array<Record<string, unknown>>).map((r) => ({
        label: r.label,
        value: Number(r.value) || 0,
      })),
      daypartMix: (daypartMix as Array<Record<string, unknown>>).map((r) => ({
        label: r.label,
        value: Number(r.value) || 0,
      })),
      _meta: {
        dataAsOf: metrics.today_date,
        generatedAt: new Date().toISOString(),
        cached: false,
        locationId,
      },
    }

    // Cache the response
    setCache(cacheKey, { ...response, _meta: { ...response._meta, cached: true } })

    return NextResponse.json(response)
  } catch (error) {
    console.error("Failed to fetch pulse data:", error)
    return NextResponse.json({ error: "Failed to fetch data" }, { status: 500 })
  }
}
