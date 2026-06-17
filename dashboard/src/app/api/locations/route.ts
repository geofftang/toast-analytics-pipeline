import { NextResponse } from "next/server"
import { getCached, setCache } from "@/lib/cache"
import { VALID_LOCATIONS } from "@/lib/config"

const CACHE_KEY = "locations"

export async function GET() {
  // Check cache first
  const cached = getCached(CACHE_KEY)
  if (cached) {
    return NextResponse.json(cached)
  }

  // Use static whitelist - no DB query needed
  // location_id is the URL key, location_name is what user sees
  const locations = Object.entries(VALID_LOCATIONS).map(([id, name]) => ({
    location_id: id,
    location_name: name,
  }))

  const response = { locations }

  // Cache it
  setCache(CACHE_KEY, response)

  return NextResponse.json(response)
}
