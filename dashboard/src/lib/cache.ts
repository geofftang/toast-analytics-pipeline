/**
 * File-based cache for dashboard data
 *
 * Why file-based instead of in-memory:
 * - In-memory Map doesn't share across serverless workers
 * - Next.js may spawn multiple isolates in production
 * - File system is shared and survives restarts
 *
 * Trade-offs:
 * - Slightly slower than memory (~5ms vs <1ms)
 * - Works reliably in all deployment scenarios
 */

import { readFileSync, writeFileSync, existsSync, mkdirSync, unlinkSync, readdirSync } from "fs"
import { join } from "path"

const CACHE_DIR = join(process.cwd(), ".cache")
const DEFAULT_TTL = 24 * 60 * 60 * 1000 // 24 hours

// Ensure cache directory exists
function ensureCacheDir() {
  if (!existsSync(CACHE_DIR)) {
    mkdirSync(CACHE_DIR, { recursive: true })
  }
}

function getCachePath(key: string): string {
  // Sanitize key for filesystem
  const safeKey = key.replace(/[^a-zA-Z0-9_-]/g, "_")
  return join(CACHE_DIR, `${safeKey}.json`)
}

interface CacheEntry {
  data: unknown
  timestamp: number
  ttl: number
}

export function getCached<T>(key: string): T | null {
  try {
    const path = getCachePath(key)
    if (!existsSync(path)) return null

    const content = readFileSync(path, "utf-8")
    const entry: CacheEntry = JSON.parse(content)

    // Check TTL
    if (Date.now() - entry.timestamp > entry.ttl) {
      // Expired - delete and return null
      try { unlinkSync(path) } catch {}
      return null
    }

    return entry.data as T
  } catch {
    return null
  }
}

export function setCache(key: string, data: unknown, ttl: number = DEFAULT_TTL): void {
  try {
    ensureCacheDir()
    const path = getCachePath(key)
    const entry: CacheEntry = {
      data,
      timestamp: Date.now(),
      ttl,
    }
    writeFileSync(path, JSON.stringify(entry))
  } catch (err) {
    console.error("Cache write failed:", err)
  }
}

export function invalidateCache(pattern?: string): number {
  try {
    ensureCacheDir()
    const files = readdirSync(CACHE_DIR)
    let count = 0

    for (const file of files) {
      if (!file.endsWith(".json")) continue

      if (!pattern || file.startsWith(pattern.replace(/[^a-zA-Z0-9_-]/g, "_"))) {
        try {
          unlinkSync(join(CACHE_DIR, file))
          count++
        } catch {}
      }
    }

    return count
  } catch {
    return 0
  }
}

export function getCacheStats(): { keys: string[]; size: number } {
  try {
    ensureCacheDir()
    const files = readdirSync(CACHE_DIR).filter(f => f.endsWith(".json"))
    return {
      keys: files.map(f => f.replace(".json", "")),
      size: files.length,
    }
  } catch {
    return { keys: [], size: 0 }
  }
}
