import { Card, CardContent } from "@/components/ui/card"
import { cn } from "@/lib/utils"
import { TrendingUp, TrendingDown, Minus } from "lucide-react"

interface MetricCardProps {
  title: string
  value: string | number
  change?: number
  changeLabel?: string
  format?: "currency" | "number" | "percent"
  size?: "default" | "large"
  className?: string
}

function formatValue(value: string | number, format?: "currency" | "number" | "percent"): string {
  if (typeof value === "string") return value

  switch (format) {
    case "currency":
      return new Intl.NumberFormat("en-US", {
        style: "currency",
        currency: "USD",
        minimumFractionDigits: 0,
        maximumFractionDigits: 0,
      }).format(value)
    case "percent":
      return `${(value * 100).toFixed(1)}%`
    case "number":
    default:
      return new Intl.NumberFormat("en-US").format(value)
  }
}

function formatChange(change: number): string {
  const prefix = change > 0 ? "+" : ""
  return `${prefix}${(change * 100).toFixed(1)}%`
}

export function MetricCard({
  title,
  value,
  change,
  changeLabel = "vs last week",
  format,
  size = "default",
  className,
}: MetricCardProps) {
  const isPositive = change !== undefined && change > 0
  const isNegative = change !== undefined && change < 0
  const isNeutral = change !== undefined && change === 0

  return (
    <Card className={cn("border-0 shadow-none bg-muted/25", className)}>
      <CardContent className={cn("pt-4", size === "large" ? "pb-4" : "pb-3")}>
        <p className="text-muted-foreground text-xs font-medium tracking-[0.08em]">
          {title}
        </p>
        <p
          className={cn(
            "font-display font-semibold tracking-tight tabular-nums mt-1",
            size === "large" ? "text-4xl" : "text-2xl"
          )}
        >
          {formatValue(value, format)}
        </p>
        {change !== undefined && (
          <div className="mt-2 flex items-center gap-1.5">
            <div
              className={cn(
                "flex items-center gap-1 text-sm font-medium",
                isPositive && "text-positive",
                isNegative && "text-negative",
                isNeutral && "text-muted-foreground"
              )}
            >
              {isPositive && <TrendingUp className="h-3.5 w-3.5" />}
              {isNegative && <TrendingDown className="h-3.5 w-3.5" />}
              {isNeutral && <Minus className="h-3.5 w-3.5" />}
              <span>{formatChange(change)}</span>
            </div>
            <span className="text-muted-foreground text-xs">{changeLabel}</span>
          </div>
        )}
      </CardContent>
    </Card>
  )
}
