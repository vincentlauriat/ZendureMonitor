# Zendure Monitor — Design Direction (v3 redesign)

Goal: a Mac app Apple could have made; a model of ergonomics, technical quality and desirability; every current feature kept.
Method: read the views (file:line below), fetched the HIG as DocC JSON (pages cited by slug under https://developer.apple.com/design/human-interface-guidelines/<slug>), and reasoned from Apple first-party analogues. No code written.

Direction in one paragraph: **one main window with a four-item sidebar (Now, Energy, Sun, Devices), a native menu-bar menu, a regular Dock app, one Settings window with six panes, and one colour/shape vocabulary for energy that is used in every chart, widget and glyph.** Four windows, 7 settings tabs, 5 copies of the 14-day bars, 7 meanings of "Historique" collapse into one coherent place each.

---

## 1. Diagnosis against the HIG

Ordered by impact. Line refs are to `Sources/` unless noted.

### D1. Colour means different things in different screens (and is the only carrier of meaning)
HIG color: *"Avoid using the same color to mean different things. Use color consistently throughout your interface, especially when you use it to help communicate information like status or interactivity."* and *"Avoid relying solely on color to differentiate between objects, indicate interactivity, or communicate essential information... you can use text labels or glyph shapes to identify objects or states."* (https://developer.apple.com/design/human-interface-guidelines/color)
- Battery charge is green in MenuView:22 and DashboardView:33 but green means **discharge** in PeriodTotalsView:13 (charge is teal at :14); DayCurvesView:25 makes battery green, SOC teal.
- Orange = grid (MenuView:21) = battery discharge (MenuView:23, DashboardView:34) = solar in DayCurvesView:29 (while solar is yellow in MenuView:19, PeriodTotalsView:17, SunRoadSidebar:118).
- Home is blue (MenuView:20) in panels but indigo (DayCurvesView:27).
- SOC thresholds disagree: panel 15/40 (MenuView:450-456), dashboard red only <15 (DashboardView:175), widget <=15.
- Header action icons are decorative rainbow: blue/orange/purple/teal (MenuView:323-338), colours with no meaning.
- Menu-bar sun tinted green/orange as the only signal of "house on grid" (ZendureMonitorApp.swift:78-111, `accessibilityDescription: nil` at :108, non-template image at :110). Fails the "not colour alone" rule twice, and a non-template image does not adapt to menu-bar contrast.
- Wi-Fi/temperature rows colour-only (DashboardView:217, 325-329).

### D2. Menu bar extra is a 320 pt panel with six cards
HIG the-menu-bar: *"Display a menu — not a popover — when people click your menu bar extra. Unless the app functionality you want to expose is too complex for a menu, avoid presenting it in a popover."* Current: `.menuBarExtraStyle(.window)` (ZendureMonitorApp.swift:15), six collapsible cards + period picker + CSV export + four icon buttons (MenuView:25-48, 298-353). It duplicates the dashboard, so the "too complex" exception cannot honestly be claimed.

### D3. Menu-bar-only app that fakes a Dock presence
`LSUIElement` + `WindowPolicy` toggling `.regular`/`.accessory` (ZendureMonitorApp.swift:45-63). HIG the-menu-bar: *"Let people — not your app — decide whether to put your menu bar extra in the menu bar"* and *"Avoid relying on the presence of menu bar extras. The system hides and shows menu bar extras regularly..."*; and *"Consider exposing app-specific functionality in other ways, too... a Dock menu... is always available when your app is running."* If macOS hides the extra (notch, crowded bar), the app is unreachable. No `.commands`, one `keyboardShortcut` in the whole app (HistoryView:376): no menu-bar commands for any feature. HIG: *"Provide a Window menu even if your app has only one window"*.

### D4. Four disconnected windows, no navigation, naming chaos
Dashboard / History / SunRoad (+ Settings) opened by icons (MenuView:323-338); `Window` scenes at ZendureMonitorApp.swift:22-41. Titles contain the app name (DashboardView:11 "Zendure Monitor — Tableau de bord"); HIG toolbars: *"Don't title windows with your app name"*, *"keep the title under 15 characters"*. "Historique" means seven things: History window, its tab "Historique" (cloud, HistoryView:29), tab "Mesures" (HistoryView:28), panel card (MenuView:239), dashboard card (DashboardView:250), Settings "Historique 24/7" (SettingsView ~839), the widget's 14-day bars. 14-day bars are drawn in 5 places (MenuView:81, 244, DashboardView:253, SunRoadSidebar:118, widget large). Three period vocabularies: 15 min/Jour/14 j (MenuView:90-92), Jour/Semaine/Mois/Année (DayCurvesView:38-43), 7/30/90/365 j (HistoryView:84-89).

### D5. Settings: too many panes, wrong content, hazardous action
Seven tabs (SettingsView:11-25), fixed 500 pt (:27). HIG settings: *"Minimize the number of settings you offer"*, *"prefer letting people modify task-specific options without going to your settings area"*, *"Respect people's systemwide settings and avoid including redundant versions of them"*. Violations: theme override (SettingsView:405-415, Monitor:22-24; HIG dark-mode: *"Avoid offering an app-specific appearance setting"*); panel-card visibility toggles (SettingsView:394-399) are task options; **Control** pane writes to the battery (SettingsView:542-815, alerts at :713-725) inside Settings; credentials live in two places (Device tab cloud key vs History sign-in HistoryView:367-375); debug HTTP log exposed in History (HistoryView:71).

### D6. Accessibility is effectively absent
No accessibility label/value anywhere except one `accessibilityHidden` (MetricCard:64). No chart descriptors. Custom-drawn CircularGauge, EnergyFlowView, SankeyFlowView expose nothing to VoiceOver. Collapsible card headers are `onTapGesture` on an HStack (MetricCard:68): not focusable, not keyboard operable, invisible to VoiceOver. Double-click-to-open on charts (MenuView:466-474) is undiscoverable. No Reduce Motion handling although flow links, beads and gauges animate (grep: none). 17 hard-coded `.font(.system(size:...))`. HIG charts: *"Make every chart in your app accessible."* HIG accessibility: *"When this setting [Reduce Motion] is active, ensure your app... responds by reducing automatic and repetitive animations"*. Note: Swift Charts `Chart` views (DayCurves, PeriodBar, Sparkline, DailyBarChart) get default VoiceOver/audio graph support; the gap is missing summaries/labels and the custom-drawn views.

### D7. Duplicated and inconsistent presentation
Local colour constants copied into 5 files (MenuView:19-23, DashboardView:30-34, DayCurvesView:25-29, PeriodTotalsView:13-17); `packSummary` duplicated (MenuView:147, DashboardView:317); chart heights ad hoc (36/40/56/72/110/170/180/200). The panel and dashboard show the same cards in different sizes.

### D8. Copy and localisation
Mixed tu/vous: "renseigne" (DashboardView:74) vs "Renseignez" (MenuView:228) vs "Clique sur ta maison" (SunRoadView:179). Long footnotes as body copy (MenuView:222-231, DashboardView:64-74). ~100 UI strings missing from the String Catalog (inventory). Stale pointers: forecast card sends users to "SunRoad -> réglages" but settings are in Settings -> Soleil. Dashboard "Connexion" row wrong in cloud mode (DashboardView:238-240 reads `usingFallback` only).

### D9. Behavioural/technical defects the redesign must fix at the root
Sparkle auto-check starts only after the user clicks "Check for updates" once (`Updater.controller` is a lazy static, Updater.swift) — controller must start at launch. SkyDomeView (627 lines) is dead code except PanelGlyph/ArrayPalette/Cardinal. Permissions are checked up-front (PermissionsStatus) rather than when needed (HIG onboarding: *"Postpone nonessential setup flows"*).

### D10. Materials and glass (what is already right)
`.regularMaterial` cards (MetricCard:37) are a standard material in the content layer — allowed. HIG materials: *"Don't use Liquid Glass in the content layer... use standard materials for elements in the content layer, such as app backgrounds."* The SunRoad HUD/timeline over a 3D scene (SunRoadView:102, 207, 305) is the textbook place for glass: *"Only use clear Liquid Glass for components that appear over visually rich backgrounds."* — but it is hand-rolled `ultraThinMaterial`, a bespoke eye button at 0.4 opacity (:107) and six checkboxes in the HUD (:246-251). The 3D scene itself is the best asset in the app.

### D11. Widget
`containerBackground { Color.clear }` (ZendureWidget.swift:36): no accented/vibrant handling, no `widgetAccentable`, no deep link; small and medium share one layout (`smallMediumContent`). HIG widgets: *"Avoid expanding a smaller widget's content to simply fill a larger area"*, *"Avoid very small font sizes... 11 points or larger"*.

---

## 2. Information architecture

### 2.1 Entry points
1. **Dock app (regular activation policy)**, with a Dock menu (live values as disabled items; Open Now / Open Sun / Open Settings…). Removes `WindowPolicy`.
2. **Menu bar extra = native menu** (`MenuBarExtra` `.menu` style), per HIG. Optional: people choose to show it (setting + first-run question; on by default). Label: template SF Symbol + up to three short segments (as today: solar W, SOC %, home W).
3. **Widgets** (small/medium/large) deep-linking to Now/Energy.
4. **Notifications** (no control actions), **Shortcuts/App Intents** (later, §5).
5. File/View/Go/Window menus with commands for every destination.

Menu (native items, values refresh in place):
```
 [sun.max.fill]  Solar            842 W
 [battery]       Battery     76 %  ·  Charging 310 W
 [house.fill]    Home             540 W
 [bolt.horizontal.fill] Grid      0 W   (Importing 210 W)
 ─────────────────────────────────
 Updated 14:32:07 · Local network      (disabled)
 ⚠ SolarFlow 2 not responding — totals partial   (only when true)
 ─────────────────────────────────
 Open Zendure Monitor        ⌘0
 Sun…                        ⌘3
 Settings…                   ⌘,
 Check for Updates…
 Quit Zendure Monitor        ⌘Q
```
Status lines always pair a glyph with text. If the owner prefers a glanceable panel, it must be limited to the "too complex for a menu" exception (decision O2).

### 2.2 Main window
One `Window` ("Zendure Monitor", `NavigationSplitView`), default 1040x720, min 780x520, position/size restored (HIG launching: *"Restore the previous state when your app restarts"*). Window title = current section; subtitle = status. Sidebar (HIG sidebars: max two levels, hideable, icons use accent colour):

```
Monitor
  Now        (gauge.with.needle / "bolt.horizontal.circle")
  Energy     (chart.bar.xaxis)
  Sun        (sun.horizon.fill)
Installation
  Devices    (battery.100percent.bolt)   → children only if >1 device
```
Settings stays a separate window (⌘,), as HIG requires.

### 2.3 Mapping: current → new
| Current screen/feature | New place |
|---|---|
| Menu-bar label (solar/SOC/home segments, offline, no-data) | Menu-bar label; state by symbol shape, not tint |
| Grid-origin tint on sun icon (ZendureMonitorApp:99-111) | Replaced by symbol variant + text suffix; tint dropped (colour-only) |
| Panel header: title, "updated at", stale/offline, 4 icon buttons, Update/Quit menu | Menu footer items; "Check for Updates…" in app menu; Quit standard |
| Panel Solar card: W, kWh today, PV channels, 15 min/Jour/14 j picker | Now → Solar tile (W, kWh, 15-min micro chart); PV channels in Devices; scales live only in Energy |
| Panel Battery card (gauge, charge/discharge, packs) | Now → Battery tile; packs → Devices detail |
| Panel Devices card (multi-device) | Devices |
| Panel Flows card (home/grid, direct vs stored %, grid kWh) | Now → flow + "Today" summary |
| Panel Consumption card (CT total, "via SolarFlow only", CT unreachable hints) | Now → Home tile; hints become a "Measurement" popover on the tile |
| Panel History card (14-day bars, total, peak, vs yesterday, CSV export, €/CO₂) | Energy (Week/Month); peak/vs-yesterday on Now; CSV → File → Export Data… |
| Panel warnings: partial totals, last error, local-network hint, notifications denied | Status banner on Now; permission hints in Settings → Notifications / Connection |
| Connection footer (cloud / local / fallback, auto-switch note) | Toolbar status button on Now (popover) + Devices → Connection |
| Double-click chart opens dashboard | Removed (sidebar/⌘ shortcuts) |
| Dashboard Flow card: Schéma/Sankey picker, CT footnotes | Now → one flow view (ribbons); topology diagram → Devices → Installation |
| Dashboard Production / Battery cards (voltage, autonomy, SOC range, packs) | Now tiles + Devices detail |
| Dashboard Device card (temp, Wi-Fi, AC mode, limits, serial, connection, updated) | Devices detail |
| Dashboard History card (record, collector badge, €/CO₂) | Energy summary; collector badge in Devices → Connection |
| History "Mesures": Day curves (battery, SOC, consumption, grid, forecast), day navigator, date picker, measured-day coverage | Energy → Day |
| History "Mesures": Week/Month/Year totals + anchor | Energy → Week/Month/Year |
| History "Historique" (cloud account): sign-in card, 7/30/90/365, per-device metric picker, lifetime totals, refresh, disconnect, unsupported note | Energy: source "Zendure account" (see O4); per-device metrics → Energy "By device"; sign-in/disconnect → Settings → Connection |
| HTTP debug card | Settings → Advanced |
| SunRoad scene, HUD, layer checkboxes, wall mode, hide-HUD, sidebar toggle, house pick, reload neighbourhood, ±48 h timeline, "Now" | Sun (layers menu, Full Screen, inspector toggle, toolbar buttons) |
| SunRoad sidebar: ephemerides, twilights, golden hour, theoretical output, weather, 14-day histogram, array sliders | Sun inspector (Forecast / Sun / Arrays); 14-day bars not repeated |
| Settings Appareil (source, auto-switch, Cloud key, devices, refresh, test) | Settings → Connection |
| Settings Affichage (menu-bar segments) | Settings → Menu Bar |
| Settings Affichage (panel card toggles, collapse) | Removed (cards gone) |
| Settings Affichage (theme) | Removed (HIG dark-mode) |
| Settings Soleil (location, arrays) | Settings → Installation |
| Settings Notifications | Settings → Notifications |
| Settings Contrôle (reserve, max charge, feed-in, AC mode, limits; confirmations) | Devices → "Adjust Limits…" sheet; same safeguards (§3.4) |
| Settings Réseau (Smart CT, remote host, 24/7 collector) | Settings → Connection |
| Settings Général (login item, savings €/kWh & CO₂, permissions) | General (login, updates); tariff/CO₂ → Installation; permissions → just-in-time + General status list |
| Updates (Sparkle), Quit | App menu; Sparkle controller started at launch + "Check automatically" toggle |
| Widget small/medium/large | Redesigned families (§3.7) |
| Notifications (low battery, full, grid draw, record, unreachable, no production) | §3.8 |

---

## 3. Screens

Shared rules: 20 pt content margin, 16 pt card padding, 12 pt gutters; macOS body 13 pt (HIG typography: macOS default 13, minimum 10). Cards use opaque secondary grouped background (standard material only where content scrolls under). Bottom 40 pt of windows holds nothing critical (HIG layout/windows). Numbers use `.monospacedDigit()`; units thin-space separated and localised (`Measurement`/`FormatStyle`).

### 3.1 Now (overview)
Reference: Weather (cards, one hero), Home Energy (flows), Activity (rings).
```
┌ Sidebar ┬────────────────────────────────────────────────────────────────┐
│Monitor  │ Now                         [● Local · 14:32:07 ▾]   [share]    │
│ ▸ Now   ├────────────────────────────────────────────────────────────────┤
│  Energy │ ⚠ banner (only if needed): "SolarFlow 2 isn't responding.       │
│  Sun    │   Totals are partial.   [Retry] [Connection Settings…]"         │
│Install. │ ┌ Flow ───────────────────────────────────────────────────────┐ │
│  Devices│ │ Solar 842 W ▬▬▬▬▬▬▬▬▶ Home 540 W                              │ │
│         │ │              ▬▬▶ Battery +310 W (charging)                  │ │
│         │ │ Grid import 0 W   · measured by Smart CT / not measured      │ │
│         │ └──────────────────────────────────────────────────────────────┘ │
│         │ ┌Solar─────┐┌Battery───┐┌Home──────┐┌Grid──────┐                 │
│         │ │ 842 W    ││ (ring)76%││ 540 W    ││ 0 W      │                 │
│         │ │ 6.4 kWh  ││ Charging ││ 62% solar││ ↓0.8 kWh │                 │
│         │ │ ~~~~spark││ full ~2h ││ ~~~~~~~~ ││ ↑0.0 kWh │                 │
│         │ └──────────┘└──────────┘└──────────┘└──────────┘                 │
│         │ ┌ Today ──────────────────────────────────────────────────────┐ │
│         │ │ stacked day chart (solar, home, battery±, grid) + forecast  │ │
│         │ │ dashed, "now" rule, SOC strip below (fixed 0–100 %)         │ │
│         │ └──────────────────────────────────────────────────────────────┘ │
│         │ ┌ Autonomy ◎ ┐ ┌ Self-consumption ◎ ┐ Peak 2.1 kW · +12 % vs yest.│
│         │   Savings ≈ 1.92 € · 3.1 kg CO₂ avoided                          │
└─────────┴────────────────────────────────────────────────────────────────┘
```
- **Flow**: single proportional-ribbon view (the existing Sankey reading, which README 2.2 justifies: width = watts). Residual drawn as explicit grey "Losses & conversion" ribbon; unmeasured grid→home as fixed hatched band with label "not measured" (keep both honesty rules). Schematic topology moves to Devices. Ribbon direction: moving dashes + arrowheads; label on each ribbon (value + name) so colour is never the only key.
- **Tiles** (Weather-card scale): label (subheadline, secondary), value (`.title` rounded, semibold), caption, micro-chart (height 32). Battery tile ring uses fixed 0–100 (HIG charts: *"people expect a chart that shows a battery's current charge to have a minimum value of 0%... and a maximum of 100%"*), a tick at the configured reserve, centre text SOC, caption "Charging 310 W · full in about 2 h" (uses remainOut/charge ETA when known).
- **Today chart**: one chart, series toggled by legend buttons (HIG charts: keep simple, details on demand); hover/scrub rule with callout; summary line above: "Solar covered 62 % of today's consumption so far."
- **Rings** (Activity): Autonomy = share of home consumption not drawn from grid; Self-consumption = share of solar used on site (direct + stored; reuse `EnergyMath.storedShare`). Percent in the centre and numeric text beside; no streaks, no nagging.
- States:
  - Loading (first connect): skeleton tiles with `ProgressView` + "Connecting to SolarFlow…"; no empty numbers.
  - Offline/stale: values dimmed (not removed), tiles show "14:32 · 3 min ago", banner with Retry; menu-bar label uses `exclamationmark.triangle` + "Offline".
  - Partial (one of N devices down): banner + "partial" badge on affected totals.
  - No data ever: empty state with "Find My SolarFlow" (Bonjour) / "Enter address…".
  - Local-network denied: inline hint with "Open Privacy Settings" and "Retry" (existing LocalNetworkHint copy, shortened).
  - CT unreachable in cloud mode: Home/Grid tile footnote glyph with popover (replaces the long footnotes).
- Toolbar: status pill (glass, system toolbar) opens popover: mode (Local / Local fallback / Cloud / Cloud — auto-switched), host, last success, "Retry now". Fixes the cloud-mode "Connexion" bug by deriving from `connectionMode`.
- Keyboard: ⌘1 Now, ⌘R Refresh Now, ⌘E (not used), Space on a tile opens its detail. Tiles are buttons: Solar → Energy (Day, solar focused), Battery → Devices, Home/Grid → Energy.
- VoiceOver: each tile one element: "Battery, 76 percent, charging at 310 watts, full in about 2 hours". Flow exposes an accessibility container: one element per ribbon ("Solar to home, 540 watts"). "Show as table" disclosure under the flow for non-visual and precise reading.

### 3.2 Energy (history)
Reference: Health/Fitness trends (D/W/M/Y), Battery settings (24 h / 10 days usage), Stocks (scrub + summary).
```
Toolbar: Energy      [ Day | Week | Month | Year ]   [‹ Today ›] [📅]  [Export…]
┌ Summary ───────────────────────────────────────────────────────────────┐
│ Tuesday 2 December · Solar 6.4 kWh · Home 9.1 kWh · Grid in 2.7 kWh    │
│ "62 % of your consumption was covered by solar and battery."           │
└────────────────────────────────────────────────────────────────────────┘
Day:   Power chart (solar area, home line, grid area; forecast dashed)
       Battery chart (charge bars ↑, discharge bars ↓ hatched; zero line)
       SOC chart (line, fixed 0–100 %, reserve rule)   — x axes aligned
W/M/Y: Stacked bars of kWh per day/week/month (Solar direct, Solar→battery,
       Grid import, Battery→home) + average rule; coverage dots under bars
Table: Totals (Solar, Home, Battery in/out, Grid in/out, days measured n/N)
Footer: Source: "This Mac + 24/7 collector" · "Gaps = Mac asleep" (⚠ days <90 %)
```
- One date navigator for all scales (‹ › ⌘[ ⌘], Today ⇧⌘T, calendar popover as today). Selection scrubs with arrow keys (focusable chart, `chartXSelection`); the same selected value appears in text for VoiceOver.
- Common axis conventions across all charts (HIG charting-data: *"Prefer consistency across multiple charts"*): same colours, same value formatting, tick sequences 0/5/10 kW, SOC fixed range, kWh bars baseline zero.
- Data coverage: days with <90 % measured get a hollow marker plus tooltip (replaces the `.help` at PeriodTotalsView:80).
- Zendure-account source (merged, O4): a "Source" menu in the toolbar: *Measured (default)* / *Zendure account*. Account mode shows daily kWh per device with metric picker, 7/30/90/365 via Week/Month/Year scale + "All" for lifetime; sign-in sheet if not configured ("Sign in to Zendure…" with SecureField, Keychain only; explains what it is for).
- Empty: "No measurements for this day. Curves fill in while the app or the 24/7 collector is running." + Show nearest measured day. Loading: "Fetching history… 12 of 30" determinate `ProgressView`. Error: inline banner, charts keep last cached data.
- Menu: File → Export Data… (⇧⌘E, CSV of the selected scale) — replaces panel export button. View → Day/Week/Month/Year ⌥⌘1–4. Go → Previous/Next Period ⌘[ ⌘], Today ⇧⌘T.
- Accessibility: each `Chart` gets `.accessibilityLabel`, a summary string, and `AXChartDescriptorRepresentable` (audio graph) with axis titles/units; multi-series legend items are toggle buttons with state.

### 3.3 Sun (forecast & SunRoad)
Reference: Weather hourly strip + Maps 3D; SunRoad stays the hero.
```
Toolbar: Sun   [Layers ▾] [📍 Set My House] [⏮ Now]            [inspector ⌥⌘I]
┌ 3D scene (full-bleed, extends under toolbar) ───────────┬ Inspector ─────┐
│  glass chips (clear Liquid Glass): ☀ 842 W  ⌂ 540 W     │ Forecast        │
│   🔋 76 %  ☁ 40 %   Sun 38° · Az 195°                   │  hourly strip   │
│                                                         │  (expected vs   │
│ ┌ timeline (glass) ◀ −48 h ──●── +48 h ▶  [Now] ┐       │  actual bars)   │
└─────────────────────────────────────────────────────────┤ Sun             │
                                                           │  rise/set,     │
                                                           │  golden hour,  │
                                                           │  twilights     │
                                                           │ Arrays          │
                                                           │  per-array az/  │
                                                           │  tilt sliders   │
                                                           │ Weather         │
```
- Glass only in the controls layer: toolbar, timeline bar, value chips over the scene (HIG materials: clear Liquid Glass over rich backgrounds; add a subtle dimming layer behind chips if contrast <4.5:1). Inspector uses standard system inspector (`.inspector`), not a custom 332 pt sidebar. Six layer checkboxes become a **Layers menu** (checkmarks). "Wall mode" = standard Full Screen (⌃⌘F) with toolbar auto-hide; the 0.4-opacity eye button disappears.
- Forecast hourly strip (Weather analogue): expected clear-sky curve (yellow dashed), cloud-adjusted forecast (solid), actual production (bars) — same colours as Energy. 14-day bars not repeated here (live in Energy → Week).
- House picking: a toolbar toggle "Set My House" puts the cursor in pick mode with a sentence in a transient glass hint ("Click your roof to set the centre."). "Reload neighbourhood" in Layers menu.
- Alternate "Sky" mode (segmented 3D | Sky): resurrect the sky dome/compass from the dead SkyDomeView (keep PanelGlyph/ArrayPalette/Cardinal) only if the owner wants it (O7); otherwise delete the dead code.
- Not configured: empty state "Set your location to see the sun's path" with a button "Use Current Location" (permission requested here, just in time) and manual entry; array hint corrected to point to Settings → Installation.
- Loading neighbourhood: scene renders with a plain ground; chip "Loading map data…"; failure: chip "Map data unavailable — Retry".
- Keyboard: ← → move timeline 15 min, ⌥← ⌥→ 1 h, ⌘⌥0 back to Now, arrays editable via keyboard sliders. VoiceOver: scene is one element with description ("Sun at 38° elevation, 195° azimuth, production 842 watts"); timeline slider has value text "Today 14:30".
- Reduce Motion: no auto-play; sun changes cross-fade; energy beads become static dashes; camera moves snap.

### 3.4 Devices
Reference: System Settings → Battery; Home app accessory detail.
```
Devices
┌ Installation (topology, static diagram with live W labels) ─────────────┐
│ Panels ─▶ SolarFlow ─▶ Home        Grid ─(Smart CT)─ Home                │
└──────────────────────────────────────────────────────────────────────────┘
┌ SolarFlow 2400 Pro · Garage        ● Online · Local ┐ [Adjust Limits…]
│ Battery 76 %  (packs: 78 % 24 °C · 74 % 23 °C)  Voltage 52.1 V           │
│ Solar 842 W (PV1 420 · PV2 422)   Output 540 W   Grid in 0 W            │
│ AC mode: Output   Limits: charge 1200 W · output 800 W · reserve 20 %    │
│ Temp 31 °C · Wi-Fi −58 dBm (Good) · SN … · Updated 14:32:07              │
└──────────────────────────────────────────────────────────────────────────┘
┌ Smart CT · 3 phases A 0 · B 0 · C 210 W    ● Reachable (LAN only) ┐
┌ Connection · Local primary · Fallback host · 24/7 collector ✓ ┐
```
- Sidebar children appear for each device when >1; selecting scopes the view. Status is glyph + text ("Offline" with `wifi.slash`), never dot colour alone. Temperature/Wi-Fi read as text + level glyph (`thermometer.medium`, `wifi` with variable value).
- **Adjust Limits… (sheet)** replaces Settings → Contrôle, same safeguards preserved and made clearer:
  - Target device picker (single device or All); current values shown beside each control.
  - Staged changes: nothing is written until "Apply"; Apply summary lists each change.
  - Alerts kept: output limit 0 W; reserve above current SOC ("This would charge from the grid at up to ≈2.4 kW per unit"); enabling surplus feed-in. Default button = Cancel for these; destructive-style emphasis, concrete consequence text.
  - Never reachable from widgets or notification actions.
- Error: writes that fail show inline error in the sheet (HIG alerts, not notifications), no silent retry.
- Empty: "No SolarFlow yet. [Find on Network] [Add by Address…]".

### 3.5 Settings (window, ⌘,)
Toolbar-style panes, non-customisable toolbar, title follows pane (HIG settings). Window width ~560, height per pane. Six panes (down from 7):
1. **General** — Open at login; Check for updates automatically (starts the Sparkle controller at launch) + Check Now; Show in Dock/menu bar options (O1); permission status list (Local network, Location, Notifications) each with "Open System Settings".
2. **Menu Bar** — Show in menu bar (checkbox); content: Solar / Battery / Home (checkboxes) with live preview of the label.
3. **Connection** — Source (Local / Cloud), Auto-switch; devices list (with Find on Network); refresh interval; Smart CT; remote/fallback host; 24/7 collector address; Zendure Cloud key; Zendure account (history sign-in/out); "Test Connection". Sub-sections via `Form` `.grouped`.
4. **Installation** — Location (Use Current Location / address), panel arrays (name, Wc, azimuth, tilt), electricity price €/kWh, CO₂ g/kWh.
5. **Notifications** — Low battery (threshold), Battery full, Grid draw while solar produces, Production record, Device unreachable (delay), No production at midday; "Notifications are off — Open System Settings" row.
6. **Advanced** — HTTP debug log, Reset cached history, Export diagnostics.
Removed: Theme, panel-card toggles, Control pane.

### 3.6 Menu bar extra
See §2.1. Rules: template symbol only; segments as plain text (`⌂ 540 W` replaced by `house.fill` image inline for VoiceOver label). Symbol states: `sun.max.fill` (producing), `sun.min` (night/zero), `exclamationmark.triangle.fill` + "Offline", `sun.max.trianglebadge.exclamationmark` (no data), and a badge-style variant when the house draws >50 W from grid (e.g. `bolt.horizontal.fill` suffix glyph). Accessibility label on the label view: "Zendure Monitor: solar 842 watts, battery 76 percent". Hidden extra must never block access: Dock/main window cover it.

### 3.7 Widgets
HIG widgets: glanceable, margins 16 pt, text >=11 pt, support tinted/accented rendering.
- **Small**: SOC ring (fixed 0–100) + solar W + "Updated 14:32" (relative text when stale >15 min, dimmed). One idea only.
- **Medium**: three value columns (Solar, Home, Battery) with the same glyphs as the app + today's mini area chart (solar vs home). Not a stretched small.
- **Large**: today's chart (solar/home/battery SOC) on top, last 14 days bars below, today's kWh, savings line. (Do not repeat 14-day bars in-app; the widget is the only place besides Energy.)
- Common: system `containerBackground` (not `.clear`); mark primary numbers `widgetAccentable`; icons/hatch patterns remain legible in monochrome tinted mode; `widgetURL` deep-links (small → Now, medium → Now, large → Energy). No buttons that write to the battery. Stale/no-app states: "Open Zendure Monitor" with the app glyph.

### 3.8 Notifications
HIG notifications: concise, no duplicate notifications, actions that don't merely open the app, errors via alerts not notifications.
| Event | Interruption | Title / body (sentence case) | Rules |
|---|---|---|---|
| Battery low | active | "Battery low" / "SolarFlow 1 is at 14 %." | one per device per crossing; remove when recharged above threshold+5 |
| Battery full | passive | "Battery full" | once per day |
| Grid draw while solar produces | passive | "Drawing from the grid" / "The house is importing 420 W while solar produces 600 W." | rate-limited (1 per hour) |
| Production record | passive | "New production record" / "6.9 kWh today." | once |
| Device unreachable | active | "SolarFlow 2 not responding" / "Last data 14:02." | single, replaced with "Back online" then removed |
| No production at midday | passive | "No solar production" | once per day |
Use `threadIdentifier` per device and a stable request identifier so updates replace. Single action only where useful: "Open Now" is omitted (tapping opens). No control actions (2.4 kW grid-charge risk). While the app is frontmost, show an in-window banner instead.

### 3.9 Menu commands and shortcuts (summary)
App: About, Check for Updates…, Settings… ⌘,. File: Export Data… ⇧⌘E. View: Show/Hide Sidebar ⌃⌘S, Day/Week/Month/Year ⌥⌘1–4, Layers (Sun), Enter Full Screen ⌃⌘F. Go: Now ⌘1, Energy ⌘2, Sun ⌘3, Devices ⌘4, Previous/Next Period ⌘[ ⌘], Today ⇧⌘T, Refresh Now ⌘R, Back to Now (Sun) ⌘⌥0. Window: standard + "Zendure Monitor" ⌘0. Help: guide. All respect system shortcuts (HIG keyboards).

---

## 4. Visual system

### 4.1 Energy colour roles (single source of truth: asset-catalog colour sets, 4 variants each)
Values are starting points to be contrast-checked (>=4.5:1 text, >=3:1 for marks, per HIG color/dark-mode); define once in `EnergyPalette` and delete all per-view constants.
| Role | Light | Dark | Increased contrast L / D | Glyph | Mark pattern |
|---|---|---|---|---|---|
| Solar | #C27A00 | #FFC83D | #8A5300 / #FFDC70 | `sun.max.fill` | filled area + top line |
| Home | #2F5BEA | #7C9CFF | #1F3FB0 / #A9BDFF | `house.fill` | solid line, stepped |
| Battery | #1E8E3E | #4CD07A | #146B2D / #7BE59E | `battery.100percent` (`.bolt` when charging) | direction by position: charge bars above zero (solid), discharge below (hatched) |
| Grid | #D9531E | #FF8A4C | #A53A10 / #FFB080 | `bolt.horizontal.fill` | import: hatched area above zero; export: outlined, below zero |
| Forecast / expected | solar hue at 45 % | same | same | `cloud.sun` | dashed line |
| Neutral/loss | secondary label | | | | dotted grey |
Rules:
1. One hue per physical source; **direction is never a hue** (fixes discharge vs grid vs charge conflicts). Charge/discharge and import/export are encoded by sign (above/below zero), arrow glyph (`arrow.up`/`arrow.down`) and text.
2. Never colour alone: every series has a distinct mark pattern (above), direct labels or a toggle legend, and numbers in text.
3. System green/orange/red are reserved for *status* glyphs (online, warning, error) and always accompanied by a symbol and text; energy colours are custom assets, so status and energy never collide.
4. SOC: one threshold set app-wide (low <=15 %, warning <40 %), shown as ring + tick marks + text, not fill colour only.
5. Sidebar icons use the system accent colour (HIG sidebars). Accent stays user-controlled; no brand tint on controls.
6. Increased Contrast and Reduce Transparency variants tested; hatch patterns remain.

### 4.2 Typography
System font only (SF), text styles throughout (HIG typography: *"Consider using the built-in text styles"*; avoid light weights). Mapping (macOS sizes): hero value `.largeTitle` (26) rounded/semibold; tile value `.title` (22) rounded semibold monospacedDigit; section heading `.headline`; labels `.subheadline` secondary; captions `.caption` (10 pt minimum, never smaller; widgets >=11 pt); numerals `.monospacedDigit()`. Remove all 17 `.font(.system(size:))`. Dynamic Type/Bold Text respected; layouts tested at accessibility sizes (tiles reflow 4→2→1 columns).

### 4.3 Spacing and shape
4-pt grid: 4 / 8 / 12 / 16 / 24 / 32. Card padding 16, gutter 12, section gap 24, window margin 20. Card radius 16 continuous, nested elements radius 8 (concentric with 8 pt inset). Min target 24 pt; 12 pt between bezelled controls (HIG accessibility). Fixed chart heights replaced by 3 standard sizes: micro 32, standard 180, hero 280.

### 4.4 SF Symbols
Hierarchical rendering for tile glyphs (palette only for energy glyph + status badge); variable-colour symbols for Wi-Fi level and battery. Chosen (verify names in the SF Symbols app): `sun.max.fill`, `sun.min`, `house.fill`, `battery.100percent`/`.75percent`/`.25percent`/`.bolt`, `bolt.horizontal.fill`, `arrow.up`/`arrow.down`, `wifi`/`wifi.slash`, `thermometer.medium`, `externaldrive`, `icloud`, `network`, `exclamationmark.triangle.fill`, `chart.bar.xaxis`, `sun.horizon.fill`, `gauge.with.needle`, `cloud.sun`. Every symbol that carries meaning gets an accessibility label.

### 4.5 Materials and Liquid Glass
- Built with the macOS 27 SDK: toolbars, sidebar, inspector, controls, sheets get glass automatically — do not re-implement.
- Content layer (cards, charts, tables): standard opaque grouped backgrounds or standard materials; **no glass in content** (HIG: *"Don't use Liquid Glass in the content layer"*).
- Custom glass only in the Sun scene's floating controls (value chips, timeline) as *clear* glass, sparingly, with a dimming layer when needed; group chips in a `GlassEffectContainer` equivalent so they merge.
- Let charts/scene extend beneath toolbar and sidebar (background extension) rather than adding bars.
- With minimum macOS 14, gate glass-specific APIs with `#available(macOS 26, *)`; older systems get regular materials (O3).

### 4.6 Motion
Motion marks live change only (HIG motion: *"Add motion purposefully"*, *"Make motion optional"*).
- Number changes: `.contentTransition(.numericText())` at most once per second; updates every 5 s do not re-animate charts unless the value changed by more than 2 %.
- Flow ribbons: width eases 0.35 s; animated dashes show direction.
- Ring fill: 0.5 s ease on load only.
- Navigation uses system transitions.
- **Reduce Motion** (`accessibilityReduceMotion`): numeric transitions off; dashes become static arrowheads; width/ring changes cross-fade; Sun scene beads static, no auto-play, camera snaps; symbol effects disabled. Pause all animation when the window is occluded/not visible (energy and battery).

### 4.7 Voice
Sentence case, active verbs, one register everywhere: French uses the formal "vous" or, better, neutral noun/infinitive labels ("Smart CT non configuré", "Définir ma maison"); never mix tu and vous. No app name in titles. Errors short, close to the problem, no blame. Complete the String Catalog (~100 missing strings) as part of the migration, with plural variations for devices/days.

---

## 5. Desirability ideas (Apple-feeling, not gimmicky)
| # | Idea | Why it feels Apple | Cost |
|---|---|---|---|
| 1 | **Signature: the live ribbon** — one proportional flow hero with direct labels and an explicit "losses" ribbon | Honest data design (already in the product), Weather-level legibility | M (re-skin existing Sankey; remove schematic) |
| 2 | **Daylight band** on Now: 24 h strip shaded by sun elevation, now marker, expected vs actual production | Weather's hourly strip; ties Sun to Now | S–M |
| 3 | **Rings** (Autonomy, Self-consumption) | Activity | S (computed from existing `EnergyMath`) |
| 4 | **Replay today**: drag the Now flow backward through today's 5-min curves | Time Machine/ Health scrub | M–L (needs per-slot flow reconstruction) |
| 5 | **App icon** via Icon Composer: deep blue-green glass background, amber sun disc layer partially filled like a battery level, clean edges, translucent layers | HIG app-icons layered Liquid Glass | S–M (design asset, no code) |
| 6 | **Menu-bar glyph with state**: battery-level variable symbol or sun with variable rays reflecting production % | Battery menu extra | S |
| 7 | **Golden-hour accent**: Sun inspector header and Today chart tint shift subtly with sun elevation (disabled under Reduce Transparency) | Weather backgrounds | S |
| 8 | **Share today's summary** image (ImageRenderer of Today card) | Fitness share cards | S |
| 9 | **App Intents / Shortcuts / Spotlight**: "Battery level", "Today's solar" | Native integration | M |
| 10 | **Control Center / desktop widget variants** (macOS 26 controls: SOC) | System-level presence | M |
| 11 | Trackpad haptic when scrubbing snaps to hour/day boundaries | Subtle tactility | S |
Deliberately omitted: confetti/streaks, sounds, animated Dock icon, Dock badge for energy values (HIG: badges only for unread notifications).

---

## 6. Decisions only the owner can make
| ID | Decision | Options | Trade-offs / recommendation |
|---|---|---|---|
| O1 | Dock presence | (a) Regular app + Dock icon, optional menu-bar extra (recommended); (b) keep LSUIElement and no Dock; (c) regular app with "Hide Dock icon" setting (needs relaunch) | (a) HIG-aligned, always reachable, Dock menu; (b) minimal but unreachable if macOS hides the extra and forces the `WindowPolicy` hack; (c) most flexible, more code and a relaunch step |
| O2 | Menu-bar surface | (a) Native menu (recommended, HIG default); (b) slim glance panel (4 numbers + SOC ring + 3 buttons) invoking the "too complex for a menu" exception; (c) keep current 6-card panel | (a) fastest, accessible, no custom UI, loses sparkline; (b) keeps the glance Vincent likes but must stay minimal; (c) not recommended, duplicates Now |
| O3 | Minimum macOS | 14 with `#available` gating; 15; **26 (recommended)** | 26 removes availability branches and the pre-glass look, simplifies code and testing; 14 keeps older Macs but doubles visual QA (two looks) |
| O4 | Merge the two histories | (a) One Energy screen with a Source menu (recommended); (b) keep "Measured" and "Zendure account" as separate sidebar items; (c) drop the account history | (a) one mental model, per-device lifetime kept; account sign-in remains optional. (c) removes password storage but loses lifetime/per-device data and periods the collector doesn't cover |
| O5 | Keep a theme setting | Remove (HIG dark-mode, recommended) or keep as hidden Advanced toggle | Removing is consistent with the system; keeping serves screenshot/demo use |
| O6 | Flow reading | Ribbons only (recommended); keep Schematic as a toggle; schematic only in Devices | Toggle doubles QA and states; topology is still available in Devices |
| O7 | Sky dome/compass | Delete dead code (keep PanelGlyph/ArrayPalette/Cardinal); or revive as "Sky" mode in Sun | Revive costs M and adds a second Sun view; deletion shrinks code ~600 lines |
| O8 | Battery control placement | Devices sheet (recommended) vs keep in Settings | Task-specific and risky (grid charge ≈2.4 kW) → belongs with the device and its confirmations; never exposed through widgets/notifications/intents |
| O9 | Onboarding | None beyond just-in-time permissions + first-run "Find my SolarFlow" (recommended); or a 3-step welcome | HIG onboarding favours deferring setup; welcome adds polish at S–M cost |
| O10 | Panel customisation | Remove card toggles/collapse (recommended) vs keep customisable Now tiles (reorder/hide) | Removal ends tap-only controls; reorder needs a proper edit mode (M) |
| O11 | Scope of rings/savings | Show € and CO₂ in Now (needs tariff configured) or only in Energy | Prevents misleading numbers when tariff is the default |

### Technical must-fix list carried into implementation (not optional)
1. Start Sparkle `SPUStandardUpdaterController` at launch; add the "check automatically" toggle.
2. Complete the String Catalog (~100 strings); fix the tu/vous mix and stale "SunRoad → réglages" pointer.
3. Replace per-view colour constants with `EnergyPalette`; unify SOC thresholds.
4. Add accessibility labels/values/chart descriptors, keyboard-operable controls, Reduce Motion handling.
5. Fix cloud-mode "Connexion" row to derive from `connectionMode`.
6. Remove `WindowPolicy`, add `.commands`, Dock menu, Window menu.
7. Delete the dead SkyDomeView body (O7) and the 4 duplicate 14-day charts.
