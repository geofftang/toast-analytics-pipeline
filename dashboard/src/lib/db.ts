import { DuckDBInstance, type DuckDBConnection } from "@duckdb/node-api"
import { resolve } from "path"

/**
 * DuckDB data layer.
 *
 * Local-first by default: queries run against the dbt `dev` warehouse file
 * (../data/warehouse.duckdb) with zero credentials — clone, build, run.
 * The warehouse is ATTACHed under the alias `restaurant_analytics`, so the
 * SQL in the API routes (which qualifies tables as `restaurant_analytics.<table>`)
 * resolves identically on local DuckDB and on MotherDuck.
 *
 * Prod (MotherDuck): set MOTHERDUCK_TOKEN and DUCKDB_MODE=motherduck. The
 * MotherDuck database `restaurant_analytics` becomes the catalog directly, so
 * the same qualified table names resolve without an ATTACH.
 *
 * Replaces the previous implementation, which spawned the DuckDB CLI via a
 * shell script once per query — a subprocess-per-query anti-pattern that
 * couldn't run locally and reconnected on every call.
 */

const LOCAL_DB_PATH = process.env.DUCKDB_DATABASE
  ? resolve(process.env.DUCKDB_DATABASE)
  : resolve(process.cwd(), "..", "data", "warehouse.duckdb")

const USE_MOTHERDUCK =
  !!process.env.MOTHERDUCK_TOKEN && process.env.DUCKDB_MODE === "motherduck"

// Cache the connection across requests and across Next.js dev HMR reloads
// (the module is re-imported on hot reload; a module-local would leak handles).
const globalForDuck = globalThis as unknown as {
  _duckConn?: Promise<DuckDBConnection>
}

async function getConnection(): Promise<DuckDBConnection> {
  if (!globalForDuck._duckConn) {
    globalForDuck._duckConn = (async () => {
      if (USE_MOTHERDUCK) {
        const instance = await DuckDBInstance.create("md:restaurant_analytics", {
          motherduck_token: process.env.MOTHERDUCK_TOKEN!,
        })
        return instance.connect()
      }
      const instance = await DuckDBInstance.create(":memory:")
      const connection = await instance.connect()
      await connection.run(
        `ATTACH '${LOCAL_DB_PATH}' AS restaurant_analytics (READ_ONLY)`
      )
      return connection
    })().catch((err) => {
      // Reset so the next request retries instead of caching a dead promise.
      globalForDuck._duckConn = undefined
      throw err
    })
  }
  return globalForDuck._duckConn
}

export async function query<T = Record<string, unknown>>(
  sql: string
): Promise<T[]> {
  const connection = await getConnection()
  const reader = await connection.runAndReadAll(sql)
  // getRowObjectsJson() yields JSON-safe values (numbers as strings); every
  // call site coerces with Number(), matching the old `duckdb -json` output.
  return reader.getRowObjectsJson() as T[]
}
