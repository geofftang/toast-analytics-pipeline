# Restaurant Analytics Fact Tables

This directory contains the final fact tables (marts) for restaurant analytics. These tables are optimized for dashboard queries and business intelligence.

## Fact Tables Overview

### 1. `fct_revenue_hourly` ⭐ PRIMARY REVENUE TABLE
**Grain:** `restaurant_id`, `location_slug`, `revenue_hour`

**Use Cases:**
- Hourly sales trends
- Peak hour identification (11am-1pm lunch rush)
- Daypart analysis (breakfast/lunch/dinner)
- Labor scheduling optimization

**Key Metrics:**
- `total_revenue` - Total revenue including tips and tax
- `order_count` - Number of orders
- `avg_check_size` - Average order value
- `online_revenue` vs `pos_revenue` - Channel breakdown
- `credit_revenue`, `cash_revenue` - Payment method mix

**Query Example:**
```sql
-- Find peak hours across all locations
SELECT
    hour_of_day,
    SUM(order_count) as total_orders,
    ROUND(SUM(total_revenue), 2) as total_revenue
FROM fct_revenue_hourly
WHERE revenue_date >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY hour_of_day
ORDER BY total_revenue DESC;
```

---

### 2. `fct_revenue_daily`
**Grain:** `restaurant_id`, `location_slug`, `revenue_date`

**Use Cases:**
- Daily revenue trends
- Week-over-week comparisons
- Monthly reporting
- Faster queries than hourly table

**Key Metrics:**
- All metrics from hourly table, aggregated to daily
- `breakfast_revenue`, `lunch_revenue`, `dinner_revenue` - Daypart breakdown
- `peak_hour_orders` - Busiest hour of the day

**Query Example:**
```sql
-- Compare this week vs last week revenue
SELECT
    location_name,
    SUM(CASE WHEN revenue_date >= DATE_TRUNC('week', CURRENT_DATE)
             THEN total_revenue ELSE 0 END) as this_week,
    SUM(CASE WHEN revenue_date >= DATE_TRUNC('week', CURRENT_DATE) - INTERVAL '7 days'
                  AND revenue_date < DATE_TRUNC('week', CURRENT_DATE)
             THEN total_revenue ELSE 0 END) as last_week
FROM fct_revenue_daily
GROUP BY location_name;
```

---

### 3. `fct_product_mix_daily`
**Grain:** `restaurant_id`, `location_slug`, `menu_item`, `sales_category`, `revenue_date`

**Use Cases:**
- Best/worst selling items
- Menu category performance
- Menu optimization decisions
- Inventory planning

**Key Metrics:**
- `total_quantity_sold` - Units sold
- `net_revenue` - Revenue after discounts
- `avg_unit_price` - Average price per item
- `orders_with_item` - How many orders included this item

**Query Example:**
```sql
-- Top 10 items by revenue last 30 days
SELECT
    menu_item,
    sales_category,
    SUM(total_quantity_sold) as qty_sold,
    ROUND(SUM(net_revenue), 2) as revenue
FROM fct_product_mix_daily
WHERE revenue_date >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY menu_item, sales_category
ORDER BY revenue DESC
LIMIT 10;
```

---

### 4. `fct_labor_daily`
**Grain:** `restaurant_id`, `location_slug`, `employee_id`, `shift_date`

**Use Cases:**
- Labor cost analysis
- Labor % of sales tracking
- Overtime monitoring
- Tip pooling analysis

**Key Metrics:**
- `total_hours`, `regular_hours`, `overtime_hours` - Hours breakdown
- `total_pay` - Total wages paid
- `labor_pct_of_sales` - Labor cost as % of revenue
- `sales_per_labor_hour` - Productivity metric
- `total_tips` - Tips earned

**Query Example:**
```sql
-- Labor % of sales by location (last 30 days)
SELECT
    location_name,
    ROUND(SUM(total_pay), 2) as total_labor_cost,
    ROUND(SUM(total_hours), 2) as total_hours,
    ROUND(AVG(labor_pct_of_sales), 1) as avg_labor_pct
FROM fct_labor_daily
WHERE shift_date >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY location_name
ORDER BY avg_labor_pct DESC;
```

---

### 5. `fct_customer_orders`
**Grain:** `customer_id`, `order_date`

**Use Cases:**
- Customer lifetime value analysis
- Repeat purchase behavior
- Customer segmentation (online vs in-store)
- Churn risk identification

**Key Metrics:**
- `lifetime_value` - Total amount customer has spent
- `lifetime_order_count` - Total orders from this customer
- `customer_segment` - New, Occasional, Regular, Loyal
- `favorite_menu_item` - Most frequently ordered item
- `days_since_first_order` - Customer tenure

**Important:** Only 27% of orders have customer IDs (online orders + loyalty members)

**Query Example:**
```sql
-- Customer segmentation analysis
SELECT
    customer_segment,
    COUNT(DISTINCT customer_id) as customer_count,
    ROUND(AVG(lifetime_value), 2) as avg_lifetime_value,
    ROUND(AVG(lifetime_order_count), 1) as avg_orders
FROM fct_customer_orders
WHERE order_date = (
    SELECT MAX(order_date)
    FROM fct_customer_orders
)
GROUP BY customer_segment
ORDER BY avg_lifetime_value DESC;
```

---

### 6. `fct_payment_methods_daily`
**Grain:** `restaurant_id`, `location_slug`, `payment_type`, `payment_date`

**Use Cases:**
- Payment method mix trends
- Tip % by payment type
- Cash vs credit analysis
- Transaction fee estimation

**Key Metrics:**
- `total_amount` - Total payments of this type
- `payment_count` - Number of transactions
- `tip_percentage` - Tip as % of payment amount
- `avg_payment_amount` - Average transaction size

**Query Example:**
```sql
-- Payment method mix and tip analysis
SELECT
    payment_type,
    COUNT(*) as days,
    ROUND(SUM(total_amount), 2) as total_revenue,
    ROUND(AVG(tip_percentage), 1) as avg_tip_pct,
    ROUND(AVG(avg_payment_amount), 2) as avg_transaction
FROM fct_payment_methods_daily
WHERE payment_date >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY payment_type
ORDER BY total_revenue DESC;
```

---

## Data Quality Tests

All fact tables include automated tests:

### Schema Tests (`schema.yml`)
- ✅ `not_null` - No null values in key columns
- ✅ `expression_is_true` - Revenue >= 0, quantities > 0
- ✅ `accepted_values` - Customer segments are valid

### Custom Tests (`tests/`)
- ✅ `revenue_reconciliation.sql` - Daily totals match hourly rollups
- ✅ `minimum_daily_orders.sql` - Catches pipeline failures
- ✅ `no_future_dates.sql` - Prevents date parsing bugs
- ✅ `labor_pct_sanity_check.sql` - Labor % within 0-100%

**Run tests:**
```bash
dbt test --select fct_revenue_hourly fct_revenue_daily fct_product_mix_daily fct_labor_daily fct_customer_orders fct_payment_methods_daily
```

---

## Build Order

Dependencies are handled automatically by dbt, but for reference:

1. **Staging tables** → `stg_toast__*`
2. **Intermediate** → `int_orders_enriched`
3. **Fact tables:**
   - `fct_revenue_hourly` (no dependencies on other facts)
   - `fct_revenue_daily` (depends on `fct_revenue_hourly`)
   - `fct_product_mix_daily` (no dependencies)
   - `fct_labor_daily` (depends on `fct_revenue_daily`)
   - `fct_customer_orders` (no dependencies)
   - `fct_payment_methods_daily` (no dependencies)

**Build all:**
```bash
dbt run --select int_orders_enriched+ fct_revenue_hourly+ fct_revenue_daily fct_product_mix_daily fct_labor_daily fct_customer_orders fct_payment_methods_daily
```

---

## Performance Notes

- **Materialization:** All fact tables use `materialized='table'` for fast query performance
- **Row counts (7 months of data):**
  - `fct_revenue_hourly`: ~30,000 rows (14 locations × ~150 days × ~14 hours/day)
  - `fct_revenue_daily`: ~2,100 rows (14 locations × 150 days)
  - `fct_product_mix_daily`: ~400,000 rows (many items × days)
  - `fct_labor_daily`: ~3,200 rows (530 employees × varying shifts)
  - `fct_customer_orders`: ~47,000 rows (27% of 171K orders)
  - `fct_payment_methods_daily`: ~5,000 rows (14 locations × 5 payment types × 150 days)

- **Query performance:** All tables indexed by grain columns, sub-second queries in MotherDuck

---

## Data Insights (Jan 2026)

Based on exploration queries:

- **Total Revenue:** $3.2M over 7 months (~$460K/month)
- **Order Volume:** 168K orders (800/day across all locations)
- **Top Channel:** Online ordering (26% of revenue, 21% of orders)
- **Top Payment:** Credit cards (62% of revenue)
- **Peak Hours:** 11am-1pm (60K+ orders)
- **Labor:** 530 employees, avg 5.76 hour shifts, labor data is clean
- **Customer Capture:** 27% of orders have customer IDs (online + loyalty)

---

## Interview Talking Points

When discussing these fact tables in your interview:

1. **Grain decisions:** "I chose hourly grain for revenue because Query 10 showed 161 orders at 10pm vs 25,798 at noon - massive hourly variance that daily grain would hide."

2. **Data quality:** "I found a date parsing bug in the payments table (year 0025) and built `no_future_dates.sql` test to catch it automatically."

3. **Customer analytics:** "Only 27% of orders have customer IDs, but that's 47K orders - enough for meaningful cohort analysis and LTV calculations."

4. **Revenue reconciliation:** "Orders, checks, and payments reconcile to within 0.5% ($13K variance on $3.2M), so I used orders as the source of truth and built a test to monitor this."

5. **Labor insights:** "I joined labor with revenue to calculate labor % of sales and sales per labor hour - critical metrics for restaurant profitability."
