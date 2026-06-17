# Burger Barn — analytics dashboard

Next.js dashboard for the restaurant-analytics pipeline. Reads the dbt-built DuckDB warehouse and renders two views:

- **Daily Pulse** (`/`) — operating view: hero revenue metrics, week-over-week comparison, menu movers (rising/falling by units), channel/daypart mix.
- **Retention Analytics** (`/insights`) — revenue concentration by segment, return rate by first-order profile (channel/daypart/beverage), the 14-day-window LTV lift, and a churn funnel.

> Demo runs on **synthetic data** (`burger-barn`, `metro-diner`). The same code points at a hosted MotherDuck warehouse in production by setting two env vars.

## Run locally

```bash
# 1. Build the warehouse (from repo root)
python3 scripts/generate_synthetic_data.py
cd restaurant_analytics_dbt && dbt build --target dev --vars 'raw_root: ../data/raw'

# 2. Start the dashboard
cd ../dashboard
cp .env.example .env.local       # local dev needs no secrets
npm install
npm run dev                      # → http://localhost:3000
```

No credentials are required for local dev — the dashboard reads `../data/warehouse.duckdb` directly.

## Data layer

`src/lib/db.ts` connects to DuckDB via [`@duckdb/node-api`](https://www.npmjs.com/package/@duckdb/node-api) (the official Neo client, prebuilt for Apple Silicon). One connection is cached across requests.

- **Local (default):** an in-memory DuckDB instance with the warehouse file `ATTACH`ed as `restaurant_analytics` (read-only). Queries qualify tables as `restaurant_analytics.<table>`, so the exact same SQL resolves on local DuckDB and on MotherDuck.
- **Prod (MotherDuck):** set `DUCKDB_MODE=motherduck` + `MOTHERDUCK_TOKEN`. The MotherDuck database `restaurant_analytics` is the catalog, so no ATTACH is needed.

This replaced an earlier implementation that spawned the DuckDB CLI through a shell script once per query — it couldn't run locally and reconnected on every call.

## Structure

```
src/app/page.tsx           Daily Pulse UI (client component)
src/app/insights/page.tsx  Retention Analytics UI
src/app/api/pulse/         operating-metrics endpoint (CTE-batched DuckDB queries)
src/app/api/insights/      retention-analytics endpoint (segments, predictors, 14-day, churn)
src/app/api/locations/     location list (static whitelist)
src/app/api/cache/warm/    cache invalidation hook (called by ETL after load)
src/lib/db.ts              DuckDB connection + query()
src/lib/cache.ts           file-based response cache (24h TTL)
src/lib/config.ts          restaurant id + location whitelist
src/components/             metric cards, charts (Nivo), movers table
```

## Caching

`src/lib/cache.ts` is a file-based cache (`.cache/`, gitignored, 24h TTL). The pipeline POSTs `/api/cache/warm` after a data load to invalidate and pre-warm all locations.

## Theme

Custom design tokens in `src/app/globals.css` (OKLCH) — a warm-paper / ember / deep-teal identity with a Space Grotesk + Inter pairing. Not a default shadcn theme.
