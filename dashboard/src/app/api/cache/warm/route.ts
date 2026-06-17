import { NextResponse } from "next/server"
import { invalidateCache } from "@/lib/cache"
import { VALID_LOCATIONS } from "@/lib/config"

// POST /api/cache/warm - Called by ETL after data load
// Invalidates old cache and warms fresh data for all locations
export async function POST() {
  try {
    // Clear existing cache
    const cleared = invalidateCache()
    console.log(`Cache cleared: ${cleared} entries`)

    // Warm cache for all locations by hitting the pulse endpoint
    const baseUrl = process.env.VERCEL_URL
      ? `https://${process.env.VERCEL_URL}`
      : `http://localhost:${process.env.PORT ?? 3000}`

    const locations = Object.keys(VALID_LOCATIONS)
    const results = await Promise.allSettled(
      locations.map(async (loc) => {
        const res = await fetch(`${baseUrl}/api/pulse?location=${loc}`)
        return { location: loc, status: res.status }
      })
    )

    const succeeded = results.filter((r) => r.status === "fulfilled").length
    const failed = results.filter((r) => r.status === "rejected").length

    return NextResponse.json({
      success: true,
      cleared,
      warmed: {
        succeeded,
        failed,
        total: locations.length,
      },
      timestamp: new Date().toISOString(),
    })
  } catch (error) {
    console.error("Cache warm failed:", error)
    return NextResponse.json(
      { success: false, error: "Cache warm failed" },
      { status: 500 }
    )
  }
}

// GET /api/cache/warm - Check cache status (for debugging)
export async function GET() {
  const { getCacheStats } = await import("@/lib/cache")
  const stats = getCacheStats()

  return NextResponse.json({
    cached: stats.keys,
    count: stats.size,
  })
}
