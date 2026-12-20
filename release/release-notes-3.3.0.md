# Zendure Monitor 3.3.0

Requires **macOS 26** or later.

## Self-sufficiency
- **Now** shows the share of today's consumption covered **without the grid**, above the Today chart.
- **Measurements** charts it through the day, then as one bar per day or month in *Week*, *Month* and *Year*. Days you have already recorded are included.
- A **Smart CT** is required. Only the moments when it answers count, and a day it covered for less than half of the time shows no rate.

## Today, complete
- With a **24/7 collector**, the Today chart in **Now**, the daily grid total and the widget curves now include what it measured while this Mac was off or asleep. They previously showed this Mac's measurements only.

## Settings
- The **Connection** pane is shorter: fallback host, 24/7 collector and refresh interval are grouped under *Advanced options*, with a one-line summary when closed.

## Fixed
- In the day curves, home and grid values are now taken from the same source when this Mac's measurements are combined with the collector's.
- Curves and period totals from a previous collector no longer stay on screen after its address is changed.

## If you use the 24/7 collector
- Update it with `Scripts/collector/deploy-raspberry.sh` to get the self-sufficiency of past days measured by the collector alone, then relaunch the app. An older collector keeps working, without those rates.
