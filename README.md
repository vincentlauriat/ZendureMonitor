# Zendure Monitor

[![Release](https://img.shields.io/github/v/release/vincentlauriat/ZendureMonitor)](https://github.com/vincentlauriat/ZendureMonitor/releases)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-blue)
![License](https://img.shields.io/badge/license-MIT-green)

A tiny macOS menu bar app that shows the **live solar production of a Zendure SolarFlow battery** — local-first (on your LAN: no cloud account, no broker, no credentials), with an **optional Zendure Cloud mode** for when the local API isn't reachable.

```
☀️ 842 W          ← in your menu bar, refreshed every 5 s
```

Click the icon for the details: battery state of charge, charge/discharge power, per-pack SOC/temperature, output to home, grid input, per-MPPT PV input, and today's solar energy.

New in 2.6: day curves and totals are kept **on your Mac for two years**, every view uses **one colour per energy source**, VoiceOver describes every chart and *Reduce Motion* is honoured, plus **keyboard shortcuts** (⌘1–⌘3, ⌘R, ⇧⌘E, ⌘←/⌘→) and `zendure-monitor://` links.

**3.0 beta** (beta channel, macOS 26+): one main window with a sidebar (Now, Energy, Sun, Devices), a regular Dock app, a compact menu-bar panel, *Adjust Limits…* with a dated write log and restore, and six-pane Settings. See [release notes](release/release-notes-3.0.0-beta.1.md).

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

Options: choose what the menu bar shows (solar W, battery %, home W — or icon only), launch at login, low-battery notification with a configurable threshold, theme override (auto/dark/light), and an optional fallback host for remote access over a VPN. UI localized in **French and English**.

## Screenshots

| Light | Dark |
|:---:|:---:|
| ![Panel, light theme](docs/panel-light.png) | ![Panel, dark theme](docs/panel-dark.png) |

![SunRoad — the neighborhood in 3D under the sun's real arc, with the sidebar](docs/sunroad.png)

**Dashboard window** — the energy flow in **two readings you can switch between** (the choice is remembered), plus every indicator the local API exposes:

- **Schematic** — the hub-centric animated diagram: SolarFlow at the center, panels, batteries, public grid, home and the off-grid outlet around it. Shows the *topology* of the installation.
- **Sankey** — the same flows as proportional ribbons: ribbon width is watts, so the *split* reads at a glance (how much PV goes to the house vs into the battery). Sources on the left, uses on the right, and because a Sankey visually asserts that everything in comes back out, the hub's residual is drawn explicitly as a grey "Pertes & conversion" (or "Écart de mesure") ribbon rather than silently absorbed. Without a Smart CT the unmeasured grid→home draw keeps a **fixed, hatched, non-proportional** band — giving it a width would invent a number, dropping it would claim it is zero.

![Dashboard, schematic reading](docs/dashboard.png)

The same moment and the same numbers, read as a Sankey — the grid (1.19 kW) feeds the house as a wide band that bypasses the hub entirely, while the solar production (435 W) flows through it:

![Dashboard, Sankey reading](docs/dashboard-sankey.png)

**SunRoad** — your house, your neighbourhood (OpenStreetMap) and the sun in a 3D scene, with a ±48 h timeline, real shadows, the day's sun arc and your panel arrays; its sidebar holds a per-array breakdown with **azimuth and tilt sliders** that re-aim an array live, local ephemerides (NOAA algorithm, nothing leaves the Mac), the clear-sky theoretical output and the local weather (Open-Meteo) with a cloud-adjusted forecast. (SunRoad replaced the 1.x Sun window and its sky dome in 2.0.)

![SunRoad](docs/sunroad.png)

## Supported hardware

Tested on a **SolarFlow 2400 Pro**. Any Zendure device that ships the local zenSDK REST API should work: SolarFlow 2400 AC / AC+ / AC Pro, 800 (Pro/Plus), 1600 AC+, 3000 Mix AC+, 4000 Mix.

## Install

1. Download the latest `ZendureMonitor-x.y.z.dmg` from [Releases](https://github.com/vincentlauriat/ZendureMonitor/releases) (signed & notarized).
2. Drag **ZendureMonitor.app** to `/Applications` and launch it.
3. Accept the **local network** permission prompt (required to reach the battery).
4. Click the ☀️ icon → *Réglages…* → *Rechercher sur le réseau* (or type the device IP) → *Tester*.

Updates are delivered in-app via [Sparkle](https://sparkle-project.org).

> **If discovery finds nothing:** the local API may be disabled on your unit. In the Zendure mobile app, add a **HEMS** integration and then quit it — this is the documented way to persistently enable the local API.

## Documentation

- **[User guide — Français](docs/guide/fr/)** · **[English](docs/guide/en/)** — installation, first setup, every window explained, widgets, battery control, remote access, FAQ & troubleshooting ([index](docs/guide/README.md))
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

Writing uses `POST /properties/write` with `{"sn": …, "properties": {"acMode": 2}}`. The app only writes from the **Control** settings tab (local mode only; the cloud mode is read-only), one property at a time, after an explicit *Apply*, with a confirmation for the risky values (a reserve above the current level makes the firmware charge from the grid at up to ≈2.4 kW per unit; enabling surplus feed-in; a 0 W output limit). Everything else is read-only.

### 2. The optional Cloud mode (1.10)

When the local API isn't reachable (device offline on the LAN, or you're away without a VPN), the app can read the same data through Zendure's servers. The protocol is the one used by Zendure's own Home Assistant integration: the **Authorization Cloud Key** copied from the mobile app is base64 for `<apiUrl>.<appKey>`; a SHA1-signed `POST /api/ha/deviceList` returns the account's devices plus **MQTT credentials**; the app then subscribes to `/{productKey}/{deviceKey}/#` (both topic forms) and merges the device's partial `properties/report` messages, with a `getAll` safety poll every 60 s. The MQTT client is a dependency-free MQTT 3.1.1 implementation on Network.framework (`Sources/Cloud/`). The key lives in the **macOS Keychain**, the raw token never leaves the Mac, and cloud mode is **read-only** — the control tab stays local-only. `Scripts/cloud-probe.swift` is a CLI probe that dumps every topic and key the cloud publishes for your account.

**Smart CT:** the SmartMeter3CT is *not* exposed by the cloud's HA endpoint — but it answers on the LAN like any zenSDK device (`GET /properties/report` → per-phase and total apparent power at the panel). The app polls it directly (Settings → Network, with Bonjour detection) in both modes, which is what turns the flow diagram's grid→home arc into a measured value and yields the home's total consumption.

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
  ZendureMonitorApp.swift   @main — MenuBarExtra (LSUIElement agent app), Settings scene,
                            dashboard, History and SunRoad windows, shared Dock activation
                            policy; starts the Sparkle updater at launch
  Components/               reusable card/gauge/sparkline views (Swift Charts), the energy-flow
                            diagram and the Sun card — shared design language with MacInside
  Monitor.swift             @MainActor ObservableObject: async polling loop (2–60 s, URLSession,
                            5 s timeout), local/cloud data source switch, daily curve/peak
                            persistence, savings, notifications
  Cloud/                    optional cloud mode: Cloud Key decoding, SHA1-signed deviceList,
                            dependency-free MQTT 3.1.1 client (Network.framework), partial-report
                            merging, Keychain storage — read-only by design
  DeviceState.swift         zenSDK payload model + tolerant JSONSerialization parser
  SmartCT.swift             SmartMeter3CT local report (per-phase + total grid draw)
  Discovery.swift           Bonjour browser (_zendure._tcp + _http._tcp) resolving hostnames
  MenuView.swift            dropdown panel (header with icon actions, cards, period selector)
  DashboardView.swift       dashboard window (flow diagram + full indicator cards)
  SunRoad/                  SunRoad window: SceneKit scene (OSM buildings/roads, sun arc,
                            panels, shadows), HUD, timeline, sidebar (arrays with live
                            azimuth/tilt sliders, ephemerides, twilights, yield, weather)
  HistoryView.swift         History window: Measurements (DayCurvesView, PeriodTotalsView)
                            and the Zendure-account history (HistoryService)
  SettingsView.swift        tabs: device (local/cloud source), display, sun, notifications,
                            control, network (Smart CT, fallback host, collector), general
  LocationFetcher.swift     one-shot CoreLocation fix to prefill the sun position
  PermissionsStatus.swift   upfront permissions check (local network, location, notifications)
  Updater.swift             Sparkle SPUStandardUpdaterController wiring
Packages/ZendureCore/       local Swift package (Foundation only), linked by the app, the widget
                            and the tests: Format, SunCalc (NOAA ephemerides, twilights,
                            solstices), SolarGeometry (panel arrays, incidence, clear-sky
                            output), EnergyMath, DailyAccumulator, DayCurves, PeriodTotals,
                            SolarForecast, OutageWatchdog, BatteryAlerts, widget snapshot
Tests/                      unit tests (parser, SunCalc, SolarGeometry, Format) — CI on every PR
```

Design choices:

- **`MenuBarExtra` with `.window` style** — the label is plain `Text` with an interpolated SF Symbol, so the menu bar shows live wattage (`☀️ 842 W`, `— W` when unconfigured). When the grid status is known (Smart CT), the label switches to an `HStack` with a non-template `NSImage` symbol (`SymbolConfiguration(paletteColors:)`): a template image would be recoloured by the system and lose its tint.
- **Polling, not push.** The device has no local push channel; a 5 s `GET` of a ~2 KB JSON is negligible for both sides. The loop is a cancellable `Task` that restarts when host or interval changes.
- **Stale-data policy:** on errors the last reading stays visible (with a warning row) for 60 s, then the display falls back to "no data" — avoids flapping on a single missed poll.
- **Privacy/entitlements:** `NSLocalNetworkUsageDescription` + `NSBonjourServices` (macOS local-network privacy), `NSAllowsLocalNetworking` for cleartext HTTP to `.local` hosts. IP literals are ATS-exempt.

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
3. In Zendure Monitor → *Réglages* → *Accès distant*, set the reachable address as **fallback host**. The app polls the primary (local) address first and switches to the fallback automatically when the primary doesn't answer.

Alternative for Home Assistant users: keep HA as the single LAN client of the device (e.g. [Zendure-HA-zenSDK](https://github.com/Gielz1986/Zendure-HA-zenSDK)) and access HA remotely; this app remains the local, zero-dependency companion.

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

The app registers the `zendure-monitor://` URL scheme (`CFBundleURLTypes` in `project.yml`; parsing in `ZendureCore/DeepLink.swift`, unit-tested). Each link opens or focuses its single-instance window:

| URL | Opens |
|---|---|
| `zendure-monitor://dashboard` | Dashboard (also the widget tap target) |
| `zendure-monitor://history` | History (also the large widget's 14-day bars) |
| `zendure-monitor://history/day?date=2026-11-28` | History → Measures → Day, on that date |
| `zendure-monitor://sunroad` | SunRoad |

```bash
open "zendure-monitor://history/day?date=2026-11-28"
```

While a window is open (the menu bar is hidden otherwise, the app being `LSUIElement`): ⌘1 Dashboard, ⌘2 History, ⌘3 SunRoad (Window menu), ⌘R Refresh, ⇧⌘E Export history CSV, ⌘← / ⌘→ previous / next day or period in History, and *Check for Updates…* in the app menu.

### Beta update channel

Sparkle only offers appcast items without a `<sparkle:channel>` by default. To also receive items tagged `<sparkle:channel>beta</sparkle:channel>` (from 3.0, also Settings → Advanced → Beta updates):

```bash
defaults write fr.lauriat.ZendureMonitor betaUpdates -bool true    # opt in
defaults delete fr.lauriat.ZendureMonitor betaUpdates              # back to stable
```

The key is read by `UpdaterDelegate.allowedChannels(for:)` on every check, so no relaunch is needed.

To publish a beta: `CHANNEL=beta ./Scripts/release.sh 3.0.0-beta.1`. The script adds the item to `appcast.xml` with its channel tag and keeps the stable item; it takes the minimum macOS from the built app's `LSMinimumSystemVersion`. A stable release rewrites the feed.

## Roadmap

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
- [ ] v3.0 — **full UX overhaul** (beta 1 out: main window, Now, Devices, Adjust Limits, Settings, menu-bar panel; next: Energy merge, widgets, App Intents)
- [ ] Next — SunRoad polish (street names, vegetation/water, neighborhood radius setting, mirrored cardinal letters fix), cloud `outputPower` mapping (~3 s home flow), zenSDK fault/error fields in the dashboard, Chinese localization, reorderable cards, widget refresh button (AppIntents), grid-draw daily history from the Smart CT
- [x] v2.6.0 — file-backed history kept 2 years, shared energy palette and SOC thresholds, VoiceOver chart descriptors, Reduce Motion, menu commands and shortcuts, `zendure-monitor://` deep links, widget links
- [ ] v2.5 — off-peak/peak-hours optimizer (local scheduler via `POST /properties/write`)

## Acknowledgements

- [Zendure/zenSDK](https://github.com/Zendure/zenSDK) — official local API documentation
- [Gielz1986/Zendure-HA-zenSDK](https://github.com/Gielz1986/Zendure-HA-zenSDK) — Home Assistant integration that proved the local-first approach
- [Sparkle](https://sparkle-project.org) — macOS app update framework

## License

MIT — see [LICENSE](LICENSE).
