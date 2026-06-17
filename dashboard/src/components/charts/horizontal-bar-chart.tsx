"use client"

import { ResponsiveBar } from "@nivo/bar"

interface HorizontalBarData {
  label: string
  value: number
}

interface HorizontalBarChartProps {
  data: HorizontalBarData[]
  formatValue?: "currency" | "number" | "percent"
  color?: string
}

export function HorizontalBarChart({
  data,
  formatValue = "currency",
  color = "#e07d39",
}: HorizontalBarChartProps) {
  const chartData = data.map((d) => ({
    label: d.label,
    value: d.value,
  }))

  const formatFn = (value: number) => {
    switch (formatValue) {
      case "currency":
        return new Intl.NumberFormat("en-US", {
          style: "currency",
          currency: "USD",
          notation: "compact",
          minimumFractionDigits: 0,
        }).format(value)
      case "percent":
        return `${value.toFixed(0)}%`
      default:
        return new Intl.NumberFormat("en-US", { notation: "compact" }).format(value)
    }
  }

  return (
    <div className="h-[180px] w-full">
      <ResponsiveBar
        data={chartData}
        keys={["value"]}
        indexBy="label"
        layout="horizontal"
        margin={{ top: 10, right: 60, bottom: 10, left: 90 }}
        padding={0.4}
        valueScale={{ type: "linear" }}
        colors={[color]}
        borderRadius={4}
        axisTop={null}
        axisRight={null}
        axisBottom={null}
        axisLeft={{
          tickSize: 0,
          tickPadding: 12,
        }}
        enableGridY={false}
        enableLabel={true}
        label={(d) => formatFn(d.value as number)}
        labelSkipWidth={40}
        labelTextColor="#ffffff"
        theme={{
          axis: {
            ticks: {
              text: {
                fill: "#78716c",
                fontSize: 13,
                fontWeight: 500,
              },
            },
          },
        }}
        motionConfig="gentle"
        tooltip={({ data, value }) => (
          <div className="bg-card rounded-lg border px-3 py-2 shadow-lg">
            <p className="font-medium">{data.label}</p>
            <p className="text-muted-foreground text-sm">{formatFn(value)}</p>
          </div>
        )}
      />
    </div>
  )
}
