"use client"

import { useEffect, useState } from "react"
import { MetricCard } from "@/components/metric-card"
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card"
import { Badge } from "@/components/ui/badge"
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select"
import { WeekComparisonChart } from "@/components/charts/week-comparison-chart"
import { HorizontalBarChart } from "@/components/charts/horizontal-bar-chart"
import { MenuMoversTable } from "@/components/menu-movers-table"
import Link from "next/link"
import { CalendarDays, AlertCircle, RefreshCw } from "lucide-react"

interface Location {
  location_id: string
  location_name: string
}

interface PulseData {
  today: {
    revenue: number
    orders: number
    avgCheck: number
    customers: number
    vsLastWeek: number
    dayName: string
    date: string
  }
  period: {
    wtd: number
    wtdChange: number
    mtd: number
    mtdChange: number
    ytd: number
  }
  weekComparison: { date: string; thisWeek: number; lastWeek: number }[]
  rising: { item: string; thisWeek: number; lastWeek: number; change: number; pctChange: number }[]
  falling: { item: string; thisWeek: number; lastWeek: number; change: number; pctChange: number }[]
  channelMix: { label: string; value: number }[]
  daypartMix: { label: string; value: number }[]
  _meta?: {
    dataAsOf: string
    generatedAt: string
    cached: boolean
    locationId: string
  }
}

export default function PulsePage() {
  const [locations, setLocations] = useState<Location[]>([])
  const [locationsError, setLocationsError] = useState(false)
  const [selectedLocation, setSelectedLocation] = useState("all")
  const [data, setData] = useState<PulseData | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  // Fetch locations on mount
  useEffect(() => {
    fetch("/api/locations")
      .then((res) => {
        if (!res.ok) throw new Error("Failed to fetch")
        return res.json()
      })
      .then((data) => {
        setLocations(data.locations || [])
        setLocationsError(false)
      })
      .catch((err) => {
        console.error("Failed to fetch locations:", err)
        setLocationsError(true)
      })
  }, [])

  // Fetch pulse data when location changes
  useEffect(() => {
    // Intentional: setLoading before fetch so the skeleton shows immediately on location change.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setLoading(true)
    setError(null)
    fetch(`/api/pulse?location=${selectedLocation}`)
      .then((res) => {
        if (!res.ok) throw new Error("Failed to fetch data")
        return res.json()
      })
      .then((data) => {
        setData(data)
        setLoading(false)
      })
      .catch((err) => {
        setError(err.message)
        setLoading(false)
      })
  }, [selectedLocation])

  const formatDate = (dateStr: string) => {
    if (!dateStr) return ""
    const date = new Date(dateStr)
    return date.toLocaleDateString("en-US", {
      month: "short",
      day: "numeric",
      year: "numeric",
    })
  }

  // Check if we're in a partial week (useful context for users)
  const getDaysIntoWeek = () => {
    if (!data?.today.date) return 0
    const date = new Date(data.today.date)
    return date.getDay() || 7 // Sunday = 7
  }

  const isPartialWeek = getDaysIntoWeek() < 5 // Less than Friday

  if (error) {
    return (
      <div className="flex min-h-screen items-center justify-center">
        <div className="text-center">
          <AlertCircle className="mx-auto h-12 w-12 text-destructive mb-4" />
          <p className="text-destructive text-lg font-medium">Error loading data</p>
          <p className="text-muted-foreground mt-2">{error}</p>
          <button
            onClick={() => window.location.reload()}
            className="mt-4 inline-flex items-center gap-2 text-sm text-primary hover:underline"
          >
            <RefreshCw className="h-4 w-4" />
            Try again
          </button>
        </div>
      </div>
    )
  }

  return (
    <div className="min-h-screen">
      {/* Header — 3px ember top rule is the brand signature */}
      <header className="border-b border-t-[3px] border-t-primary bg-card/70 backdrop-blur-sm sticky top-0 z-10">
        <div className="mx-auto max-w-7xl px-6 py-4">
          <div className="flex items-center justify-between">
            <div className="flex items-center gap-3">
              <div className="bg-primary text-primary-foreground font-display flex h-9 w-9 items-center justify-center rounded-lg text-lg font-bold">
                B
              </div>
              <div>
                <h1 className="font-display text-2xl font-bold tracking-tight">Burger Barn</h1>
                <p className="text-muted-foreground text-xs font-medium uppercase tracking-widest">
                  Daily Pulse
                </p>
              </div>
            </div>
            <nav className="hidden items-center gap-1 text-sm md:flex">
              <Link href="/" className="bg-primary/10 text-primary rounded-md px-3 py-1.5 font-medium">
                Daily Pulse
              </Link>
              <Link
                href="/insights"
                className="text-muted-foreground hover:text-foreground rounded-md px-3 py-1.5 font-medium transition-colors"
              >
                Retention Analytics
              </Link>
            </nav>
            <div className="flex items-center gap-4">
              {locationsError ? (
                <Select disabled>
                  <SelectTrigger className="w-[180px]">
                    <SelectValue placeholder="Failed to load" />
                  </SelectTrigger>
                </Select>
              ) : (
                <Select value={selectedLocation} onValueChange={setSelectedLocation}>
                  <SelectTrigger className="w-[180px]">
                    <SelectValue placeholder="Select location" />
                  </SelectTrigger>
                  <SelectContent>
                    {locations.map((loc) => (
                      <SelectItem key={loc.location_id} value={loc.location_id}>
                        {loc.location_name}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              )}
              {data?.today.date && (
                <div className="text-muted-foreground flex items-center gap-2 text-sm">
                  <CalendarDays className="h-4 w-4" />
                  <span>
                    {data.today.dayName} &mdash; {formatDate(data.today.date)}
                  </span>
                  {data._meta?.cached && (
                    <Badge variant="outline" className="text-xs">
                      Cached
                    </Badge>
                  )}
                </div>
              )}
            </div>
          </div>
        </div>
      </header>

      {loading ? (
        <main className="mx-auto max-w-7xl px-6 py-8 space-y-10">
          <div className="grid grid-cols-2 gap-4 md:grid-cols-4 lg:grid-cols-5">
            {Array.from({ length: 5 }).map((_, i) => (
              <div key={i} className="h-24 rounded-lg bg-muted animate-pulse" />
            ))}
          </div>
          <div className="grid grid-cols-3 gap-4">
            {Array.from({ length: 3 }).map((_, i) => (
              <div key={i} className="h-24 rounded-lg bg-muted animate-pulse" />
            ))}
          </div>
          <div className="h-56 rounded-lg bg-muted animate-pulse" />
          <div className="grid gap-6 lg:grid-cols-2">
            <div className="h-64 rounded-lg bg-muted animate-pulse" />
            <div className="space-y-6">
              <div className="h-28 rounded-lg bg-muted animate-pulse" />
              <div className="h-28 rounded-lg bg-muted animate-pulse" />
            </div>
          </div>
        </main>
      ) : data ? (
        <main className="mx-auto max-w-7xl px-6 py-8">
          {/* Empty data state */}
          {data.today.revenue === 0 && data.today.orders === 0 ? (
            <div className="text-center py-12">
              <p className="text-muted-foreground text-lg">No sales data for this period</p>
              <p className="text-muted-foreground text-sm mt-2">
                Try selecting a different location or check back after data loads
              </p>
            </div>
          ) : (
            <div className="space-y-10">
              {/* Hero Metrics - Top Row */}
              <section>
                <div className="flex items-center gap-2 mb-4">
                  <h2 className="text-base font-semibold border-b border-border/50 pb-2 w-full">
                    Yesterday&apos;s Performance
                  </h2>
                </div>
                <div className="grid grid-cols-2 gap-4 md:grid-cols-4 lg:grid-cols-5">
                  <MetricCard
                    title="Revenue"
                    value={data.today.revenue}
                    format="currency"
                    change={data.today.vsLastWeek}
                    changeLabel="vs last week"
                    size="large"
                    className="col-span-2 md:col-span-1"
                  />
                  <MetricCard title="Orders" value={data.today.orders} format="number" />
                  <MetricCard title="Avg Check" value={data.today.avgCheck} format="currency" />
                  <MetricCard title="Customer Visits" value={data.today.customers} format="number" />
                  <MetricCard
                    title="vs Last Week"
                    value={data.today.vsLastWeek}
                    format="percent"
                    className="hidden lg:block"
                  />
                </div>
              </section>

              {/* Period Summary */}
              <section>
                <div className="flex items-center gap-2 mb-4">
                  <h2 className="text-base font-semibold border-b border-border/50 pb-2 flex-1">
                    Period Summary
                  </h2>
                  {isPartialWeek && (
                    <Badge variant="outline" className="text-xs">
                      Partial week ({getDaysIntoWeek()} days)
                    </Badge>
                  )}
                </div>
                <div className="grid grid-cols-2 gap-4 md:grid-cols-3 lg:grid-cols-5">
                  <MetricCard
                    title="Week to Date"
                    value={data.period.wtd}
                    format="currency"
                    change={data.period.wtdChange}
                    changeLabel="vs last week"
                  />
                  <MetricCard
                    title="Month to Date"
                    value={data.period.mtd}
                    format="currency"
                    change={data.period.mtdChange}
                    changeLabel="vs last month"
                  />
                  <MetricCard
                    title="Year to Date"
                    value={data.period.ytd}
                    format="currency"
                    className="col-span-2 md:col-span-1"
                  />
                </div>
              </section>

              {/* Week Comparison Chart */}
              <section>
                <Card className="border-0 ring-1 ring-border/30 shadow-none">
                  <CardHeader className="pb-2">
                    <CardTitle className="text-lg font-semibold">This Week vs Last Week</CardTitle>
                  </CardHeader>
                  <CardContent>
                    <WeekComparisonChart data={data.weekComparison} />
                  </CardContent>
                </Card>
              </section>

              {/* Bottom Grid - Menu Movers + Mix Cards */}
              <section className="grid gap-6 lg:grid-cols-2">
                {/* Menu Movers */}
                <Card className="border-0 ring-1 ring-border/30 shadow-none">
                  <CardHeader className="pb-2">
                    <div className="flex items-center justify-between">
                      <CardTitle className="text-lg font-semibold">Menu Movers (WTD)</CardTitle>
                      <span className="text-xs text-muted-foreground">by units sold</span>
                    </div>
                  </CardHeader>
                  <CardContent className="space-y-6">
                    <div>
                      <h3 className="text-positive mb-2 flex items-center gap-2 text-sm font-medium">
                        <span className="bg-positive/20 h-2 w-2 rounded-full" />
                        Rising
                      </h3>
                      {data.rising.length > 0 ? (
                        <MenuMoversTable data={data.rising} type="rising" />
                      ) : (
                        <p className="text-muted-foreground text-sm">No rising items this week</p>
                      )}
                    </div>
                    <div>
                      <h3 className="text-negative mb-2 flex items-center gap-2 text-sm font-medium">
                        <span className="bg-negative/20 h-2 w-2 rounded-full" />
                        Falling
                      </h3>
                      {data.falling.length > 0 ? (
                        <MenuMoversTable data={data.falling} type="falling" />
                      ) : (
                        <p className="text-muted-foreground text-sm">No declining items this week</p>
                      )}
                    </div>
                  </CardContent>
                </Card>

                {/* Mix Cards */}
                <div className="space-y-6">
                  <Card className="border-0 ring-1 ring-border/30 shadow-none">
                    <CardHeader className="pb-2">
                      <CardTitle className="text-lg font-semibold">Channel Mix (WTD)</CardTitle>
                    </CardHeader>
                    <CardContent>
                      <HorizontalBarChart data={data.channelMix} color="#e07d39" />
                    </CardContent>
                  </Card>

                  <Card className="border-0 ring-1 ring-border/30 shadow-none">
                    <CardHeader className="pb-2">
                      <CardTitle className="text-lg font-semibold">Daypart Mix (WTD)</CardTitle>
                    </CardHeader>
                    <CardContent>
                      <HorizontalBarChart data={data.daypartMix} color="#2c7f8c" />
                    </CardContent>
                  </Card>
                </div>
              </section>
            </div>
          )}
        </main>
      ) : null}
    </div>
  )
}
