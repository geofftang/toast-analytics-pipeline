import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import { Badge } from "@/components/ui/badge"
import { TrendingUp, TrendingDown } from "lucide-react"
import { cn } from "@/lib/utils"

interface MenuMover {
  item: string
  thisWeek: number
  lastWeek: number
  change: number
  pctChange: number
}

interface MenuMoversTableProps {
  data: MenuMover[]
  type: "rising" | "falling"
}

export function MenuMoversTable({ data, type }: MenuMoversTableProps) {
  const isRising = type === "rising"

  return (
    <Table>
      <TableHeader>
        <TableRow className="border-none hover:bg-transparent">
          <TableHead className="text-muted-foreground font-medium">Item</TableHead>
          <TableHead className="text-muted-foreground text-right font-medium">This Wk</TableHead>
          <TableHead className="text-muted-foreground text-right font-medium">Last Wk</TableHead>
          <TableHead className="text-muted-foreground text-right font-medium">Change</TableHead>
        </TableRow>
      </TableHeader>
      <TableBody>
        {data.map((item) => (
          <TableRow key={item.item} className="border-none">
            <TableCell className="font-medium">{item.item}</TableCell>
            <TableCell className="text-right">
              {item.thisWeek.toLocaleString()}
            </TableCell>
            <TableCell className="text-muted-foreground text-right">
              {item.lastWeek.toLocaleString()}
            </TableCell>
            <TableCell className="text-right">
              <Badge
                variant="secondary"
                className={cn(
                  "gap-1 font-medium",
                  isRising
                    ? "bg-positive/10 text-positive hover:bg-positive/10"
                    : "bg-negative/10 text-negative hover:bg-negative/10"
                )}
              >
                {isRising ? (
                  <TrendingUp className="h-3 w-3" />
                ) : (
                  <TrendingDown className="h-3 w-3" />
                )}
                {isRising ? "+" : ""}
                {item.pctChange}%
              </Badge>
            </TableCell>
          </TableRow>
        ))}
      </TableBody>
    </Table>
  )
}
