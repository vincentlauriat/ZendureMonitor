# The Sun section (3D)

> **New in 3.2:** the section is rebuilt around the **replayable day**. The screenshot uses demonstration data and a fictional neighborhood.

![The Sun section: the OpenStreetMap neighborhood in 3D, the house and the sun's path](../images/sunroad.png)

The **Sun** section (⌘5) puts **your house, your neighborhood and the sun in a 3D scene**, inspired by the [Helios](https://github.com/ReikanYsora/helios) Home Assistant card. The sun is an actual light source, so the cast shadows are real. The position and panel arrays are set in *Settings → Installation*.

## Replay the day

The **strip** at the bottom shows four days of production (yellow) and consumption (blue), from 48 h back to 48 h ahead. Nights are darker, and the dotted line marks now.

- **Before now**, the scene replays your **measurements**: beads, watts, battery, clouds. A period without readings says "no measurement"; it is never filled in.
- **After now**, it plays the **projection** (dashed curves, labelled "forecast").
- **Drag** the strip, or use the ← and → arrows to step by a quarter hour. The ▶ button replays the day. **Now** (⌥⌘0) returns to live.

The chip at the top left sums up the moment shown. Clicking an hour in *Measurements* or *Projections* opens Sun at that moment; the inspector links back.

## The scene

- **The neighborhood**: buildings (120 m radius) and roads (170 m) from OpenStreetMap, kept in a cache. Your house is detected automatically and wears the app's "Home" color.
- **The sun**: its path for the day, with a mark for each hour. The view looks south, so the sun moves from left to right, like the strip.
- **The flows**: beads follow the watts of the moment shown (panels → home, grid → home, home ↔ battery).
- **The sky** follows the time, the clouds and the Mac's light or dark appearance.

## Neighborhood shade

In the inspector, choose **Place Panels…**, then click where they are installed, on a roof or on the ground. The app works out when nearby buildings shade them and the energy lost under clear sky, and **factors it into every forecast** (Now, Measurements, Projections).

Limits: a building with no height in OpenStreetMap counts as 6 m; trees and terrain are not included.

## Fitted to your measurements

The app compares your actual clear-sky production with the model over the last few days and applies the ratio to every forecast. It is shown in the *Panels* card ("Fitted to your measurements"). Without enough clear sky, the last known ratio is kept; it is dropped if you change the panels' power, orientation or location.

## The inspector

- **Production**: the value at that moment, what is possible under clear sky, and the estimate with the clouds.
- **Neighborhood Shade**: shaded periods and loss for the day shown.
- **Sun**: sunrise, sunset, solar noon, height, direction; twilight and season in detail.
- **Local weather**: clouds and current conditions.
- **Panels**: azimuth and tilt sliders; the panel turns in the scene as you drag.

## Set your house, choose layers

The **house** menu in the toolbar lets you click the right building, which becomes the exact center. The **Layers** menu shows or hides buildings, roads, sun path, panels, compass and energy; **Ground Curves** adds the day's curves around the house. The crossed-out eye hides the chip.

## Good to know

- Without a network connection the scene still works with a stylized house; the neighborhood returns at the next load.
- Drag in the scene to orbit, scroll to zoom.

---

[← Projections](projections.md) | [Index](../README.md) | [Widgets →](widgets.md)
