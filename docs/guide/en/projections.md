# Projections

> **New in 3.1.** The **Projections** section of the main window (⌘3). The following shortcuts move: **History ⌘4**, **Sun ⌘5**, **Devices ⌘6** (Now ⌘1 and Measurements ⌘2 are unchanged).

**Projections** answers one question: *will the battery last?* It looks ahead — the next 24 hours, 48 h as an option — and is a **simulation only**: nothing is ever sent to the battery.

![The Projections section: the battery level over 24 hours](../images/projections.png)

## The main chart

One curve: the **projected battery level**, from now to the same time tomorrow (the day after in 48 h). Behind it, background bands say **who powers the home** at each moment:

- **Sun** — yellow fill and a ☀️ icon;
- **Battery** — no fill and a 🔋 icon;
- **Grid** — orange hatching and a ⚡ icon.

The **Full** (the battery reaches its charge ceiling) and **Reserve** (it reaches its reserve: the grid takes over) markers sit on the curve when they fall inside the period.

Above it, a **one-sentence verdict**, for example: "The battery lasts until 21:45. The grid will supply 13.66 kWh (€2.73)." Then three tiles:

- **Autonomy** — until when the battery covers the home;
- **Grid** — the energy to draw from the grid (off-peak battery charging included), in kWh and in money: at the kWh price from Settings or, with [off-peak hours](alerts.md#off-peak-hours), at the price of each quarter hour's hour. When the battery charges from the grid, the tile shows the share used "to charge the battery", and a line under the balance bars repeats it;
- **Self-sufficiency** — the share of consumption covered without the grid.

As soon as you change an assumption, the title becomes "Your scenario", a grey dashed curve ("No change") shows the current situation, and the grid and self-sufficiency tiles show their difference from it — autonomy too, when either projection reaches the reserve.

## "What if…" — three visual controls

- **Sky** — three icons: clear sky, forecast (Open-Meteo weather, the default) or overcast;
- **Home** — a single slider, the day's consumption in kWh. It starts at your measured consumption; the shape of your days is kept, only the energy changes;
- **Appliance** — washer, dishwasher, oven or electric car. It places itself at the solar peak; click or drag on the chart to move it.

**Back to today** resets every assumption (the chosen horizon is kept).

## Advanced settings

Collapsed by default: the **horizon** (24 or 48 h), the solar **production percentage**, the **baseload** (what the home draws continuously: standby, fridge, ventilation), the appliance's power and duration, the battery's **starting level**, the **reserve**, the charge **ceiling** and the **output limit**.

**Charge from the grid during off-peak hours** — with a target level (80 % by default). During off-peak ranges the simulation charges the battery from the grid up to the target (kept between the reserve and the ceiling, and shown that way), within the device's **charge limit** (`inputLimit`), which solar charging in the same quarter hour uses up first, and does not discharge it below that level: the home then draws from the grid. That energy counts as grid import at the off-peak price and does not count towards self-sufficiency. The option only appears when off-peak hours are set up (Settings → General); if the device does not report its charge limit, it is greyed out with a sentence saying why. Simulation only: nothing is sent to the battery.

## Flow and battery details

Also collapsed: the stacked energy-flow chart, two balance bars (where consumption comes from, where production goes), the *Battery full* tile (around what time) and the *Reserve* tile (energy above the reserve and how long it lasts without sun), the solar actually used and the surplus.

## How it is computed

- **Typical consumption** is the quarter-hour mean of the last 7 days (those with measurements) (the [24/7 collector](remote-access.md) curves are included).
- The ratio between energy and state of charge is **learnt from your measurements**, separately when charging and discharging (losses make them differ: about 130 Wh per point charging against 100 discharging on a 10.56 kWh battery), rather than taken from the nominal capacity.
- Every quarter hour: solar feeds the home first, the surplus charges the battery up to the ceiling, the shortfall is covered by the battery within the output limit down to the reserve, the rest comes from the grid.
- If the device does not report the **reserve** or the **ceiling**, the app assumes 10 % and 100 % and says so; you can set them in the advanced settings.
- When the weather or the typical consumption is missing beyond some hour, the projection stops there and says so ("at least until…").
- Charging from the grid is only modelled by the off-peak option above (a range is read at the start of each quarter hour). It is an estimate: on real days the projected level is usually within 2–10 points of the measured one.

A few days of measurements are needed before the projection appears; the site position and the panel arrays (Settings → Installation) are needed for the solar forecast.

---

[← Measurements and History](history.md) | [Index](../README.md) | [The SunRoad window →](sunroad.md)
