# Zendure Monitor

[![Release](https://img.shields.io/github/v/release/vincentlauriat/ZendureMonitor)](https://github.com/vincentlauriat/ZendureMonitor/releases)
![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue)
![License](https://img.shields.io/badge/license-MIT-green)

A tiny macOS menu bar app that shows the **live solar production of a Zendure SolarFlow battery** — local-first (on your LAN: no cloud account, no broker, no credentials), with an **optional Zendure Cloud mode** for when the local API isn't reachable.

```
☀️ 842 W          ← in your menu bar, refreshed every 5 s
```

Click the icon for a compact panel (the rows you choose: solar, battery, home, grid, a mini flow), or open the main window for the full picture: the energy flow as a Sankey, per-pack SOC/temperature, per-MPPT PV input, day curves, week/month/year totals, a 3D sun scene and battery limits.

**Requirements:** macOS 26 or later (3.0). Macs on an older macOS stay on [2.6.0](https://github.com/vincentlauriat/ZendureMonitor/releases/tag/v2.6.0).

New in 3.0: a **new Mac app built around one main window** with a sidebar (*Now*, *Measurements*, *History*, *Sun*, *Devices*), a regular Dock app with a *Go* menu (⌘1–⌘5), a compact **menu-bar panel** whose sun is tinted by where the house's power comes from (green leaf, blue battery, orange bolt, red offline), the **Sankey** as the hero of *Now*, a full-bleed **Sun** section with an inspector, a Layers menu and Liquid Glass, **Adjust Limits…** with the same safety confirmations plus a dated write log and *Restore previous values*, **six-pane Settings**, a skippable **first-run welcome**, **redesigned widgets** (small ring, medium three columns, large 0–24 h curve with savings and 14-day bars), read-only **Shortcuts/Siri** actions, a new layered **app icon**, and two years of local history. See the [3.0 release notes](release/release-notes-3.0.0.md). **3.0.1** fixes home consumption while exporting to the grid ([notes](release/release-notes-3.0.1.md)). **3.0.2** shows the battery level in kWh next to the percentage ([notes](release/release-notes-3.0.2.md)).

New in 3.6: *Measurements* shows which values are **incomplete** — a day or month measured less than 90% of the time has a faded bar, and the Day view of an incomplete day says how long was measured; day charts and the Sun scene follow the real 23 or 25 hours of **clock-change days**. See the [3.6 release notes](release/release-notes-3.6.0.md). 3.6.1 makes the 24 h and 48 h **Projections** more accurate (direct and diffuse sunlight, actual reserve of several batteries, unreliable Smart CT hours left out) and fixes the battery labels of *History* ([notes](release/release-notes-3.6.1.md)).

New in 3.5: an optional **peak / off-peak tariff** priced hour by hour in *Projections*, with a simulated **off-peak grid charging** scenario; a **« Cloud: read-only »** badge and an *Adjust Limits…* shortcut on *Now*; today's projections include the collector's measurements. See the [3.5 release notes](release/release-notes-3.5.0.md). 3.5.1 puts the day numbers of the Month chart back under their bars and lets the collector read the Smart CT [through Home Assistant](release/release-notes-3.5.1.md).

New in 3.4: the Mac **shares the installation** (rounded location, panel arrays, learnt solar correction) with the 24/7 collector so the upcoming iPhone app can compute the same **Projections**; without a weather forecast, Projections simulates a **clear sky** and says so; optional **collector token**. See the [3.4 release notes](release/release-notes-3.4.0.md).

New in 3.3: **self-sufficiency** — the share of consumption covered without the grid — in *Now* and in *Measurements* (day curve, then one bar per day or month, past days included; Smart CT required); the Today chart, the daily grid total and the widget curves now include the **24/7 collector**'s measurements; a shorter **Connection** pane with *Advanced options*. See the [3.3 release notes](release/release-notes-3.3.0.md).

New in 3.2: the **Sun** section becomes a **replayable day** — a ±48 h strip drives the 3D scene, replaying your measurements before now and playing the projection after, with links from and to *Measurements* and *Projections*; **neighborhood shade** on your panels computed from OpenStreetMap buildings and included in every forecast; forecasts **fitted to your measured clear-sky production**; the **Smart CT through Home Assistant**; and a fix for Projections, which counted grid power twice in typical consumption. See the [3.2 release notes](release/release-notes-3.2.0.md).

New in 3.1: a **Projections** section (⌘3) that answers "will the battery get me through the day?" with one chart of the projected battery level over the next 24 h (48 h optional), a one-sentence verdict, three tiles (autonomy, grid, self-sufficiency) and a visual **What if…** card (sky, home consumption, one appliance) — simulation only, nothing is sent to the battery; **Measurements** now continues today's measured curves with a dashed forecast after a *Now* marker, and scrolls smoothly. Shortcuts move: History ⌘4, Sun ⌘5, Devices ⌘6. See the [3.1 release notes](release/release-notes-3.1.0.md).

New in 2.6: day curves and totals are kept **on your Mac for two years**, every view uses **one colour per energy source**, VoiceOver describes every chart and *Reduce Motion* is honoured, plus **keyboard shortcuts** (⌘1–⌘3, ⌘R, ⇧⌘E, ⌘←/⌘→) and `zendure-monitor://` links.

New in 2.5.2: battery charts now draw **charging above zero and discharging below**, the solar forecast is **overlaid on the measured production**, and every day chart shares **one time scale with a hover cursor** to read correlations — plus a VoiceOver label for the menu bar item and 121 labels translated into English.

New in 2.5.1: **automatic update checks now really run** — until now they only started after you had clicked *Check for updates…* once in the session. If you are on 2.5.0, check manually one last time.

New in 2.5: the History window's **Measurements** tab adds **Week / Month / Year** totals (battery, consumption, grid, solar — with the number of days actually measured) and a calendar to jump to any day.

New in 2.4: a **Day** tab in the History window draws the day's curves — battery power, battery level, consumption, grid draw and a 24 h solar forecast — and a **Raspberry Pi collector** (`Scripts/collector/`, systemd) keeps those curves even while the Mac sleeps.

New in 2.3.2: with a Smart CT configured, the menu bar sun is **tinted by where the house's power comes from**: green while the house runs on its own solar/battery, orange once it draws more than 50 W from the grid (the SolarFlow's own AC charging deducted); without a meter it stays monochrome.

New in 2.3.1: the **Control** settings tab gains a **reserve** (minimum state of charge), a **maximum charge** and a **surplus feed-in** switch (let the excess go to the grid once the batteries are full instead of curtailing the panels), applicable to one device or **all at once**, with each device's current values shown. Two safeguards: enabling feed-in asks for confirmation, and so does a reserve set above a battery's current level — the firmware would otherwise immediately charge it **from the grid at full power** (about 2.4 kW per unit, learned the hard way).

New in 2.3: **several SolarFlow units, one installation**. Add as many devices as you own (Settings → Device: an address list, prefilled by the network search); they are polled in parallel and the whole app — menu bar, energy flow, Sankey, widget, history, notifications — shows their **sum**, while a new **Devices** card gives each unit's share (solar, state of charge, battery flow, output; temperature, Wi-Fi, AC mode and limits in the dashboard). Cloud mode aggregates every device of the account the same way. If one unit stops answering, the totals are explicitly flagged as **partial** instead of silently shrinking; low/full-battery and zero-production alerts are evaluated **per device** (a flat unit next to a full one no longer hides behind a 55 % average); battery control always targets one named device, never the sum. Single-device setups see no change.

New in 2.2: the energy flow of the dashboard now reads **two ways, switchable and remembered**. The **schematic** is unchanged — it shows the topology of your installation. The new **Sankey** makes ribbon width the wattage, so the split reads at a glance: how much of your production goes straight to the house versus into the battery, and how much of your consumption never touches the SolarFlow at all — a proportion constant-width links simply cannot show. Two things it refuses to fake: a Sankey visually asserts that everything in comes back out, so the hub's residual is drawn explicitly as a grey “Pertes & conversion” (or “Écart de mesure”) ribbon rather than silently absorbed; and without a Smart CT the unmeasured grid→home draw keeps a **fixed, hatched, non-proportional** band — giving it a width would invent a number, dropping it would claim it is zero.

New in 2.1: **SunRoad reads your energy day at a glance** — home consumption as a continuous Helios-style blue curve running the full 24-hour circle of the scene (position is the hour, height is the watts, quarter-hour pins), a live **“⌂ n W” badge** above the house, and an **expected clear-sky production curve** (yellow) on the same ground circle, baseline and scale as the actual-production bars — the gap between expected and actual reads instantly, follows the ±48 h timeline and reacts to the orientation sliders. Plus two fixes: the Smart Meter 3CT no longer shows an empty History card (all-zero cloud payloads now count as “no history”), and local polling refuses a Smart CT answering at the SolarFlow address (explicit error instead of silent zeros after a DHCP change).

New in 2.0: **SunRoad** — your house, your neighborhood and the sun in a real 3D scene (native SceneKit, inspired by the Helios card for Home Assistant): OpenStreetMap building footprints and roads with your house auto-detected and highlighted (or **picked with a click** for an exact center), the sun as an actual directional light casting **real shadows** that sweep across the day, your panel arrays at their true azimuth/tilt, animated energy-flow beads paced by the live watts, a production ribbon along the sun's arc, real cloud cover veiling the light, a **±48 h timeline**, per-layer visibility checkboxes and a wall mode. SunRoad **replaces the Sun window**: its sidebar carries over the per-array orientation sliders (re-aiming the panels live in 3D), the ephemerides, twilights, theoretical output and weather cards, plus the 14-day production histogram.

New in 1.12: an **energy history window** (up to 365 days) — daily kWh bar charts per device with per-device metric lists (solar, home, battery charge/discharge…), lifetime totals, and a local disk cache so past days are only fetched once. Data comes from the private API of the Zendure mobile app (main-account credentials, Keychain-only storage, fully separate from the Cloud Key path); works in both local and cloud modes.

New in 1.11: **automatic local ⇄ cloud switching** (opt-in — the app moves to Cloud mode by itself when the SolarFlow stops answering locally, typically away from home, and comes back to local as soon as it answers again, with an explicit "bascule auto" note in the connection footer) and **collapsible, configurable panel cards** (click a card header to collapse it to one line with its key value — Juicy style — and toggle each card on/off in Settings → Display).

New in 1.10.3: a **Home consumption card** in the menu bar panel — with a Smart CT configured it shows the house's total draw (grid + SolarFlow output, the SolarFlow's own AC charging deducted) with a per-source breakdown; without a CT it shows the measurable part only. 1.10.4 makes the card honest when the meter is **out of reach** (the CT is LAN-only — typically away from home in Cloud mode): the value is clearly marked "via SolarFlow only, partial" instead of suggesting no meter is configured.

New in 1.10: an optional **Zendure Cloud mode** (real-time MQTT through Zendure's servers, configured with the app's *Authorization Cloud Key* stored in the Keychain — read-only, and the local API remains the default), **Smart CT support** (the SmartMeter3CT is polled on the LAN, giving the flow diagram the home's real grid draw and total consumption), a **redesigned energy-flow diagram** (aligned diamond layout, per-pack SOC chips, an explicit grid→home arc that is measured with the CT and honestly marked "not measured" without it), a **connection footer** in the panel (local primary / local fallback / cloud), and reorganized Settings with a **Network** tab.

New in 1.9: the **Sun window v3** — describe each of your panel arrays (peak power, azimuth, tilt) and the window shows an animated **sky dome** (the sun's real path over the day, both solstice arcs, today's measured production placed where the sun stood, and each array's aiming direction with its live incidence gap), a **solar compass** with true iso-incidence loops, a per-array breakdown (clear-sky output, incidence, best hour, potential for the day) and richer ephemerides (twilights, golden hours, day-length delta to the second, next solstice or equinox). Azimuth and tilt are **adjustable straight from the window** with two sliders per array — the dome, the compass and the output follow the gesture — and the whole thing fits **on one screen, no scrolling**.

New in 1.7: a **large widget** (the 14-day production histogram right on your desktop), **local weather in the Sun window** (Open-Meteo cloud cover and sunshine forecast, with a cloud-adjusted production estimate using the Kasten–Czeplak model), and a **redesigned Sun window** — hero chart plus three compact columns (ephemeris, weather, yield), no scrolling.

In 1.6: **daily solar split** — how much of today's production went straight to the home vs into the battery (AC charging deducted), plus the grid total, shown in both the panel and the dashboard; offline resilience (the panel keeps the last values, dimmed with their age, instead of going blank), a smarter VPN fallback (no more 5 s primary-host timeout on every poll when away), and day counters that roll over at local midnight.

In 1.5: a redesigned panel (header with icon actions, period selector 15 min / day / 14 days, peak & vs-yesterday stats), a **hub-centric energy-flow diagram** (SolarFlow at the center; panels, batteries, public grid, home and the off-grid outlet as peripherals — links animate only when energy actually flows, with live wattage), a dedicated **Sun window** (local NOAA ephemerides, sun path overlaid with today's production, clear-sky theoretical output), **savings estimates** (configurable €/kWh and g CO₂/kWh), extra opt-in notifications (battery full, unexpected grid draw, production record), an upfront **permissions check** (local network / location / notifications), unit tests and a GitHub Actions CI.

New in 1.4: a **dashboard window** and an optional **24/7 collector** (`Scripts/collector/`) for an always-on Mac, so daily history no longer depends on this Mac's uptime.

New in 1.3: a **macOS widget** (small/medium), a **battery control tab** (AC mode, output/charge limits via `POST /properties/write`) and **CSV export** of the production history.

Options: choose what the menu bar shows (solar W, battery %, home W — or icon only) and which rows the panel lists, launch at login, low-battery notification with a configurable threshold, and an optional fallback host for remote access over a VPN. From 3.0 the app follows the macOS light/dark appearance (the 2.x theme override is gone). UI localized in **French and English**.

## Screenshots

> Captures are from 3.2, with demonstration data and a fictional neighborhood.

| Light | Dark |
|:---:|:---:|
| ![Panel, light theme](docs/panel-light.png) | ![Panel, dark theme](docs/panel-dark.png) |

![Sun — the neighborhood in 3D under the sun's real arc, with the sidebar](docs/sunroad.png)

**The main window** (sidebar: *Now*, *Measurements*, *Projections*, *History*, *Sun*, *Devices*)

- **Now** — the energy flow as the hero, four tiles (Solar, Battery ring with the reserve, Home, Grid), today's curve (this Mac's measurements completed by the 24/7 collector) with the forecast and the **self-sufficiency** since midnight, the day's savings and a status pill with Retry. In 3.0 the flow is shown as the **Sankey**; *Devices* carries the installation diagram.
- **Measurements** — Day curves (solar, battery power and level, consumption, grid draw on one time scale with a shared hover cursor) and Week / Month / Year totals with a calendar, including **self-sufficiency** (1 − grid / home, computed only on the 5-min slots where the Smart CT answered; no rate below half coverage). Days or months measured less than 90% of the time have a **faded bar**, and the Day view says how long was measured. On **today**, every card continues the measured curve with a **dashed forecast** after a *Now* marker (solar over the whole day with *Still expected today* / *Expected tomorrow*; the others to midnight from typical consumption and the current battery settings); past days show measurements only.
- **Projections** (⌘3) — *will the battery last?* One hero chart: the projected battery level over the next 24 h (48 h option) on background bands that say who powers the home (sun: yellow fill + ☀️, battery: no fill + 🔋, grid: orange hatching + ⚡), with *Full* and *Reserve* markers. Above it a one-sentence verdict ("The battery lasts until 21:45. The grid will supply 13.66 kWh (€2.73).") and three tiles: autonomy, grid (kWh and cost — with an optional **peak / off-peak tariff** set in Settings → General, each quarter hour is priced at its hour) and self-sufficiency, grid and self-sufficiency showing their delta against today's baseline once you change a scenario (autonomy too when the reserve is reached). The **What if…** card has three visual controls — **sky** (clear / forecast / overcast), **home consumption** (one kWh-per-day slider that starts at the measured value) and an **appliance** (washer, dishwasher, oven, electric car; auto-placed at the solar peak, click or drag on the chart to move it). A collapsed **Advanced settings** holds the horizon, production %, baseload, appliance power and duration, starting level, reserve, ceiling and output limit, plus **grid charging during off-peak hours** (target level, at the device's AC charge limit; only with an off-peak tariff); a collapsed **Flow and battery details** holds the stacked flow chart, balance bars, full/reserve tiles, solar used and surplus. Simulation only — nothing is sent to the battery.
- **History** — your Zendure account's daily energy over up to 365 days, per device.
- **Sun** — the 3D scene full-bleed, driven by a ±48 h strip: it replays measured days and plays the projection; inspector, Layers menu, links from and to *Measurements* and *Projections*.
- **Devices** — installation diagram, one card per SolarFlow, Smart CT, connection, and *Adjust Limits…*.

**Energy flow** — shown as a **Sankey** on *Now*; the 2.x dashboard offered both and let you switch (the choice was remembered):

- **Schematic** — the hub-centric animated diagram: SolarFlow at the center, panels, batteries, public grid, home and the off-grid outlet around it. Shows the *topology* of the installation.
- **Sankey** — the same flows as proportional ribbons: ribbon width is watts, so the *split* reads at a glance (how much PV goes to the house vs into the battery). Sources on the left, uses on the right, and because a Sankey visually asserts that everything in comes back out, the hub's residual is drawn explicitly as a grey "Pertes & conversion" (or "Écart de mesure") ribbon rather than silently absorbed. Without a Smart CT the unmeasured grid→home draw keeps a **fixed, hatched, non-proportional** band — giving it a width would invent a number, dropping it would claim it is zero.

![The Now section: the energy flow as a Sankey, then the Solar, Battery, Home and Grid tiles](docs/dashboard.png)

The flow card alone — the panels' 1.24 kW split between the house (200 W) and the batteries (1.04 kW); ribbon width is the wattage:

![Energy flow as a Sankey](docs/dashboard-sankey.png)

![Projections — the battery level over the next 24 hours](docs/projections.png)

**Sun** (SunRoad) — your house, your neighbourhood (OpenStreetMap) and the sun in a 3D scene with real shadows. A ±48 h **strip** of production and consumption drives everything: before now the scene replays your measurements (gaps stay gaps), after now it plays the projection. Click where the panels are installed and the app computes **when neighbouring buildings shade them** and factors it into every forecast (OSM heights, 6 m when missing; no trees or terrain). The clear-sky model is also **fitted to your measured clear-sky hours** (`SolarGain`). The inspector holds the moment's production against what is possible, the shade, local ephemerides (NOAA algorithm, computed on the Mac), the weather (Open-Meteo) and live **azimuth and tilt sliders**.

## Supported hardware

Tested on a **SolarFlow 2400 Pro**. Any Zendure device that ships the local zenSDK REST API should work: SolarFlow 2400 AC / AC+ / AC Pro, 800 (Pro/Plus), 1600 AC+, 3000 Mix AC+, 4000 Mix.

## Install

1. Download the latest `ZendureMonitor-x.y.z.dmg` from [Releases](https://github.com/vincentlauriat/ZendureMonitor/releases) (signed & notarized).
2. Drag **ZendureMonitor.app** to `/Applications` and launch it.
3. Accept the **local network** permission prompt (required to reach the battery).
4. On first run a three-step **welcome** offers to find the SolarFlow (network search or Cloud Key), to use this Mac's location for the Sun section and forecast, and to add a Smart CT and a 24/7 collector — every step is skippable, and it never comes back once closed. Otherwise: ☀️ icon → *Settings…* → *Connection* → search the network (or type the device IP) → *Test*.

Requires **macOS 26** or later; on an older macOS, install [2.6.0](https://github.com/vincentlauriat/ZendureMonitor/releases/tag/v2.6.0).

Updates are delivered in-app via [Sparkle](https://sparkle-project.org).

> **If discovery finds nothing:** the local API may be disabled on your unit. In the Zendure mobile app, add a **HEMS** integration and then quit it — this is the documented way to persistently enable the local API.

## Documentation

- **[User guide — Français](docs/guide/fr/)** · **[English](docs/guide/en/)** — installation, first setup, the panel and the main window's sections, widgets, battery control, remote access, FAQ & troubleshooting ([index](docs/guide/README.md))
- **[Project wiki](https://github.com/vincentlauriat/ZendureMonitor/wiki)** — same guide, browsable online
- **[Landing page](https://vincentlauriat.github.io/ZendureMonitor/)** — overview with screenshots
- **[Project documents](project/)** — the working docs behind the app (PRD, plan, change log, decisions, request log), in French with English translations, anonymized

## How it works — the full technical story

### 1. The local zenSDK API

Recent Zendure firmwares embed a plain HTTP server on **port 80** of the device (official docs: [Zendure/zenSDK](https://github.com/Zendure/zenSDK)). No authentication is required on the local network for reads. The app polls a single endpoint:

```
GET http://<device>/properties/report
```

which returns everything in one JSON document:

```json
{
  "timestamp": 1785801130,
  "sn": "EEB4AEXXXXXXXXX",
  "product": "solarFlow2400Pro",
  "properties": {
    "solarInputPower": 842,      // total PV input (W)
    "solarPower1": 420,          // per-MPPT input, channels 1…6 (W)
    "solarPower2": 422,
    "electricLevel": 76,         // average state of charge (%)
    "outputHomePower": 410,      // AC output to the home (W)
    "gridInputPower": 0,         // AC drawn from the grid (W)
    "packInputPower": 0,         // battery discharge (W)
    "outputPackPower": 432,      // battery charge (W)
    "acMode": 2, "inverseMaxPower": 1500, "...": "…"
  },
  "packData": [
    { "sn": "…", "socLevel": 76, "maxTemp": 3081, "totalVol": 4840, "power": 0 }
  ]
}
```

Field reference: [zenSDK `en_properties.md`](https://github.com/Zendure/zenSDK/blob/main/docs/en_properties.md). The parser (`Sources/DeviceState.swift`) is deliberately tolerant: it accepts the payload with or without the `properties` nesting (older firmwares return it flat) and numbers as Int, Double or String.

Writing uses `POST /properties/write` with `{"sn": …, "properties": {"acMode": 2}}`. The app only writes from the **Adjust Limits…** sheet (*Devices* section; local mode only, the cloud mode is read-only), one property at a time, after an explicit *Apply*, with a confirmation for the risky values (a reserve above the current level makes the firmware charge from the grid at up to ≈2.4 kW per unit; enabling surplus feed-in; a 0 W output limit) and a 2-second guard against double sends. Since 3.0 every write is appended to a **dated log** (`ControlLog` in ZendureCore) from which *Restore previous values* re-applies the earlier settings. Everything else is read-only — including Shortcuts/Siri and the widgets, which never expose battery control.

### 2. The optional Cloud mode (1.10)

When the local API isn't reachable (device offline on the LAN, or you're away without a VPN), the app can read the same data through Zendure's servers. The protocol is the one used by Zendure's own Home Assistant integration: the **Authorization Cloud Key** copied from the mobile app is base64 for `<apiUrl>.<appKey>`; a SHA1-signed `POST /api/ha/deviceList` returns the account's devices plus **MQTT credentials**; the app then subscribes to `/{productKey}/{deviceKey}/#` (both topic forms) and merges the device's partial `properties/report` messages, with a `getAll` safety poll every 60 s. The MQTT client is a dependency-free MQTT 3.1.1 implementation on Network.framework (`Sources/Cloud/`). The key lives in the **macOS Keychain**, the raw token never leaves the Mac, and cloud mode is **read-only** — Adjust Limits stays local-only. `Scripts/cloud-probe.swift` is a CLI probe that dumps every topic and key the cloud publishes for your account.

**Smart CT:** the SmartMeter3CT is *not* exposed by the cloud's HA endpoint — but it answers on the LAN like any zenSDK device (`GET /properties/report` → per-phase and total apparent power at the panel). The app polls it directly (Settings → Installation, with Bonjour detection) in both modes, which is what turns the flow diagram's grid→home arc into a measured value and yields the home's total consumption. The meter serves **a single HTTP client at a time** (a second poller gets `connection reset by peer`), so when Home Assistant already polls it the app can read it **through Home Assistant** instead (`SmartCTSource.homeAssistant`: `GET <HA>/api/states/<entity>` with a long-lived token stored in the Keychain under `homeAssistantToken`; `HomeAssistantCT` parses `state` + `unit_of_measurement` W/kW and rejects `unavailable`/`unknown` rather than inventing a zero; no per-phase data in that mode).

### 3. Device discovery — a firmware quirk worth knowing

The zenSDK docs say devices advertise over mDNS/Bonjour as **`_zendure._tcp`**. In practice, a SolarFlow 2400 Pro (firmware as of mid-2026) advertises under the generic **`_http._tcp`** type instead, with an instance name of:

```
Zendure-<product>-<serialNumber>     e.g. Zendure-solarFlow2400Pro-EEB4AEXXXXXXXXX
```

resolving to `Zendure-<product>-<serial>.local:80`. The app therefore browses **both** service types and keeps `_http._tcp` results only when the instance name starts with `Zendure` (`Sources/Discovery.swift`). You can verify from a terminal:

```bash
dns-sd -B _http._tcp local.        # look for a Zendure-* instance
curl http://Zendure-<…>.local/properties/report | jq .properties.solarInputPower
```

### 4. App architecture

Pure Swift / SwiftUI, no third-party dependency besides Sparkle. Generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`.

```
Sources/
  ZendureMonitorApp.swift   @main — one `Window` scene (main window), `MenuBarExtra` (panel),
                            `Settings` scene (six panes), app commands (Go menu ⌘1–⌘6, ⌘0,
                            ⌘R, ⇧⌘E); starts the Sparkle updater at launch. A regular Dock
                            app (no LSUIElement since 3.0)
  Main/                     main window: MainWindowView (NavigationSplitView sidebar),
                            MainNavigation (selected section, deep-link routing, window
                            opening from anywhere), NowScreen, DevicesScreen,
                            AdjustLimitsSheet (limits + write log), OnboardingSheet
                            (first run), ConnectionStatus (status pill), AppDelegate
  SunRoad/                  Sun section: SceneKit scene (OSM buildings/roads via Overpass,
                            sun arc, panels, shadows), inspector, Layers menu;
                            SunTimeline (measured + projected moments), SunStrip (the
                            ±48 h strip), SunSite (shade per array), SunRoadPalette,
                            GeoProjection, SunRoadGeometry
  Intents/                  App Intents (read-only): Open a section, Solar status;
                            AppShortcuts provider for Shortcuts, Siri and Spotlight
  Components/               reusable views (Swift Charts): gauges, metric cards, Sankey and
                            schematic flow views, chart descriptors and flow accessibility
                            (VoiceOver), Smart CT controls, Zendure account sign-in
  Theme/EnergyPalette       one colour per source (solar amber, home blue, battery green,
                            grid orange), increased-contrast variants
  Monitor.swift             @MainActor ObservableObject: async polling loop (2–60 s, URLSession,
                            5 s timeout), published state, persisted settings
  Monitoring/               Monitor extensions, one per domain: Devices (local API, fallback host,
                            control), Cloud, SmartCT, Collector (24/7 history and settings),
                            Energy (daily totals, curves), Alerts, Widget, Wake (AppKit only here)
  EnergyStore.swift         actor: local history kept 2 years, one versioned JSON file per
                            month under Application Support (atomic writes, merge-only,
                            corrupt files set aside, cross-process safe), all disk work off
                            the main thread
  Cloud/                    optional cloud mode: Cloud Key decoding, SHA1-signed deviceList,
                            dependency-free MQTT 3.1.1 client (Network.framework), partial-report
                            merging, Keychain storage — read-only by design; Zendure-account
                            energy history (HistoryService)
  DeviceState.swift         zenSDK payload model + tolerant JSONSerialization parser
  SmartCT.swift             SmartMeter3CT local report (per-phase + total grid draw)
  Discovery.swift           Bonjour browser (_zendure._tcp + _http._tcp) resolving hostnames
  MenuView.swift            compact menu-bar panel (value rows, mini flow, warnings, menu items)
  DayCurvesView / PeriodTotalsView / HistoryView / HistoryNavigation
                            Measurements (Day, Week/Month/Year) and History screens
  ProjectionsView.swift     Projections section: inputs, scenario card (ScenarioSettings), verdict and
                            tiles, collapsed flow/storage details; results held in state, not computed in body
  ProjectionCharts.swift    DayStoryChart (hero: level on source bands, markers, appliance drag),
                            FlowChart, BalanceBars, RatioGauge, GridHatch
  SettingsView.swift        six panes: General, Menu Bar, Connection, Installation,
                            Notifications, Advanced
  LocationFetcher.swift     one-shot CoreLocation fix to prefill the sun position
  PermissionsStatus.swift   permissions check (local network, location, notifications)
  Updater.swift             Sparkle SPUStandardUpdaterController wiring (beta channel)
ZendureWidget/              WidgetKit extension: small (battery ring + solar), medium (three
                            columns), large (0–24 h curve, savings, 14-day bars); tinted and
                            accented rendering, VoiceOver labels; reads the App Group snapshot
ZendureMonitor.icon         layered Icon Composer app icon (Liquid Glass, light/dark/tinted);
                            AppIcon.appiconset kept as fallback
Packages/ZendureCore/       local Swift package (Foundation only), linked by the app, the widget
                            and the tests: Format, SunCalc (NOAA ephemerides, twilights,
                            solstices), SolarGeometry (panel arrays, incidence, clear-sky
                            output), EnergyMath, DailyAccumulator, DayCurves, PeriodTotals,
                            SolarForecast, EnergyForecast (projections), OutageWatchdog,
                            BatteryAlerts, BatteryLevel,
                            LimitControl and ControlLog (battery limits + write log),
                            MainSection, DeepLink, Onboarding, WidgetSnapshot
Tests/                      unit tests (parser, Cloud, Smart CT, SunCalc, SolarGeometry, Format,
                            EnergyStore, DayCurves, PeriodTotals, limits and write log, deep
                            links, main shell, onboarding, widget snapshot, intents summary…)
                            — CI (build + test) on every PR
```
```

Design choices:

- **One window, one navigation state.** The main window is a single SwiftUI `Window` scene with a `NavigationSplitView`; `MainNavigation` holds the selected section (persisted, so the window reopens where you left it) and is the only way in — menu commands, deep links, the menu-bar panel, the Dock and the app delegate all go through it. The 2.x Dashboard, History and SunRoad windows no longer exist; `zendure-monitor://dashboard|history|sunroad` map to sections.
- **`MenuBarExtra` with a compact panel** — the label is plain `Text` with an interpolated SF Symbol, so the menu bar shows live wattage (`☀️ 842 W`, `— W` when unconfigured). With a Smart CT the label switches to an `HStack` with a non-template `NSImage` symbol (`SymbolConfiguration(paletteColors:)`): a template image would be recoloured by the system and lose its tint. The symbol encodes the supply state: **green + leaf** when production covers the house (battery charging or surplus), **blue + battery** when the house runs on the battery (discharge above 20 W), **orange + bolt** when it draws from the grid (above 50 W, the SolarFlow's own AC charging excluded), **red + “!”** when the installation is offline or its data is stale; neutral without a Smart CT.
- **Local history off the main thread.** `EnergyStore` is an actor owning all disk work; writes merge (never lose a slice or a total), a month file is only rewritten if it was read successfully, newer-schema files are left untouched and unreadable ones are set aside. Pruning keeps 730 days.
- **Read-only surfaces.** App Intents (Shortcuts, Siri, Spotlight) and widgets only read the shared snapshot; the single write path is *Adjust Limits…*.
- **Pure logic in a package.** Everything testable without UI (limits and their confirmations, write log, onboarding rules, deep links, section model, totals, forecast, alerts) lives in `ZendureCore`, shared by the app, the widget and the tests.
- **Polling, not push.** The device has no local push channel; a 5 s `GET` of a ~2 KB JSON is negligible for both sides. The loop is a cancellable `Task` that restarts when host or interval changes.
- **Stale-data policy:** on errors the last reading stays visible (with a warning row) for 60 s, then the display falls back to "no data" — avoids flapping on a single missed poll.
- **Security & privacy:** the zenSDK API has no authentication, so the app never exposes it beyond the LAN (VPN only, see below); the Cloud Key and the Zendure account password live in the macOS **Keychain**; cloud mode is read-only; writes need an explicit *Apply* and a confirmation for risky values; ephemerides are computed locally (NOAA) and only the weather forecast is fetched from Open-Meteo; the widget and intents get a read-only snapshot through an App Group.
- **Privacy/entitlements:** `NSLocalNetworkUsageDescription` + `NSBonjourServices` (macOS local-network privacy), `NSAllowsLocalNetworking` for cleartext HTTP to `.local` hosts. IP literals are ATS-exempt.

### 4b. Projections — how the next 24 hours are estimated

`EnergyForecast` (`Packages/ZendureCore/Sources/ZendureCore/EnergyForecast.swift`) is a caseless `enum` of pure, unit-tested functions plus value types; it has no UI, network or clock dependency (dates and calendars are parameters). The solar side comes from `SolarForecast` (clear-sky output of the panel arrays × Open-Meteo cloud cover); the measured side from `DayCurves` (5-minute buckets, app and 24/7 collector merged).

| Piece | Role |
|---|---|
| `loadProfile(_ days:minDays:)` | Typical home load per 5-minute bucket: mean of the last 7 measured days (home output + Smart CT grid draw). A bucket seen on fewer than `minDays` (2) days takes its hour's mean; a whole missing hour stays `nil`. Known bias: when the battery is full and the surplus is exported, the SolarFlow output counts as consumption. |
| `value(of:at:calendar:)` | Reads that profile at a **wall-clock** time (average over `[start, start + minutes)`), like `DayCurves.ingest` files measurements, so DST days still line up. |
| `calibrate(_ days:)` | Learns `Calibration` (Wh per level point, **charging** and **discharging** separately) from buckets where the battery clearly charges or discharges (> 50 W) and the next level is known. On a 10.56 kWh pack (105.6 Wh/pt nominal) it measured about 130 Wh/pt charging and 100 discharging (losses). Returns `nil` below a minimum of points; the nominal capacity (`Calibration(capacityWh:)`) is only the fallback. |
| `simulate(battery:calibration:solar:load:…)` | Quarter-hour energy balance from now on a `Battery` (level, floor = reserve `minSoc`, ceiling = `socSet`, optional output limit and charge limit): solar feeds the home first, the surplus charges up to the ceiling, the shortfall is covered by the battery within the output limit and down to the floor, the rest is grid draw. Returns `[Step]` (battery watts signed, level, grid, home, solar, solar-to-home, surplus). It stops at the first step where solar or load is unknown. Optional `gridCharging: GridCharging?` (off-peak `Tariff`, target level, AC charge watts = device `inputLimit`): in a step whose start is off-peak, the battery charges from the grid up to the target (clamped to floor…ceiling), at `watts` minus that step's solar charge (the limit caps total charging) and does not discharge below it; that energy is `Step.gridToBatteryWatts` (not solar, not `gridWatts`, which stays the home's draw; `gridImportWatts` is the sum). `nil` = the baseline, unchanged. |
| `storage(steps:battery:calibration:…)` → `Storage` | Markers in dates and durations: `reserveReachedAt` (end of autonomy), `fullAt`, `startsAtReserve` / `startsFull`, `usableWh` and how long it lasts at typical consumption without sun, grid energy and `gridSpans`, and `simulatedUntil` (so the UI says "at least until…" instead of claiming 24 h). |
| `LoadShape` / `loadShape(_:)` | Splits a day's profile into a **baseload** (10th percentile of the buckets, so one odd bucket does not drag it) and the energy above it (`variableWh`); `dailyWh` is the day's consumption. |
| `Scenario` | The "What if…" hypotheses applied to the baseline: `solarFactor` (clear / forecast / overcast / production %), `targetDailyWh`, `baseloadWatts`, and `[ExtraLoad]` (constant watts over a time range — the appliance). `load(_:shape:)` returns the scenario load: the target baseload plus the part of the measured profile above the measured baseload, scaled so the day reaches the target kWh — the shape of your days is preserved. Simulation only; nothing is written to the device. |
| `balance(_ steps:)` → `Balance` | Energy totals by origin and use (solar, home, solar→home, solar→battery, battery→home, grid, grid→battery, surplus), `gridImportWh` (grid→home + grid→battery) and the ratios `selfSufficiency` (1 − grid import/home: grid-charged energy is not autonomy) and `selfConsumption`. |
| `Tariff` (`Tariff.swift`) | kWh price: single, or peak + off-peak with 1–2 wall-clock `TimeRange`s (minutes of day, may cross midnight, start inclusive / end exclusive, start = end is empty). `price(at:calendar:)` reads hour and minute through the calendar, so DST days work (22:00–06:00 is 7 h in spring, 9 h in autumn). `cost(_:stepSeconds:calendar:)` integrates `(date, watts)` steps minute by minute, so a range starting inside a step is split exactly. Projections cost `gridImportWatts` with it; the Now savings line and the widget stay on the single/peak `kwhPrice` (aggregates without timestamps). |

Missing reserve/ceiling (not reported by the device) are assumed 10 % / 100 % and the UI flags it. Walk-forward backtest on December 2026 (7-day calibration and profile, real solar): state-of-charge error mostly 2–10 points over a day, two days at 17–18 points.

**Views.** `ProjectionsView` builds an `Inputs` snapshot (solar curves for each sky, load profile, calibration, current battery) and holds a `ScenarioSettings` value; inputs are refreshed every minute and when the weather, horizon or battery change, and the scenario and the baseline (`Outcome.Pair`) are re-simulated only when the settings change and kept in `@State`, so `body` only reads results. `DayStoryChart` (Swift Charts) draws the hero: the level line, background bands derived from each step's source (sun, battery or grid), the *Full* / *Reserve* markers and the draggable appliance span; it is `Equatable`. The scenario card is three visual controls (sky segmented control, one kWh/day slider, appliance icons) over a collapsed advanced section; the verdict sentence and tiles are computed from `Storage` and `Balance`, with deltas against the baseline when the scenario differs.

**Measurements forecast.** For today, `DayCurvesView` builds a `TodayForecast` (solar curve for the rest of the day and tomorrow's total, plus a baseline simulation to midnight) and draws it as a dashed continuation after a *Now* marker; past days get no forecast. Scrolling stays smooth because the shared hover time lives in an `@Observable HoverState` read only by an overlay marker (content sliding under a still pointer used to fire hover on every frame and rebuild every chart), and nothing is computed in `body`.

### 5. Release & auto-update pipeline

`Scripts/release.sh <version>` produces a distributable DMG:

1. `xcodegen generate` + `xcodebuild -configuration Release` (unsigned — signing is done manually because post-build `com.apple.provenance` xattrs break `codesign --force` in place).
2. Stage with `ditto --norsrc --noextattr --noacl`, then **Developer ID** sign deepest-first (Sparkle's `Autoupdate`, XPC services, `Updater.app`, the framework, then the app) with Hardened Runtime + secure timestamp (with retries — Apple's timestamp server is flaky).
3. `hdiutil` DMG (app + `/Applications` alias), **notarized** with `notarytool` and **stapled**.
4. The DMG is EdDSA-signed with Sparkle's `sign_update`; `appcast.xml` (served from this repo's `main` branch, referenced by `SUFeedURL`) points to the GitHub release asset, so installed apps self-update.

Independent verification after each release:

```bash
spctl -a -t exec -vv ZendureMonitor.app   # accepted, source=Notarized Developer ID
xcrun stapler validate ZendureMonitor-<v>.dmg
codesign --verify --deep --strict ZendureMonitor.app
```

## Remote access (away from home)

The zenSDK API only exists on your LAN, and it has **no authentication** — so **never port-forward the device's port 80 to the internet**. The safe pattern is a VPN into your home network:

1. Run [Tailscale](https://tailscale.com) (or WireGuard) on a machine that stays home (a Mac, a NAS, a Raspberry Pi, a router) and enable **subnet routing** for your LAN (e.g. `192.168.68.0/24`), or use the Zendure's IP through the tunnel.
2. Install Tailscale on your Mac; when away, the SolarFlow's LAN IP stays reachable through the tunnel.
3. In Zendure Monitor → *Settings* → *Connection* → *Advanced options* (collapsed by default), set the reachable address as **fallback host**. The app polls the primary (local) address first and switches to the fallback automatically when the primary doesn't answer.

### The 24/7 collector API

`Scripts/collector/zendure-collector.py` (stdlib Python, systemd on a Raspberry Pi) records the installation every 15 s into SQLite and serves read-only JSON: `/health`, `/today`, `/daily`, `/days`, `/curves`, `/totals` and, since 3.4, `/now` — the last complete sample kept in memory (powers, signed battery and Smart CT, per-device detail, sample age; `503` before the first sample). It is what a phone reads when away from home. Each device in `/now` also carries its reserve (`socMin`), charge ceiling (`socMax`), output limit and pack types, which the iPhone projections need. `/settings` is the one writable route: the Mac app `PUT`s the installation (rounded location, panel arrays, learnt solar correction) as a versioned JSON object of at most 64 KiB, after each projection update when the installation changed (a gain-only change at most every 15 min, a failed push retried after 10 min, an older collector without `/settings` after 1 h; array names and exact placements are never sent; `InstallationSettings` in ZendureCore), and the iPhone `GET`s it (`404` until the Mac has pushed; `/health` lists `settings` in `features`, so a client can tell an older collector from one that simply has nothing yet). Without a token, anyone on the network can read that rounded location.

- **Home consumption** follows `EnergyMath.homeTotal`: SolarFlow output + Smart CT − AC charging, so power exported to the grid is not counted as consumption (days recorded before 3.4 over-count it while exporting).
- **Optional token**: set `COLLECTOR_TOKEN` in the collector's environment and every route, `/health` included, requires `Authorization: Bearer <token>` (constant-time comparison, `401` otherwise). Enter the same token in *Settings* → *Connection* → *Advanced options* → *Collector token*; the app keeps it in the Keychain and never follows a redirect with it. The token is access control on a trusted network, not encryption: the API is plain HTTP, so with or without a token reach the collector only through your LAN or a VPN such as Tailscale, and never forward its port to the internet. Use an ASCII token.
- **Smart CT through Home Assistant**: the meter serves one HTTP client at a time, so two readers lock each other out. With `HOME_ASSISTANT_TOKEN` set, the collector reads `sensor.smart_ct_reseau` from Home Assistant and never contacts the meter; stale (over 180 s), unavailable or non-W/kW states count as « not measured », and redirects are refused. `Scripts/collector/set-ha-token.sh <ssh-host>` stores the token (hidden prompt, file readable by root only). `/health` reports `ctSource` and `lastCtError`.

Alternative for Home Assistant users: keep HA as the single LAN client of the device (e.g. [Zendure-HA-zenSDK](https://github.com/Gielz1986/Zendure-HA-zenSDK)) and access HA remotely; this app remains the local, zero-dependency companion.

## iPhone app (iPhone Duo)

`Phone/` holds a read-only iPhone app ([ETUDE-IOS.md](ETUDE-IOS.md), French), tested on a physical iPhone Duo. Sections: *Now*, *Measures* (the Mac's Measurements charts: solar, battery, battery level, consumption, grid and self-sufficiency for a day, with today's forecast dashed until midnight; bars per day or month for a week, month or year; from `/curves` and `/totals`. Dragging across a day chart reads the same time on every card), *Projections* (24 or 48 h, forecast / clear / overcast sky: verdict, solar / home / grid energy and the projected battery level, computed with the Mac's `ProjectionCalculator` from the installation the Mac pushes to `/settings`, seven days of `/curves`, Open-Meteo at the shared rounded location and a live `/now`; paused when the last sample is over two minutes old, clear-sky projection announced when the forecast is missing) and *Devices* (each SolarFlow from `/now`, Smart CT, collector health from `/health`); tabs on iPhone, adaptable sidebar when the Duo is open. Laid flat in landscape with the Duo closed (tent), it becomes a large always-on display (idle timer off while shown). It shows *Now* from the 24/7 collector (`/now` every 5 s while in the foreground, today's `/curves` every minute, optional Bearer token in the Keychain). Typing `demo` as the collector address shows a fictitious installation.

- **Widget** (`PhoneWidget/`, extension `ZendureWidgetPhone`): small and medium Home Screen widgets (battery ring, solar, home and grid) and Lock Screen widgets (circular battery gauge, rectangular battery / solar / time, inline). It reads `/now` straight from the collector about every 15 minutes, always shows the time of the measurement, and keeps the last good sample, dimmed and flagged, when the collector does not answer. The collector address lives in the App Group `group.fr.lauriat.ZendureMonitor.phone`; the token stays in the Keychain, shared through the app's keychain access group and readable after first unlock so the widget refreshes while the phone is locked.

- **Two sources**: the 24/7 collector, or the user's **Zendure account** for people without one ([design](ETUDE-IOS-COMPTE-ZENDURE.md), French). `MeasureSource` hides the difference from the screens; `ZendureAccount` is an actor that reads the official app's private API (live state every 15 s, minute curves, daily totals). That API carries no Smart CT data, so home power is labelled "supplied by the battery and solar", never consumption, and grid and self-sufficiency are left out. Each curve is checked against Zendure's own total. Credentials stay in the device Keychain and only go to `zendure.tech` over HTTPS; a refused password is not sent again until it is retyped. European accounts only; models other than the 2400 Pro are marked as not verified yet.
- **Living scene**: *Now* and *Projections* open on the house at the time shown: sky, sun, battery level and moving energy flows. Dragging along the chart moves the scene through the measured day or the forecast; a button replays it. Two styles, *Ciel vivant* (landscape) and *Flux animés* (diagram). Drawn with SwiftUI `Canvas`, frozen with Reduce Motion, replaced by plain tiles at large text sizes.
- **Layout by width, not posture**: one column below 600 pt (any iPhone, iPhone Duo closed: 382 × 644 pt usable); two panels when the iPhone Duo is open, split on the hinge reported by `GeometryProxy.reservedRegions(kind: .division)` (iOS 27.1). The last known fold is kept, with a 40 pt band at the window centre before the system reports one, so nothing is drawn on the crease.
- **Accessibility**: VoiceOver reads values with their units in words and each chart as one summarised element (with an audio-graph descriptor), announces an outage once it has lasted about 12 seconds, then the recovery; tiles stack and charts grow at large Dynamic Type sizes; with *Differentiate Without Color*, day curves get distinct dashes. The scene's animation stops with *Reduce Motion*, when nothing flows, when the last sample is old and under the tent display.
- **Build**: scheme `ZendureMonitorPhone`, iOS 26 deployment target, built with the iOS 27.1 SDK (`DUO_SDK` compilation condition for the iPhone Duo APIs). CI builds and tests it without `DUO_SDK`, because its runner has Xcode 26.6. `ZendureMonitorPhoneTests` covers the model and address parsing, and renders views offscreen when `TEST_RUNNER_RENDER_DIR` is set. Fold the simulator with Xcode 27's Device Hub (Closed / Partially Open / Open).

## Build from source

```bash
brew install xcodegen
git clone https://github.com/vincentlauriat/ZendureMonitor.git && cd ZendureMonitor
xcodegen generate
xcodebuild -project ZendureMonitor.xcodeproj -scheme ZendureMonitor \
  -configuration Debug build CODE_SIGNING_ALLOWED=NO -derivedDataPath build
codesign --force --deep -s - build/Build/Products/Debug/ZendureMonitor.app
open build/Build/Products/Debug/ZendureMonitor.app
```

### Deep links and keyboard shortcuts

The app registers the `zendure-monitor://` URL scheme (`CFBundleURLTypes` in `project.yml`; parsing in `ZendureCore/DeepLink.swift`, unit-tested). Since 3.0 each link selects a section of the single main window (the 2.x window names are kept so existing links and widgets still work):

| URL | Opens |
|---|---|
| `zendure-monitor://dashboard` | *Now* (also the widget tap target) |
| `zendure-monitor://history` | *History* (also the large widget's 14-day bars) |
| `zendure-monitor://history/day?date=2026-11-28` | *Measurements* → Day, on that date |
| `zendure-monitor://sunroad` | *Sun* |

```bash
open "zendure-monitor://history/day?date=2026-11-28"
```

Keyboard: the *Go* menu selects a section — ⌘1 Now, ⌘2 Measurements, ⌘3 Projections, ⌘4 History, ⌘5 Sun, ⌘6 Devices — ⌘0 brings the main window back, ⌘R Refresh, ⇧⌘E Export history CSV, ⌘← / ⌘→ previous / next day or period, and *Check for Updates…* is in the app menu.

### Shortcuts, Siri and Spotlight

Two App Intents (`Sources/Intents/`, French source strings with `AppShortcuts.xcstrings` translations), both **read-only**: *Open a section* (Now, Measurements, Projections, History, Sun, Devices) and *Solar status* (`SolarStatusSummary`: solar, battery, home and grid in one sentence). Battery control is deliberately never an intent.

### Beta update channel

Sparkle only offers appcast items without a `<sparkle:channel>` by default. To also receive items tagged `<sparkle:channel>beta</sparkle:channel>` (also Settings → Advanced → Beta updates):

```bash
defaults write fr.lauriat.ZendureMonitor betaUpdates -bool true    # opt in
defaults delete fr.lauriat.ZendureMonitor betaUpdates              # back to stable
```

The key is read by `UpdaterDelegate.allowedChannels(for:)` on every check, so no relaunch is needed.

To publish a beta: `CHANNEL=beta ./Scripts/release.sh 3.0.0-beta.1`. The script adds the item to `appcast.xml` with its channel tag and keeps the stable item; it takes the minimum macOS from the built app's `LSMinimumSystemVersion`. A stable release rewrites the feed.

## Roadmap

Work is tracked in the [issues](https://github.com/vincentlauriat/ZendureMonitor/issues) and [milestones](https://github.com/vincentlauriat/ZendureMonitor/milestones); see [CONTRIBUTING.md](CONTRIBUTING.md).

Upcoming versions: [ROADMAP.md](ROADMAP.md) (French). iPhone and iPhone Duo feasibility study: [ETUDE-IOS.md](ETUDE-IOS.md) (French).

- [x] v1.0 — live production in the menu bar, local zenSDK polling, Bonjour discovery, Sparkle auto-update
- [x] v1.1 — trend graphs: metric cards with sparklines (solar, home, battery flow) and a battery ring gauge
- [x] v1.2 — menu bar display options, launch at login, low-battery alert, today's energy counter, per-pack details, VPN fallback host
- [x] v1.3 — macOS widget (App Group snapshot), battery control tab (`POST /properties/write`), CSV export of the history
- [x] v1.4 — dashboard window with animated energy-flow diagram; optional 24/7 collector (LaunchAgent + SQLite + JSON API) feeding complete history
- [x] v1.2 — multi-day production history (daily kWh bar chart)
- [x] v1.5 — hub-centric flow diagram (batteries, grid, home, off-grid outlet as peripherals), Sun window (local ephemerides + production overlay + theoretical output), Juicy-style panel with period selector and stats, savings estimates (€/CO₂), extra opt-in notifications, permissions check, unit tests + GitHub Actions CI
- [x] v1.6 — daily solar split (direct/stored + grid total) in panel & dashboard, offline resilience (stale values kept & dimmed), sticky VPN fallback, local-midnight day rollover, colored header actions, EnergyMath unit tests
- [x] v1.7 — large widget (14-day histogram), weather in the Sun window (Open-Meteo, cloud-adjusted forecast), redesigned Sun window, extracted & tested DailyAccumulator
- [x] v1.8 — outage alerts: device-unreachable notification, zero-production-in-daylight notification, ⚠️ menu bar offline state (tested OutageWatchdog)
- [x] v1.9 — Sun window v3: per-array orientations with live azimuth/tilt sliders, animated sky dome, solar compass with iso-incidence loops, twilights & seasons, atmospheric transmittance in the yield model, one-screen layout (tested SolarGeometry)
- [x] v1.10 — optional Zendure Cloud mode (Cloud Key → signed deviceList → real-time MQTT, Keychain, read-only), Smart CT support (real grid draw + home total consumption on the LAN), redesigned energy-flow diagram (aligned diamond, measured grid→home arc, per-pack chips), connection footer, Network settings tab (tested Cloud layer + Smart CT parser)
- [x] v1.10.3 — home consumption card in the menu bar panel (total = measured grid draw + SolarFlow output, per-source breakdown, honest fallback without a Smart CT)
- [x] v1.10.4 — distinct UI state for an unreachable Smart CT (LAN-only meter, e.g. remote Cloud mode): partial value clearly flagged in the panel card and dashboard caption
- [x] v1.11 — automatic local ⇄ cloud switching (failure-streak detection, 60 s local probe to come back, "bascule auto" footer note) and collapsible/configurable panel cards (per-card collapse with key value, per-card visibility toggles)
- [x] v1.11.1 — clearer Cloud-mode MQTT diagnostics: session-takeover detection (one real-time session per Cloud Key), SUBACK refusal surfaced, malformed device-list entries filtered
- [x] v1.12 — energy history window: daily kWh bars over 7/30/90/365 days per device, per-device metric lists, lifetime totals, local disk cache, HTTP debug log (private Zendure app API, Keychain credentials, tested request builders/parsers)
- [x] v2.0 — SunRoad: house, OSM neighborhood (buildings + roads) and sun in native 3D, real cast shadows, auto-detected house, animated energy flows, production ribbon on the sun arc, weather-veiled light, ±48 h timeline, layer toggles, wall mode (tested geo projection + Overpass parser)
- [x] v2.1 — Helios-style consumption curve (continuous 24 h circle, quarter-hour pins, live “⌂ W” badge above the house) and expected clear-sky production curve on the same scale as the actual bars; History no longer shows the Smart Meter 3CT with all-zero data; local poll rejects a Smart CT answering at the SolarFlow address
- [x] v2.2 — Sankey reading of the energy flow alongside the schematic (ribbon width = watts, explicit hub residual, non-proportional hatched band for the unmeasured grid→home draw), switchable and remembered
- [x] v2.3 — multi-device: several SolarFlow units aggregated into one installation (parallel polling, address list, per-device card, partial-total warnings, per-device outage and battery alerts, cloud aggregation, per-device battery control)
- [x] v2.3.1 — reserve, maximum charge and surplus feed-in controls (one device or all), with confirmations for feed-in and for a reserve that would trigger grid charging
- [x] v2.3.2 — menu bar icon tinted by grid status (green self-consumption, orange grid draw, Smart CT)
- [x] v2.4.0 — **day curves** in the History window (battery power, battery level, consumption, grid draw, 24 h solar forecast), **Raspberry Pi collector** (multi-device + Smart CT, day curves, systemd deploy script), ATS exception for `*.ts.net`
- [x] v2.5.0 — Measurements tab: date picker, Week / Month / Year totals (app + collector `/totals`, coverage shown)
- [x] v2.5.1 — automatic update checks start at launch (they previously waited for a first manual check)
- [x] v2.5.2 — battery charts charge-up / discharge-down, forecast overlaid on measured production, day charts on one time scale with a shared hover cursor, cloud connection row, VoiceOver menu bar label, 121 missing translations, history renders without disk reads
- [x] v3.3.0 — **self-sufficiency** in Now and Measurements (5-min slots where the Smart CT answered, energy-weighted over periods, collector `/totals` extended), Today chart completed by the 24/7 collector, compact Connection settings
- [x] v3.2.0 — **replayable Sun**: ±48 h strip driving the 3D scene (measurements, then projection), building shade on the panels (`Shading`), solar forecast fitted to measurements (`SolarGain`), Smart CT through Home Assistant; fix: grid draw counted once in typical consumption
- [x] v3.1.0 — **Projections** section (⌘3): one hero chart of the projected battery level on source bands, verdict + autonomy / grid / self-sufficiency tiles, visual *What if…* scenarios (sky, consumption, appliance), measured-learned battery calibration (`EnergyForecast`); Measurements continue today's curves with a dashed forecast; smoother scrolling; History ⌘4, Sun ⌘5, Devices ⌘6
- [x] v3.0 — **full UX overhaul** (macOS 26): one main window with sidebar (Now, Measurements, History, Sun, Devices), regular Dock app, compact menu-bar panel with a four-state supply-tinted sun, Sankey hero, full-bleed Sun with inspector/Layers/Liquid Glass, Adjust Limits with dated write log and restore, six-pane Settings, first-run welcome, redesigned widgets, read-only Shortcuts/Siri actions, layered app icon, EnergyStore (2-year local history)
- [ ] Next — SunRoad polish (street names, vegetation/water, neighborhood radius setting, mirrored cardinal letters fix), cloud `outputPower` mapping (~3 s home flow), zenSDK fault/error fields in the dashboard, Chinese localization, reorderable cards, widget refresh button (AppIntents), grid-draw daily history from the Smart CT
- [x] v2.6.0 — file-backed history kept 2 years, shared energy palette and SOC thresholds, VoiceOver chart descriptors, Reduce Motion, menu commands and shortcuts, `zendure-monitor://` deep links, widget links
- [ ] v2.5 — off-peak/peak-hours optimizer (local scheduler via `POST /properties/write`)

## Acknowledgements

- [Zendure/zenSDK](https://github.com/Zendure/zenSDK) — official local API documentation
- [Gielz1986/Zendure-HA-zenSDK](https://github.com/Gielz1986/Zendure-HA-zenSDK) — Home Assistant integration that proved the local-first approach
- [Sparkle](https://sparkle-project.org) — macOS app update framework

## License

MIT — see [LICENSE](LICENSE).
