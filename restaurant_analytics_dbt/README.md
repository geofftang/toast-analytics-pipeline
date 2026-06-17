# restaurant_analytics_dbt

dbt project for the restaurant-analytics pipeline. Transforms raw Toast POS exports (Parquet on S3) into a set of business-ready fact tables and a customer dimension.

## Quick start (local dev)

```bash
# from repo root — generate synthetic data first
python3 scripts/generate_synthetic_data.py

# then install dbt packages + build
cd restaurant_analytics_dbt
dbt deps
dbt build --profiles-dir . --target dev --vars 'raw_root: ../data/raw'
```

`profiles.yml` is tracked in this directory (no secrets — the MotherDuck token comes from `MOTHERDUCK_TOKEN`), so `--profiles-dir .` works on a fresh clone with nothing in `~/.dbt`. The `dev` target writes to `../data/warehouse.duckdb` (a plain DuckDB file, no credentials needed). The `prod` target uses MotherDuck.

## Testing philosophy

Tests are designed to catch **transform logic errors**, not just table structure. The generic `not_null` / `accepted_values` tests are the floor; the load-bearing tests are the singular assertions:

| Test | What it catches |
|---|---|
| `revenue_reconciliation` | Daily revenue facts vs the hourly-grain rollup diverging by >$0.01 — catches aggregation bugs between the two materializations |
| `minimum_daily_orders` | Suspiciously low daily volume — typically means partial ingest, not real slow day |
| `labor_pct_sanity_check` | Impossible labor % (`< 0` or `> 100` of revenue) — a hard data-quality bound that flags clock-out / join errors |
| `no_future_dates` | Timestamp parsing bugs — Toast exports mix 2-digit and 4-digit years; this catches wrong-century parses |

The custom dbt tests in `tests/` return failing rows (standard dbt singular test pattern). A passing test is one with 0 rows returned.

## Source parameterization

All sources use `var('raw_root', 's3://your-s3-bucket/raw')` in `external_location`. This means:

```bash
# local (synthetic data)
dbt build --profiles-dir . --target dev --vars 'raw_root: ../data/raw'

# prod (S3 + MotherDuck; needs MOTHERDUCK_TOKEN)
dbt build --target prod
# (uses the default s3://… path; no --vars needed)
```

## Key design notes

**Grain declarations** — every fact table documents its grain in the model header comment, with `not_null` tests on the key columns. (Composite-key `unique` tests are a deliberate next step, not yet in place — the grain is asserted by construction in the `GROUP BY`, not yet guarded by a test.)

**Avg-of-averages fix** — `fct_revenue_daily` rolls up from `fct_revenue_hourly` using `SUM/SUM` for all ratio metrics (check size, party size, payments per order), not `AVG(avg_*)`. The hourly averages are intermediate computation only.

**Customer identity scope** — `fct_customer_orders` and `dim_customers` scope lifetime metrics to `(customer_id, restaurant_id)`. A customer who visits both restaurants is two independent identities (Toast doesn't cross-reference across locations). The `customer_lifetime` CTE explicitly groups by `restaurant_id` to prevent cross-restaurant merges.

**Delivery app placeholders** — DoorDash/UberEats orders share a handful of phone/email values across all orders. `fct_customer_orders` exposes `is_trackable_customer` to flag these out of retention/LTV analysis.
