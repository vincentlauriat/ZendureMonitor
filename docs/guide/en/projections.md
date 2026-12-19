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
- **Grid** — the energy to draw from the grid, in kWh and in money (using the kWh price from Settings);
- **Self-sufficiency** — the share of consumption covered without the grid.

As soon as you change an assumption, the title becomes "Your scenario", a grey dashed curve ("No change") shows the current situation, and the grid and self-sufficiency tiles show their difference from it — autonomy too, when either projection reaches the reserve.

## "What if…" — three visual controls

- **Sky** — three icons: clear sky, forecast (Open-Meteo weather, the default) or overcast;
- **Home** — a single slider, the day's consumption in kWh. It starts at your measured consumption; the shape of your days is kept, only the energy changes;
- **Appliance** — washer, dishwasher, oven or electric car. It places itself at the solar peak; click or drag on the chart to move it.

**Back to today** resets every assumption (the chosen horizon is kept).

## Advanced settings

Collapsed by default: the **horizon** (24 or 48 h), the solar **production percentage**, the **baseload** (what the home draws continuously: standby, fridge, ventilation), the appliance's power and duration, the battery's **starting level**, the **reserve**, the charge **ceiling** and the **output limit**.

## Flow and battery details

Also collapsed: the stacked energy-flow chart, two balance bars (where consumption comes from, where production goes), the *Battery full* tile (around what time) and the *Reserve* tile (energy above the reserve and how long it lasts without sun), the solar actually used and the surplus.

## How it is computed

- **Typical consumption** is the quarter-hour mean of the last 7 days (those with measurements) (the [24/7 collector](remote-access.md) curves are included).
- The ratio between energy and state of charge is **learnt from your measurements**, separately when charging and discharging (losses make them differ: about 130 Wh per point charging against 100 discharging on a 10.56 kWh battery), rather than taken from the nominal capacity.
- Every quarter hour: solar feeds the home first, the surplus charges the battery up to the ceiling, the shortfall is covered by the battery within the output limit down to the reserve, the rest comes from the grid.
- If the device does not report the **reserve** or the **ceiling**, the app assumes 10 % and 100 % and says so; you can set them in the advanced settings.
- When the weather or the typical consumption is missing beyond some hour, the projection stops there and says so ("at least until…").
- Charging from the grid below the reserve is not modelled. It is an estimate: on real days the projected level is usually within 2–10 points of the measured one.

A few days of measurements are needed before the projection appears; the site position and the panel arrays (Settings → Installation) are needed for the solar forecast.

---

[← Measurements and History](history.md) | [Index](../README.md) | [The SunRoad window →](sunroad.md)
