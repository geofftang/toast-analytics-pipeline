import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // DuckDB ships a native binding (.node) per platform. Let Next load it at
  // runtime via require() instead of trying to bundle every platform's binary.
  serverExternalPackages: ["@duckdb/node-api", "@duckdb/node-bindings"],
};

export default nextConfig;
