# Zendure Monitor 3.1.0

Requires **macOS 26** or later.

## New: Projections (⌘3)
- A new **Projections** section in the sidebar looks ahead with one chart: the **projected battery level over the next 24 hours** (48 h as an option), drawn on background bands that say who powers the home — **sun** (yellow fill, ☀️), **battery** (no fill, 🔋) or **grid** (orange hatching, ⚡) — with *Full* and *Reserve* markers.
- A one-sentence verdict sits above it (for example "The battery lasts until 21:45. The grid will supply 13.66 kWh (€2.73).") with three tiles: **autonomy**, **grid** (kWh and cost) and **self-sufficiency**.
- A **What if…** card changes the scenario with three visual controls: the **sky** (clear, forecast, overcast), the **home consumption** (one kWh-per-day slider that starts at your measured value) and an **appliance** (washer, dishwasher, oven or electric car), auto-placed at the solar peak and moved by clicking or dragging on the chart.
- A collapsed **Advanced settings** section holds the horizon (24 / 48 h), production %, baseload, appliance power and duration, starting battery level, reserve, ceiling and output limit. A collapsed **Flow and battery details** section holds the stacked flow chart, the balance bars, the full/reserve tiles, the solar actually used and the surplus.
- It is a **simulation only**: nothing is ever sent to the battery.
- How it works: typical consumption is the average of the last 7 measured days per 15 minutes (the 24/7 collector curves are included); the energy per battery percentage point is **calibrated from your measurements** (charging and discharging differ because of losses); when the device does not report the reserve or the ceiling, the app assumes 10 % and 100 % and says so.

## Measurements
- On **today**, each card (solar, battery, level, consumption, grid) now continues the measured curve with a **dashed forecast** after a *Now* marker. Solar is forecast over the whole day, with *Still expected today* and *Expected tomorrow*; the other cards are projected to midnight from typical consumption and the current battery settings. Past days show what was measured, nothing else.
- Scrolling is much smoother: hovering no longer rebuilds the charts, and no computation happens while drawing.

## Keyboard shortcuts changed
Projections takes ⌘3, so the following sections move: **History ⌘4** (was ⌘3), **Sun ⌘5** (was ⌘4), **Devices ⌘6** (was ⌘5). Now (⌘1) and Measurements (⌘2) are unchanged.
