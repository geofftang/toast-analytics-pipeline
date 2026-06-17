# restaurant-analytics

End-to-end analytics product for multi-location restaurant operations — Toast POS data ingested via SFTP to S3, transformed with dbt on DuckDB, served through a Next.js dashboard with two views: a daily operating pulse and a customer-retention intelligence view.

Built solo as the analytics layer for a real multi-location restaurant engagement. This public version runs entirely on **synthetic data** (see [Synthetic data](#synthetic-data)) so it clones and runs with zero credentials — no real customer or client data is included.

```
Toast SFTP → S3 (Parquet, hive-partitioned) → dbt → DuckDB → Next.js dashboard
```

---

## The dashboard

Two views, one Toast→dbt→DuckDB pipeline behind them.

**Daily Pulse** (`/`) — the operating view. Yesterday's revenue, orders, average check, and customer visits with week-over-week deltas; week-to-date / month-to-date / year-to-date; a this-week-vs-last-week trend; menu movers (rising/falling by units); channel and daypart mix.

**Retention Analytics** (`/insights`) — the customer view. The retention analysis this pipeline produces:
- **Revenue concentration** — what share of revenue the small Loyal segment drives
- **Return rate by first-order profile** — first-order channel (the widest spread), daypart, and beverage
- **The 14-day window** — lifetime-value lift when a second order lands within 14 days of the first
- **Repeat-customer health** — a churn funnel (Active / At Risk / Critical / Lost) and the monthly run-rate at risk

---

## Case study — what the build surfaced

The real engagement was a pipeline and analytics layer for two multi-location restaurant groups. Two kinds of results came out of it.

**Data-quality catches** (the pipeline earning its keep):
- **Avg-of-averages bug** — daily revenue rollups were averaging hourly average-check figures instead of weighting by order count, skewing the headline metric. Fixed with `SUM(revenue)/SUM(orders)` from the hourly grain.
- **Cross-restaurant customer merge** — the customer LTV model partitioned by `customer_id` alone, merging the same phone/email across different restaurant groups into one inflated customer. Fixed by partitioning on `customer_id, restaurant_id`.
- **~400 DENIED payments inflating counts** — transaction counts included non-captured payments. Fixed by filtering to `status = 'CAPTURED'` in the revenue path.

**Analytical findings (from the real engagement)** — in the real client data, acquisition channel was the clearest signal of retention (online-first customers returned at a markedly higher rate than POS-first), an early second visit (within ~two weeks) tracked with roughly 2× higher lifetime value, and revenue concentrated heavily in a small loyal segment. These are observational patterns, not causal claims. The public demo's synthetic data is tuned to reproduce these *shapes* so the dashboard is non-trivial to explore — the on-screen numbers are generated, not the client's.

---

## Synthetic data

The public demo ships no real data. `scripts/generate_synthetic_data.py` builds a seeded, referentially-consistent Toast-shaped dataset for two fictional groups (Burger Barn, Metro Diner) across a rolling ~10-month window.

It is **customer-centric**: it models a customer population with repeat-visit behavior, and draws each customer's first-order attributes (channel / daypart / beverage) *conditioned on* their eventual loyalty — so those attributes genuinely predict retention in the output rather than being random noise. Effect sizes are tuned to realistic restaurant retention benchmarks. The calendar anchors to the run date (and `churn_status` is computed vs the current date), so the demo always shows current data on clone.

This is what makes the retention view demonstrable on public data: without modeled repeat behavior, every customer would be a one-time visitor and the analysis would be empty.

---

## Running locally

Clones and runs with no credentials — synthetic data, local DuckDB file.

**Prerequisites:** Python 3.11+, Node 18+.

```bash
# 1. Generate synthetic data
pip install dbt-duckdb faker pandas pyarrow
python3 scripts/generate_synthetic_data.py
#    → data/raw/toast/<table>/restaurant_id=*/date=<YYYY-MM>/part-0.parquet

# 2. Build the warehouse (staging → intermediate → marts, runs all dbt tests)
cd restaurant_analytics_dbt
dbt deps          # install dbt_utils + dbt_external_tables (first run only)
dbt build --profiles-dir . --target dev --vars 'raw_root: ../data/raw'
#    → data/warehouse.duckdb  (profiles.yml is tracked; no ~/.dbt setup needed)

# 3. Start the dashboard
cd ../dashboard
cp .env.example .env.local       # local dev needs no real values
npm install && npm run dev
#    → http://localhost:3000   (Daily Pulse + /insights)
```

**Prod target (optional):** set `DUCKDB_MODE=motherduck` + `MOTHERDUCK_TOKEN` to point the same SQL at a hosted MotherDuck warehouse; `dbt build --target prod` writes there. The local path needs none of this.

---

## Architecture

**Medallion layers:**

| Layer | Location | Role |
|---|---|---|
| Bronze | `s3://…/raw/toast/<table>/restaurant_id=*/date=*/*.parquet` | Source-shaped, immutable, hive-partitioned |
| Silver | `stg_toast__*` models | Typed, deduplicated, schema-validated |
| Gold | `fct_*` + `dim_*` models | Declared-grain facts + customer dimension, business-ready |

**Design decisions worth knowing:**

- **Rolling 3-day corrections window** — Toast exports include tip adjustments and voids up to 3 days after close, so the ingest force-re-pulls the last 3 days on every run; corrections land without manual intervention.
- **`validate_schema()` in the loader** — hard-fails on missing required columns, warns on new ones. Catches Toast schema drift without silently breaking the pipeline.
- **`var('raw_root')` on every source** — the same models run against `./data/raw` (local synthetic) or `s3://…` (prod) with no code change. One codebase, two byte-sources.

### dbt models

```
staging/       stg_toast__orders, checks, payments, items, timeentries
intermediate/  int_orders_enriched   (orders ⊕ payments ⊕ checks; DENIED payments excluded from tender mix)
marts/         fct_revenue_daily, fct_revenue_hourly,
               fct_product_mix_daily, fct_labor_daily,
               fct_payment_methods_daily, fct_customer_orders,
               fct_first_order_items, dim_customers
seeds/         location_mapping      (restaurant → location slug/name)
```

**Notable tests** (beyond the generic `not_null`/`accepted_values` floor):

- `revenue_reconciliation` — daily revenue facts must equal the hourly-grain rollup to the cent (catches aggregation bugs between the two materializations)
- `minimum_daily_orders` — rejects suspiciously low daily volumes (catches partial ingest)
- `labor_pct_sanity_check` — flags impossible labor % (`< 0` or `> 100`) as a data-quality guard
- `no_future_dates` — guards against the mixed 2/4-digit-year timestamp parsing Toast exports are prone to

---

## Ingest script

`scripts/fetch_toast_sftp.py` — downloads Toast CSV exports per location per day and writes Parquet to S3. Key behaviors:

- Days 1–3: force-repull regardless (catches voids, refunds, tip adjustments)
- Days 4–7: skip if already in S3 (idempotent via `head_object`)
- SFTP host-key verification via `known_hosts` (no `AutoAddPolicy`)
- Restaurant/location config from `secrets/restaurants.json` (gitignored); IDs and bucket from env, not hardcoded

The scheduled run is wired in `.github/workflows/daily-toast-ingest.yml` (ingest → `dbt build` → redeploy), parameterized entirely through repository secrets.

---

## Deliberately out of scope

Write-Audit-Publish atomicity, a data-contracts framework, a PII-tagging apparatus, dead-letter quarantine — all correct at team/warehouse scale, all over-engineering for a solo pilot. Noted so the absence reads as a decision, not an oversight.

---

## Setup for a real source

Copy `.env.example` → `.env`. Provision `secrets/restaurants.json` (SFTP credentials + location mapping) separately — it is gitignored and never committed.
