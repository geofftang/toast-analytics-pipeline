"use client"

import { useEffect, useState } from "react"
import Link from "next/link"
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card"
import { AlertCircle, RefreshCw } from "lucide-react"

interface InsightsData {
  segments: { segment: string; customers: number; pctCustomers: number; avgLtv: number; pctRevenue: number }[]
  predictors: { dimension: string; value: string; customers: number; returnRate: number }[]
  window14: { window: string; customers: number; avgLtv: number }[]
  churn: { status: string; customers: number; monthlyRevenue: number }[]
}

const usd = (n: number) =>
  new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 0 }).format(n)

const CHURN_COLOR: Record<string, string> = {
  Active: "text-positive",
  "At Risk": "text-[oklch(0.72_0.15_75)]",
  Critical: "text-[oklch(0.65_0.18_45)]",
  Lost: "text-negative",
}

function SectionHeading({ children }: { children: React.ReactNode }) {
  return (
    <h2 className="text-base font-semibold border-b border-border/50 pb-2 mb-4">{children}</h2>
  )
}

// Two-series proportional bar: share of customers vs share of revenue.
function ShareBar({ label, pctCustomers, pctRevenue }: { label: string; pctCustomers: number; pctRevenue: number }) {
  return (
    <div className="grid grid-cols-[5rem_1fr] items-center gap-3">
      <span className="text-sm font-medium">{label}</span>
      <div className="space-y-1.5">
        <div className="flex items-center gap-2">
          <div className="h-3 rounded-sm bg-muted-foreground/30" style={{ width: `${pctCustomers}%` }} />
          <span className="text-muted-foreground text-xs tabular-nums">{pctCustomers}% of customers</span>
        </div>
        <div className="flex items-center gap-2">
          <div className="bg-primary h-3 rounded-sm" style={{ width: `${pctRevenue}%` }} />
          <span className="text-xs tabular-nums font-medium">{pctRevenue}% of revenue</span>
        </div>
      </div>
    </div>
  )
}

// Single return-rate bar (0-100%).
function RateBar({ value, rate, accent }: { value: string; rate: number; accent: string }) {
  return (
    <div className="grid grid-cols-[7rem_1fr_3rem] items-center gap-3">
      <span className="text-sm">{value}</span>
      <div className="bg-muted h-6 rounded-sm overflow-hidden">
        <div className="h-full rounded-sm" style={{ width: `${rate}%`, backgroundColor: accent }} />
      </div>
      <span className="text-sm font-display font-semibold tabular-nums text-right">{rate}%</span>
    </div>
  )
}

export default function InsightsPage() {
  const [data, setData] = useState<InsightsData | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    fetch("/api/insights")
      .then((res) => {
        if (!res.ok) throw new Error("Failed to load insights")
        return res.json()
      })
      .then(setData)
      .catch((err) => setError(err.message))
  }, [])

  if (error) {
    return (
      <div className="flex min-h-screen items-center justify-center">
        <div className="text-center">
          <AlertCircle className="text-destructive mx-auto mb-4 h-12 w-12" />
          <p className="text-destructive text-lg font-medium">Error loading insights</p>
          <p className="text-muted-foreground mt-2">{error}</p>
          <button
            onClick={() => window.location.reload()}
            className="text-primary mt-4 inline-flex items-center gap-2 text-sm hover:underline"
          >
            <RefreshCw className="h-4 w-4" /> Try again
          </button>
        </div>
      </div>
    )
  }

  const loyal = data?.segments.find((s) => s.segment === "Loyal")
  const online = data?.predictors.find((p) => p.dimension === "Channel" && p.value === "Online")
  const pos = data?.predictors.find((p) => p.dimension === "Channel" && p.value === "POS")
  const within = data?.window14.find((w) => w.window === "Within 14 days")
  const after = data?.window14.find((w) => w.window === "After 14 days")
  const ltvMultiple = within && after && after.avgLtv ? (within.avgLtv / after.avgLtv).toFixed(1) : null

  const byDimension = (dim: string) =>
    (data?.predictors.filter((p) => p.dimension === dim) ?? []).sort((a, b) => b.returnRate - a.returnRate)

  return (
    <div className="min-h-screen">
      {/* Header — shared ember top-rule signature + nav */}
      <header className="border-t-primary bg-card/70 sticky top-0 z-10 border-b border-t-[3px] backdrop-blur-sm">
        <div className="mx-auto max-w-7xl px-6 py-4">
          <div className="flex items-center justify-between">
            <div className="flex items-center gap-3">
              <div className="bg-primary text-primary-foreground font-display flex h-9 w-9 items-center justify-center rounded-lg text-lg font-bold">
                B
              </div>
              <div>
                <h1 className="font-display text-2xl font-bold tracking-tight">Burger Barn</h1>
                <p className="text-muted-foreground text-xs font-medium tracking-widest uppercase">
                  Customer Intelligence
                </p>
              </div>
            </div>
            <nav className="flex items-center gap-1 text-sm">
              <Link href="/" className="text-muted-foreground hover:text-foreground rounded-md px-3 py-1.5 font-medium transition-colors">
                Daily Pulse
              </Link>
              <Link href="/insights" className="bg-primary/10 text-primary rounded-md px-3 py-1.5 font-medium">
                Retention Analytics
              </Link>
            </nav>
          </div>
        </div>
      </header>

      {!data ? (
        <main className="mx-auto max-w-7xl px-6 py-8 space-y-10">
          <div className="grid grid-cols-3 gap-4">
            {Array.from({ length: 3 }).map((_, i) => (
              <div key={i} className="h-28 rounded-lg bg-muted animate-pulse" />
            ))}
          </div>
          <div className="h-64 rounded-lg bg-muted animate-pulse" />
          <div className="h-64 rounded-lg bg-muted animate-pulse" />
        </main>
      ) : (
        <main className="mx-auto max-w-7xl px-6 py-8 space-y-10">
          {/* Synthetic-data disclosure — up front, not buried */}
          <div className="bg-muted/40 text-muted-foreground rounded-lg border border-border/40 px-4 py-3 text-sm">
            <span className="text-foreground font-medium">Synthetic demo data.</span> These views show the
            retention analytics this pipeline produces, computed over a generated dataset whose behavior is modeled on
            realistic restaurant patterns. The numbers are illustrative, not a real client&apos;s — see the project
            README for the real-engagement case study.
          </div>

          {/* Hero — the headline metrics this analysis surfaces */}
          <section className="grid gap-4 md:grid-cols-3">
            <Card className="border-0 bg-muted/25 shadow-none">
              <CardContent className="pt-5">
                <p className="text-muted-foreground text-xs font-medium tracking-[0.08em]">REVENUE CONCENTRATION</p>
                <p className="font-display mt-2 text-4xl font-semibold tabular-nums">{loyal?.pctRevenue}%</p>
                <p className="text-muted-foreground mt-2 text-sm">
                  of revenue comes from the <span className="text-foreground font-medium">{loyal?.pctCustomers}%</span> of
                  customers who are <span className="text-primary font-medium">Loyal</span>
                </p>
              </CardContent>
            </Card>
            <Card className="border-0 bg-muted/25 shadow-none">
              <CardContent className="pt-5">
                <p className="text-muted-foreground text-xs font-medium tracking-[0.08em]">RETURN RATE BY FIRST CHANNEL</p>
                <p className="font-display mt-2 text-4xl font-semibold tabular-nums">
                  {online?.returnRate}%<span className="text-muted-foreground text-2xl"> vs {pos?.returnRate}%</span>
                </p>
                <p className="text-muted-foreground mt-2 text-sm">
                  online-first customers return vs <span className="text-foreground font-medium">POS</span>-first —
                  the widest spread among first-order attributes
                </p>
              </CardContent>
            </Card>
            <Card className="border-0 bg-muted/25 shadow-none">
              <CardContent className="pt-5">
                <p className="text-muted-foreground text-xs font-medium tracking-[0.08em]">THE 14-DAY WINDOW</p>
                <p className="font-display mt-2 text-4xl font-semibold tabular-nums">{ltvMultiple}×</p>
                <p className="text-muted-foreground mt-2 text-sm">
                  higher lifetime value when a second order lands{" "}
                  <span className="text-foreground font-medium">within 14 days</span> of the first
                </p>
              </CardContent>
            </Card>
          </section>

          {/* Customer value pyramid */}
          <section>
            <SectionHeading>Where the revenue concentrates</SectionHeading>
            <Card className="border-0 ring-1 ring-border/30 shadow-none">
              <CardContent className="space-y-4 pt-5">
                {data.segments.map((s) => (
                  <ShareBar key={s.segment} label={s.segment} pctCustomers={s.pctCustomers} pctRevenue={s.pctRevenue} />
                ))}
                <p className="text-muted-foreground border-t border-border/40 pt-3 text-xs">
                  Loyal customers (≥8 visit-days) average {loyal && usd(loyal.avgLtv)} lifetime value — retention, not
                  acquisition, is where the margin is.
                </p>
              </CardContent>
            </Card>
          </section>

          {/* Return rate by first-order profile */}
          <section>
            <SectionHeading>Return rate by first-order profile</SectionHeading>
            <div className="grid gap-6 lg:grid-cols-3">
              {[
                { dim: "Channel", color: "#e07d39", note: "First-order acquisition channel" },
                { dim: "Daypart", color: "#2c7f8c", note: "Time of first visit" },
                { dim: "Beverage", color: "#9a8c98", note: "Beverage on first order" },
              ].map(({ dim, color, note }) => (
                <Card key={dim} className="border-0 ring-1 ring-border/30 shadow-none">
                  <CardHeader className="pb-2">
                    <CardTitle className="text-base font-semibold">{dim}</CardTitle>
                    <p className="text-muted-foreground text-xs">{note}</p>
                  </CardHeader>
                  <CardContent className="space-y-3 pt-2">
                    {byDimension(dim).map((p) => (
                      <RateBar key={p.value} value={p.value} rate={p.returnRate} accent={color} />
                    ))}
                  </CardContent>
                </Card>
              ))}
            </div>
            <p className="text-muted-foreground mt-3 text-xs">
              Return rate = share of first-time customers who came back at least once. Channel shows the widest spread —
              the actionable lever.
            </p>
          </section>

          {/* Repeat-customer health */}
          <section>
            <SectionHeading>Repeat-customer health</SectionHeading>
            <Card className="border-0 ring-1 ring-border/30 shadow-none">
              <CardHeader className="pb-2">
                <p className="text-muted-foreground text-xs">by recency of last order</p>
              </CardHeader>
              <CardContent className="space-y-4 pt-2">
                <div className="grid grid-cols-2 gap-3">
                  {data.churn.map((c) => (
                    <div key={c.status} className="bg-muted/30 rounded-lg px-4 py-3">
                      <p className={`text-sm font-medium ${CHURN_COLOR[c.status] ?? ""}`}>{c.status}</p>
                      <p className="font-display mt-1 text-2xl font-semibold tabular-nums">
                        {c.customers.toLocaleString()}
                      </p>
                      <p className="text-muted-foreground text-xs">{usd(c.monthlyRevenue)}/mo run-rate</p>
                    </div>
                  ))}
                </div>
                {(() => {
                  const atRisk = data.churn
                    .filter((c) => c.status === "At Risk" || c.status === "Critical")
                    .reduce((sum, c) => sum + c.monthlyRevenue, 0)
                  return (
                    <p className="border-t border-border/40 pt-3 text-sm">
                      <span className="text-foreground font-display text-lg font-semibold">{usd(atRisk)}/mo</span>
                      <span className="text-muted-foreground"> in monthly run-rate is At Risk or Critical — the win-back target.</span>
                    </p>
                  )
                })()}
              </CardContent>
            </Card>
          </section>

        </main>
      )}
    </div>
  )
}
