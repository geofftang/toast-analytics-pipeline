"use client"

import { ResponsiveLine } from "@nivo/line"

interface WeekComparisonData {
  date: string
  thisWeek: number
  lastWeek: number
}

interface WeekComparisonChartProps {
  data: WeekComparisonData[]
}

export function WeekComparisonChart({ data }: WeekComparisonChartProps) {
  const chartData = [
    {
      id: "This Week",
      data: data.map((d) => ({ x: d.date, y: d.thisWeek })),
    },
    {
      id: "Last Week",
      data: data.map((d) => ({ x: d.date, y: d.lastWeek })),
    },
  ]

  return (
    <div className="w-full">
      <div className="flex justify-end gap-5 pr-5 pb-3 text-xs font-medium">
        <span className="flex items-center gap-1.5">
          <span className="inline-block h-2.5 w-2.5 rounded-full bg-[#e07d39]" />
          This Week
        </span>
        <span className="flex items-center gap-1.5 text-muted-foreground">
          <span className="inline-block h-2.5 w-2.5 rounded-full bg-[#b8ad9e]" />
          Last Week
        </span>
      </div>
      <div className="h-[280px]">
      <ResponsiveLine
        data={chartData}
        margin={{ top: 20, right: 20, bottom: 50, left: 60 }}
        xScale={{ type: "point" }}
        yScale={{
          type: "linear",
          min: "auto",
          max: "auto",
          stacked: false,
        }}
        curve="monotoneX"
        axisTop={null}
        axisRight={null}
        axisBottom={{
          tickSize: 0,
          tickPadding: 12,
          tickRotation: 0,
        }}
        axisLeft={{
          tickSize: 0,
          tickPadding: 12,
          tickRotation: 0,
          format: (value) =>
            new Intl.NumberFormat("en-US", {
              style: "currency",
              currency: "USD",
              notation: "compact",
              minimumFractionDigits: 0,
            }).format(value),
        }}
        colors={["#e07d39", "#b8ad9e"]}
        lineWidth={3}
        pointSize={8}
        pointColor={{ theme: "background" }}
        pointBorderWidth={2}
        pointBorderColor={{ from: "serieColor" }}
        enablePointLabel={false}
        useMesh={true}
        enableGridX={false}
        enableGridY={true}
        gridYValues={5}
        theme={{
          axis: {
            ticks: {
              text: {
                fill: "#78716c",
                fontSize: 12,
              },
            },
          },
          grid: {
            line: {
              stroke: "#e7e5e4",
              strokeWidth: 1,
            },
          },
          crosshair: {
            line: {
              stroke: "#e07d39",
              strokeWidth: 1,
              strokeOpacity: 0.5,
            },
          },
        }}
        legends={[]}
        motionConfig="gentle"
        tooltip={({ point }) => (
          <div className="bg-card rounded-lg border px-3 py-2 shadow-lg">
            <p className="text-muted-foreground text-xs">{point.data.xFormatted}</p>
            <p className="font-semibold">
              {new Intl.NumberFormat("en-US", {
                style: "currency",
                currency: "USD",
                minimumFractionDigits: 0,
              }).format(point.data.y as number)}
            </p>
          </div>
        )}
      />
      </div>
    </div>
  )
}
