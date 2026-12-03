# Zendure Monitor 3 — redesign proposal (synthesis)

Sources: the feature inventory (every feature, file:line; reproduced in the session, not on disk), `design-direction.md` (HIG-grounded UI, ~40-row mapping table), `architecture.md` (target architecture, 7-phase migration). This document arbitrates between them and lists what only the owner can decide.

## 1. Ambition in one paragraph

A Mac app that feels like it ships with macOS: one main window with a sidebar, a native menu-bar menu, a real Settings window, widgets that open the right place, every chart readable by VoiceOver, one colour vocabulary for energy across every screen, no duplicate screens, and an engine that does no disk work while you look at it. Every current feature survives; several are merged (five 14-day bar charts become one Energy screen; two histories become one Energy screen with a Source menu).

## 2. Defects to fix now, independent of the redesign (release 2.5.x)

These are bugs, not taste. They ship before any redesign work. **F1 ships alone, first, as 2.5.1**: until it is installed, no user auto-checks for updates, so every later release depends on it. Release notes, README and site ask users to check manually once.

| # | Defect | Evidence | Fix |
|---|---|---|---|
| F1 | Sparkle automatic checks never start until the user clicks "Check for updates" | `Updater.swift:7-11` lazy `static let`, only caller `MenuView.swift:340` | Touch the controller at launch (app delegate adaptor) |
| F2 | ~100 UI strings missing from the String Catalog (English users see French) | inventory §5.8 | Add entries; turn on "Use Compiler to Extract Swift Strings" check in CI |
| F3 | Dashboard "Connexion" row says "réseau local" in cloud mode | `DashboardView.swift:238-240` | Derive from `connectionMode` |
| F4 | Forecast card sends users to "SunRoad → réglages"; settings are in Settings → Soleil | `DayCurvesView.swift:262,265` | Fix copy |
| F5 | "tu" in three strings, "vous" elsewhere | `HistoryView:185`, `SunRoadView:179,351` | "vous" everywhere |
| F6 | Notification denial only detected when the low-battery alert is on | `Monitor.swift:385-395` | Check any enabled alert |
| F7 | History views do disk work in `body`: a full `UserDefaults.dictionaryRepresentation()` scan for measured days and per-day lookups, re-run on every poll through 49 `@Published` properties | `DayCurvesView:100` → `Monitor:1129-1134` | Load in `.task(id:)` into `@State` |
| F8 | Menu-bar tinted image has `accessibilityDescription: nil` | `ZendureMonitorApp.swift:108` | Spoken label with values and grid state |
| F9 | README says "strictly read-only" and describes the removed Sun window | inventory §5.9 | Rewrite |

## 3. Target experience

### 3.1 Entry points
- **Main window** "Zendure Monitor" (`NavigationSplitView`), restored on launch, sidebar: **Now · Energy · Sun** (Monitor) and **Devices** (Installation; one child per device when >1).
- **Menu-bar extra**: kept, on by default, can be hidden. Label as today (solar W, SOC %, home W, chosen in Settings). Content: see decision O2.
- **Dock**: see decision O1. Under O1(a) `WindowPolicy` disappears; under O1(b) it must stay, because an accessory app has no menu bar, Cmd-Tab entry or visible commands.
- **Launch at login** must stay silent: no main window popping up (`defaultLaunchBehavior(.suppressed)` on macOS 15, or detect the login-item launch on 14). Quitting from the Dock stops data collection: say so in Settings → General and in Help.
- **Settings** (⌘,), six panes: General, Menu Bar, Connection, Installation, Notifications, Advanced.
- **Widgets** small/medium/large with `widgetURL` deep links (needs a URL scheme in Info.plist + `onOpenURL` routing); **notifications** with thread ids; clicking opens the relevant section; no action buttons, and never battery control.
- **Help**: the existing `docs/guide` as an Apple Help Book in the Help menu; a short "What's New" sheet after a Sparkle update.
- **Menus and shortcuts**: ⌘1–⌘4 sections, ⌘R refresh, ⌘[ ⌘] previous/next period, ⇧⌘T today, ⇧⌘E export CSV, ⌃⌘F full screen for Sun (replaces "wall mode").

### 3.2 Screens (detail in design-direction §3)
- **Now** — hero: proportional-ribbon flow (today's Sankey, keeping the "losses" and hatched "not measured" honesty rules); four tiles Solar / Battery (ring, fixed 0–100 %, reserve tick) / Home / Grid; a Today chart (power + dashed forecast + now rule, SOC strip); Autonomy and Self-consumption rings; savings € and CO₂ in one line. Status pill in the toolbar (mode, host, last success, Retry) replaces the footer and fixes F3 by construction.
- **Energy** — one screen for Day / Week / Month / Year with one date navigator and the calendar popover. Day = today's Mesures curves (battery charge ↑ / discharge ↓, SOC, consumption, grid, forecast overlay). W/M/Y = today's period totals. A **Source** menu: *Measured* (app + 24/7 collector) / *Zendure account* (cloud history 7/30/90/365, per-device metrics, lifetime totals). Coverage shown as hollow markers for partial days. Table alternative under every chart.
- **Sun** — SunRoad full-bleed; Liquid Glass only on the floating value chips and the timeline; system `.inspector` with Forecast / Sun (ephemerides, twilights, golden hour, weather) / Arrays (live azimuth-tilt sliders); six layer checkboxes become a Layers menu; "Set My House" toolbar toggle.
- **Devices** — static installation topology (today's schematic flow view), per-device cards (packs, PV inputs, temperature, Wi-Fi, AC mode, limits, serial, firmware), Smart CT card (with "Detect on Network"), Connection card (collector badge lives here). **Adjust Limits…** sheet replaces Settings → Contrôle. Safety semantics are a hard requirement, not a styling choice (risk: grid charging at ≈2.4 kW per unit, and legal feed-in):
  - One Apply per property, exactly as today (`SettingsView.swift:760-806`) — no multi-change staging in 3.0. Each Apply shows its own confirmation when triggered: reserve above current SOC (grid charging), feed-in enabled (grid-operator agreement), output 0 W.
  - Keep: device target (one / all), sequential writes with "Failed after n/N" per device, the 2 s anti-double-send guard, and the cloud-mode read-only state (sheet shows current values, controls disabled, explanation).
  - New: a dated log of every write (who/what/when, from → to) with "Restore Previous Values" (each restore goes through the same confirmations).

### 3.3 Visual system
- One `Theme` (single source of truth, used by app, widget and SceneKit): solar amber, home blue, battery green, grid orange — light/dark/increased-contrast variants, contrast-checked to 4.5:1 for text.
- **Direction is never a hue**: charge/discharge and import/export are sign + arrow + solid/hatched + text. Reserved system green/orange/red for status only. One SOC threshold rule everywhere (today: 15/40 panel, 15 dashboard, ≤15 widget).
- Menu-bar glyph: **template** sun symbol (so the system recolours it for light/dark/transparent menu bars and the selected state, HIG the-menu-bar) with the green/orange state carried by a **coloured badge** whose **shape** also differs (bolt when drawing from the grid). Needs a custom SF Symbol or two composited images. Shown only when a Smart CT is reachable, as today.
- Text styles only (no `.system(size:)`), 4-pt spacing scale, SF Symbols with variable values for Wi-Fi/temperature.
- Every animation has a Reduce Motion fallback and pauses when the window is hidden.

### 3.4 Engine (detail in architecture §2, §4)
- Split the 1221-line `Monitor` into: device sources (actors), an `EnergyStore` actor with file persistence (moves the per-day time series out of UserDefaults, non-destructive import), alert/notification services, and small `@Observable` view models. No I/O in `body`; per-property observation instead of 40 `@Published` fan-out.
- Swift 6 strict concurrency; `os.Logger` + signposts; "Copy diagnostics".
- App Intents (read + navigation: "Solar now", "Battery level", "Open Energy for date") and Shortcuts; write intents only in local mode with confirmation, later.
- Measured budgets: idle CPU < 0.3 %, 0 disk reads per poll, ≤ 1 disk write/min, 0 animation frames when hidden, accessibility audit clean in UI tests, snapshot tests for every state.

## 4. Where the helpers disagreed, and my arbitration

| Topic | Design | Architecture | Arbitration |
|---|---|---|---|
| Minimum macOS | 26 | stay 14, decide 15 at phase 5 | Owner decision O3. Standard controls already get Liquid Glass with SDK 27; only explicit `glassEffect` needs gates. 15 unlocks silent login launch, window restoration control and Spotlight entities, but keeps two looks to QA (pre-glass 15, glass 26+). 26 gives one look, Control Center controls, no availability branches. Older users keep 2.5.x via Sparkle `minimumSystemVersion`. |
| Menu-bar icon tint (green self-supplied / orange grid) | drop it (colour-only) | — | **Decided by the owner (2026-12-02): keep the tint** (requested in v2.3.2) and it is glanceable) **and** add a shape cue (e.g. a `bolt` badge when drawing from the grid) plus the spoken label — this satisfies "never rely on colour alone" without removing a requested feature. |
| Order of work | UI first | engine phases 0–2 first | F1 alone first; then safety net + F2–F9 and the store (no I/O in body): prerequisites for a smooth UI. Actors/Swift 6 in sources after the UI lands. |
| Menu-bar extra | native menu | — | Open (O2). Apple's own extras (Battery, Wi-Fi, Sound, Control Center) are menu-styled panels with live content; a SwiftUI `.menu` cannot host charts and may not refresh while open. Prototype first. |

## 5. Decisions for the owner

- **O1 Dock**: (a) regular Dock app + optional menu-bar extra (recommended: Apple apps live in the Dock; the main window is now the centre); (b) menu-bar-only with an option to show in Dock; (c) as today (flip on window open) — not recommended.
- **O2 Menu-bar content**: (a) native menu with values and "Open…" items (HIG default) — loses the in-menu 15 min / Day / 14 d chart picker, the CSV button, the inline "Allow…" notifications and local-network Retry hints (all move to the main window); values may not refresh while the menu is open; (b) a glance panel styled exactly like a system menu (menu width, rows, a mini flow, no cards), like Apple's Battery or Wi-Fi extras (recommended, after a prototype).
- **O3 Minimum macOS**: 14 / 15 / 26 (recommended for a personal reference app: one look, Control Center controls; 15 if other users on Sequoia matter).
- **O4 Histories**: merge into Energy with a Source menu (recommended) or keep a separate "Zendure account" section.
- **O5 Theme setting** (Auto/Dark/Light): remove (HIG: respect the system choice; recommended) or keep.
- **O6 Flow view**: ribbon on Now + schematic topology on Devices (recommended) or keep the Schéma/Sankey picker.
- **O7 Sky dome** (dead `SkyDomeView`): delete (recommended) or revive as a "Sky" mode in Sun.
- **O8 Battery control**: Devices → Adjust Limits… sheet (recommended) or keep a Settings pane.
- **O9 Onboarding**: short first-run (find SolarFlow, location, optional CT/collector) — yes/no.
- **O10 App icon**: new layered Icon Composer icon — yes/no.
- **O11 Panel customisation**: today's five card toggles and collapsible cards (`SettingsView.swift:378-399`, `MenuView.swift:13-17`) — drop (cards disappear) or keep equivalents (choose tiles on Now, menu-bar panel rows).
- **O12 Savings € / CO₂**: on Now (one line) or only in Energy.
- **O13 Local retention**: today curves 15 days, daily solar 90 days (`Monitor.swift:989-997, 1196-1209`), so without the collector Energy Week/Month/Year has ≤15 days. Recommendation: ≥ 1 year once the file store lands (enables "same day last year" without the collector). CSV export keeps today's `date,wh` format over 90 days as one option.
- **O14 Live Dock tile** (opt-in, like Activity Monitor's CPU tile): SOC ring or solar W — yes/no (only under O1(a)).

### Owner decisions recorded (2026-12-02)
- **O1**: regular Dock app; menu-bar extra kept, can be hidden. `WindowPolicy` removed.
- **O2**: compact glance panel styled like a system menu (live values, mini flow, no cards); prototype first.
- **O3**: macOS 26 minimum for 3.0; 2.5.x stays available for older systems via Sparkle `minimumSystemVersion`.
- **Menu-bar glyph**: template sun + coloured badge with a distinct shape (bolt when drawing from the grid).

### Owner decisions recorded (2026-12-03)
- **O5**: remove the Theme setting; the app follows the system appearance.
- **O6**: Sankey ribbon is the hero of **Now**; the schematic topology moves to **Devices**; no picker.
- **O8**: battery control moves to **Devices → Adjust Limits…** sheet (same safety semantics as today, one Apply per property, plus a dated write log with Restore Previous Values).
- **O11**: card toggles become "rows shown in the menu-bar panel" (solar, battery, home, grid, flow); collapsible cards go away.
- **O12** (default, not asked): savings € / CO₂ as one line on Now.

## 6. Plan

| Phase | Content | Size | Ships as |
|---|---|---|---|
| 0a | F1 alone (Sparkle at launch) | S | 2.5.1, now |
| 0b | F2–F9; `ZendureCore` package; characterization tests (~40) pinning fallback, auto-switch, wake, watchdogs, alerts, retention, migrations, legacy `deviceHost` dual-write | M | 2.5.2 |
| 1 | `EnergyStore` (files, non-destructive import, **dual-write of today's keys for one release**, downgrade test 2.6 → 2.5), retention per O13, views load off `body` | M | 2.6 |
| 2 | `Theme`; accessibility and Reduce Motion **only on surviving components** (flow/Sankey, charts, gauge, SunRoad); menu commands; URL scheme + widget deep links; Sparkle `updaterDelegate` + `<sparkle:channel>` for betas | M | 2.7 |
| 3a | New shell: main window + sidebar, Now, Devices + Adjust Limits sheet, Settings 6 panes, menu bar per O2, Dock per O1 — old History and SunRoad windows still reachable | L | 3.0 beta 1 |
| 3b | Energy (merged histories), old windows removed | M | 3.0 beta 2 |
| 4 | Sun screen with inspector and glass chips; widgets redesign; App Intents; onboarding (O9); icon (O10) | M–L | 3.0 |
| 5 | Sources as actors + Swift 6 in app; adaptive polling (only after measuring integration error vs collector) | L | 3.x |

Every phase: green CI, notarized build, smoke test local / cloud / CT / collector / widget / alerts, Sparkle update from N-1.


## Decision recorded 2026-12-03: retention

The owner chose **2 years (730 days)** of local retention for day curves and daily totals in the new file store (EnergyStore, Phase 1). Legacy UserDefaults keys keep their current retention (90 days Wh, 15 days curves) while dual-writing lasts.

## Decisions recorded 2026-12-03: onboarding and app icon

- **O9 Onboarding: short first-run sheet.** Three skippable steps: (1) find the SolarFlow over Bonjour or enter the Cloud Key, (2) use this Mac's location for the Sun section and forecast, (3) optional Smart CT and 24/7 collector. Shown only when no device is configured, so existing installs never see it.
- **O10 App icon: new design, layered.** Two or three directions are mocked up first (for example a sun with an energy ribbon taken from the Sankey); the owner picks one before it is built in Icon Composer for macOS 26 (light, dark, tinted).
- **O10 follow-up (2026-12-03): direction A chosen** — sun with three Sankey bands (home blue, battery green, grid orange) on navy; built as a layered Icon Composer icon. Mockups and SVG sources were generated in the session scratchpad.
