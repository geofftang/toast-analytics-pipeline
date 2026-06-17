// Restaurant configuration
// Single-tenant dashboard; points at one restaurant in the warehouse.
// Synthetic data ships two restaurants (burger-barn, metro-diner) — see
// scripts/generate_synthetic_data.py.
export const RESTAURANT_ID = "burger-barn"

// Valid locations — whitelist to prevent SQL injection.
// Keys are internal IDs (used in the URL), values are the exact location_name
// as stored in the fact tables (see seeds/location_mapping.csv).
export const VALID_LOCATIONS: Record<string, string> = {
  all: "All Locations",
  downtown: "Downtown",
  eastside: "Eastside",
  midtown: "Midtown",
}

export const EXCLUDED_LOCATIONS: string[] = []

// Validate and sanitize location input
export function validateLocation(input: string | null): string {
  if (!input) return "all"
  const lower = input.toLowerCase()
  if (lower in VALID_LOCATIONS) return lower
  return "all" // fallback to safe default
}

// Get location filter SQL (safe - uses validated name from whitelist)
export function getLocationFilter(locationKey: string, alias?: string): string {
  if (locationKey === "all") return ""

  const locationName = VALID_LOCATIONS[locationKey]
  if (!locationName || locationName === "All Locations") return ""

  const prefix = alias ? `${alias}.` : ""
  // location_name is the column in the fact tables
  return `AND ${prefix}location_name = '${locationName}'`
}
