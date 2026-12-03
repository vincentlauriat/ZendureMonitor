# The SunRoad window (3D)

> **3.0:** SunRoad is now the **Sun** section of the main window (⌘4). The 3D scene fills the window; the sidebar described below is a standard **inspector** (toolbar button) grouped into Forecast, Sun and Panel arrays; the layer checkboxes are a **Layers** menu in the toolbar, and the readouts and ±48 h timeline use Liquid Glass. Location and panel arrays are configured in **Settings → Installation**. The screenshots on this page are from 2.6 and will be refreshed.

*New in 2.0.*

![The SunRoad window: the OpenStreetMap neighborhood in 3D, the house in amber, the sun's arc, the ±48 h timeline and the sidebar](../images/sunroad.png)

SunRoad puts **your house, your neighborhood and the sun in a real 3D scene** — inspired by the [Helios](https://github.com/ReikanYsora/helios) Home Assistant card, but in native 3D: the sun is an actual light source, and the cast shadows are real.

Open it with the **Sun** section of the main window. Since 2.0, SunRoad **replaces the former Sun window**: the sky dome and solar compass give way to the 3D scene, and everything else (ephemerides, theoretical output, weather, orientation sliders) lives in a collapsible **sidebar**. Location and panel arrays are configured in *Settings → Installation*.

## The scene

- **The neighborhood**: building footprints (120 m radius) and roads (170 m) come from OpenStreetMap — real heights when the map knows them, road widths from their class (residential street, primary road, footpath…). **Your house is detected automatically** (the footprint closest to the configured position) and highlighted in amber. Everything is cached: one download, ↻ button to refresh.
- **The sun, for real**: the day's arc (NOAA ephemerides computed locally) with a marker at every full hour, and the sun as a **directional light** — the neighbors' shadows sweep across the scene through the day, and you can see whether they reach your panels.
- **Your panel arrays**: placed with their real azimuth and tilt, sized from their peak power.
- **A living sky**: night, dawn, daylight, dusk — plus the **real weather** (Open-Meteo): cloud cover veils the light and grays the sky.

## Live energy

**Animated beads** show the flows at the pace of the measured watts: panels → house (yellow), grid pylon → house (orange), house ↔ battery (green charging, orange discharging). On the ground, under the sun's course, **production** draws your solar day: teal bars (one per quarter hour, right below where the sun stood) for the **actual**, and a translucent **yellow curve** for the **expected clear-sky production** of your panel arrays (it follows the ±48 h timeline and the orientation sliders). Same circle, same baseline, same scale: each bar should reach the curve when the day keeps its promise — the gap reads at a glance. **Home consumption** is a continuous **blue curve** running the full circle of the scene — position on the circle is the hour (night passes on the north side), height is the watts; vertical pins mark the quarter hours, and a **“⌂ n W”** badge above the house shows the live consumption. Consumption comes from the Smart CT (whole-home total) when it responds, from the SolarFlow feed-in otherwise.

## ±48 h timeline

The slider at the bottom moves time up to two days backward or forward: sun, shadows, sky and arc follow. The **Now** button returns to real time (the scene then follows the clock, minute by minute).

## The sidebar (inherited from the Sun window)

To the right of the scene, collapsible cards:

- **Panel arrays** — each array with its **azimuth and tilt sliders**: the panel pivots in the 3D scene as you drag, and incidence, theoretical output and best hour follow.
- **Production** — today's total and the **14-day histogram**.
- **Ephemerides** and **Light & twilights** — sunrise/sunset, solar noon, day length, dawns and dusks, golden hours, next solstice or equinox.
- **Theoretical output** — instant and daily clear-sky output, estimated efficiency against the measured production, air mass, shadow length.
- **Local weather** — conditions, cloud cover and the cloud-adjusted output.

The sidebar button in the HUD hides the whole panel for a full-bleed scene.

## Defining your house with a click

The scene's center is the configured location — often approximate. The **house** menu in the HUD offers **"Define my house"**: click the right building in the scene and its footprint becomes the exact center — detection, projection and ephemerides recalibrate on it (and the neighborhood reloads around it). "Back to the settings location" undoes it at any time.

## Layers and wall mode

Every layer toggles on demand (checkboxes): buildings, roads, sun arc, panels, compass, energy. The **crossed-eye** button hides the info banner overlaid on the scene (the sidebar cards stay) — a discreet eye brings it back.

## Good to know

- Neighborhood fidelity depends on OpenStreetMap: without a height tag, a building defaults to 6 m.
- Without network (or if Overpass is busy), the scene stays usable with a stylized house; the neighborhood comes back on the next load.
- Drag to orbit, scroll to zoom.

---

[← The History window](history.md) | [Index](../README.md) | [Widgets →](widgets.md)
