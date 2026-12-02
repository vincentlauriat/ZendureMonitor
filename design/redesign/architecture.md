# ZendureMonitor: technical architecture proposal for the redesign

Status: proposal, read-only analysis of `fix/battery-chart-direction` at v2.5.0 (build 27).
Scope: technical side only. The visual design is handled separately; this document defines the structure the new UI will plug into.
Convention: `file:line` refers to the repository root. Apple API availability marked **[verified]** was checked against the developer.apple.com documentation JSON on 2026-12-02. **[unverified]** means it was not confirmed.

---

## 0. Summary

The app works and its pure logic is well isolated and well tested: `Sources/Shared/*` (now the `ZendureCore` package, `Packages/ZendureCore`), the parsers and the MQTT codec are covered by 159 XCTest cases. The weak point is one `@MainActor ObservableObject`, `Monitor` (1221 lines). It owns polling, three device transports, energy integration, persistence, notifications, the widget hand-off, collector sync and about 25 user settings. It publishes about 40 `@Published` properties that every view observes wholesale.

As a result, every 5 s poll re-evaluates every open view's body. Some of those bodies do synchronous UserDefaults scans and JSON decodes, up to 366 decodes per render in the year view. UserDefaults also serves as a time-series database.

The target architecture keeps every behaviour and makes these changes:

- split `Monitor` into sources (actors), an `EnergyStore` (actor-backed file store), alert and notification services, and small `@Observable` view models;
- adopt Swift 6 strict concurrency;
- add App Intents, a deep-linkable widget, actionable notifications, and accessibility (charts, reduce motion);
- add `os.Logger` and signposts.

**Minimum OS: stay on macOS 14 through phases 0 to 4.** Everything structural is available on 14 [verified]. Make the jump to **macOS 15** a deliberate product decision. The jump to 26 is only worth it if Control Center controls and explicit Liquid Glass custom surfaces are wanted, and standard controls adopt Liquid Glass anyway when built with the macOS 26 SDK.

The migration is strangler-style in 7 phases, each one shippable. Phase 0 adds characterization tests that pin current behaviour before anything moves.

Two latent defects found on the way should be fixed independently of the redesign:

1. **Sparkle automatic checks never start at launch.** `Updater.controller` is a `static let` (`Sources/Updater.swift:7-11`), and Swift static lets are lazy. Its only reference is `Updater.checkForUpdates()`, called from `MenuView.swift:340`. The doc comment says "started once at launch" (`Updater.swift:4`), but the updater is only instantiated when the user opens the overflow menu and clicks "Check for updates". `SUEnableAutomaticChecks` (project.yml) therefore has no effect until then. Fix: touch `Updater.controller` at launch through an `NSApplicationDelegateAdaptor`'s `applicationDidFinishLaunching`.
2. **Main-thread disk work in render paths.** See 1.4.

---

## 1. Current architecture

### 1.1 Modules and targets

| Target | Sources | Notes |
|---|---|---|
| `ZendureMonitor` (app, LSUIElement, **not sandboxed**) | `Sources/**` + Sparkle | `ZendureMonitor.entitlements`: `app-sandbox=false`, App Group `KFLACS69T9.fr.lauriat.ZendureMonitor` |
| `ZendureWidget` (app extension, **sandboxed**) | `Localizable.xcstrings`, `ZendureWidget/`, links the `ZendureCore` package (`Packages/ZendureCore`, formerly `Sources/Shared`) | Entitlements: sandbox plus App Group only, **no `network.client`**. It only reads `widget-snapshot.json` (`Packages/ZendureCore/Sources/ZendureCore/WidgetSnapshot.swift`). |
| `ZendureMonitorTests` (hostless unit bundle) | `Tests/**` plus an **explicit list** of 24 source files (project.yml `ZendureMonitorTests.sources`) | `Monitor.swift`, `CloudService.swift`, `HistoryService.swift` and all views are **not** compiled into tests |
| Collector (Python, outside Xcode) | `Scripts/collector/zendure-collector.py` | 24/7 history on a Raspberry Pi; the app consumes `/daily`, `/today`, `/curves`, `/days`, `/totals` |

Build: XcodeGen, `SWIFT_VERSION: "5.9"` (project.yml settings), so strict concurrency is off. Deployment target is macOS 14.0 for both app and widget. CI (`.github/workflows/ci.yml`) runs build and test on `macos-latest` with `CODE_SIGNING_ALLOWED=NO`.

Layering today:

```
ZendureMonitorApp (scenes)
  ├─ Monitor (@MainActor ObservableObject, 1221 l.) ── owns everything below
  │    ├─ local HTTP polling (URLSession, Monitor.swift:692-813)
  │    ├─ CloudService (DispatchQueue + callbacks) → MQTTClient (NWConnection)
  │    ├─ Smart CT polling (Monitor.swift:820-835)
  │    ├─ 24/7 collector sync (Monitor.swift:858-905, 1140-1193)
  │    ├─ DailyAccumulator + DayCurves (pure, Shared/)  ← good
  │    ├─ UserDefaults persistence (38 call sites in Monitor.swift)
  │    ├─ OutageWatchdog ×(1 + N devices), BatteryAlerts (pure, Shared/) ← good
  │    ├─ UNUserNotificationCenter (Monitor.swift:1083-1091)
  │    ├─ WidgetSnapshotStore + WidgetCenter reload (Monitor.swift:774-791)
  │    └─ ~25 settings as @Published + didSet → UserDefaults (Monitor.swift:117-257)
  ├─ HistoryService (@MainActor ObservableObject; Zendure app API, HistoryCache on disk)
  └─ Views: MenuView, DashboardView, HistoryView, DayCurvesView, PeriodTotalsView,
            SunRoad* (SceneKit), SettingsView (7 tabs), Components/*
```

### 1.2 Data flow (local mode, one poll)

`Monitor.restart()` starts an infinite `Task` loop: `refresh()`, then `sleep(pollInterval)` (Monitor.swift:397-406). `refresh()` (420-489) runs these steps in order on the main actor:

1. In cloud mode, `autoSwitchBackIfLocalReachable()` probes the local hosts every 60 s (669-687).
2. `localReadings()` uses a `TaskGroup` across hosts. The first host goes through `fetchWithFallback` (fallback stickiness of 120 s, 724-743).
3. `DeviceState.combine` aggregates the readings. Then it writes about 10 `@Published` properties: `devices`, `state`, `partialMessage`, `lastError`, `usingFallback`, `localNetworkDenied`, the three sparklines, and the energy fields.
4. `accumulateEnergy` (909-981) updates `DayCurves` and `DailyAccumulator`, writes 3 to 5 UserDefaults keys per poll, and saves the curves at most once a minute.
5. Battery alerts, extra notifications, the global watchdog, and `publishWidgetSnapshot` (JSON to the App Group, timeline reload at most every 120 s).
6. `await refreshSmartCT()` and then `await refreshHistoryFromServer()` run **sequentially inside the poll** (453-454). A slow collector stretches the poll cadence. The collector fetch is limited to once every 60 s (864).

In cloud mode, `CloudService` keeps the MQTT session up and pushes `onStateChanged` callbacks onto the main thread (CloudService.swift:242-244). `Monitor` stores them in `cloudStates`, but the poll loop still drives the UI. `cloudReadings()` (611-632) samples the latest MQTT state at each tick and treats it as stale after 180 s.

### 1.3 State ownership

- **Monitor** is the single source of truth for live data, today's accumulation, all settings, connection mode and alert state. `App` creates it with `@StateObject` (ZendureMonitorApp.swift:5) and injects it into every scene with `.environmentObject`.
- **HistoryService** is a second root object, owned by `App` (ZendureMonitorApp.swift:6) and used only by the History window.
- **Per-view services with duplicated instances:**
  - `WeatherService` is instantiated twice, in `DayCurvesView.swift:11` and `SunRoadView.swift:13`. Each has its own 30-minute cache, so with both windows open Open-Meteo is called twice.
  - `DeviceDiscovery` is instantiated twice, in `SettingsView.swift:36` and `SettingsView.swift:209`, so there are two concurrent Bonjour browsers.
- **Settings are split across two mechanisms:**
  - about 25 settings live in `Monitor` with `didSet { UserDefaults.set }`;
  - 37 `@AppStorage` properties are spread across 9 view files (SunRoadView alone has 12; MenuView 6; SettingsView 7);
  - `MetricCard` reads and writes UserDefaults directly (`MetricCard.swift:27,71`);
  - `PanelArrayStore` persists JSON in UserDefaults (`Shared/SolarGeometry.swift:33,57`);
  - `Monitor.currentSunElevation` reads the `sunLatitude`/`sunLongitude` keys owned by `@AppStorage` in other views (Monitor.swift:495-501).
  There is no single settings schema. Key names are stringly-typed and duplicated.
- **Secrets** are in the Keychain via `KeychainHelper`: the Cloud Key and the app account and password. That is correct. However, `HistoryService.base` reads and decodes the Cloud Key on every access (HistoryService.swift:77-83).

### 1.4 Persistence

| Data | Store | Evidence | Retention |
|---|---|---|---|
| Daily solar Wh | UserDefaults `energyWh-<yyyy-MM-dd>` | Monitor.swift:959, 984-1003 | 90 days (pruned while *reading*, 996-997) |
| Today's stored/grid Wh, peaks, legacy 5-min curves | `storedWh-`, `gridWh-`, `peakW-`, `homePeakW-`, `solarCurve-`, `homeCurve-` | 960-972 | 15 days (`pruneAuxKeys`, 1196-1209) |
| 5-min `DayCurves` (JSON blob) | UserDefaults `dayCurves-<day>` | 1104-1113 | **15 days** (1198) |
| Zendure app-API history | JSON file per device in Application Support (`HistoryCache`) | EnergyHistory.swift:48-81 | 365 days |
| Widget snapshot | Atomic JSON in the App Group container | WidgetSnapshot.swift:44-57 | latest only |
| Settings | UserDefaults (Monitor) + `@AppStorage` (views) | see 1.3 | — |
| Secrets | Keychain | KeychainHelper.swift | — |

Weaknesses:

- **UserDefaults is used as a time-series store.** Each `set` marks the whole plist domain dirty in cfprefsd. That happens 3 to 5 times every 5 s (959-967), plus a JSON blob of about 3 × 288 doubles every minute.
- **Reads do full scans.** `dictionaryRepresentation()` runs in `collectDailyEnergy` (992), `dayCurvesDays` (1130) and `pruneAuxKeys` (1199). `collectDailyEnergy` also *mutates* defaults while iterating (996).
- **Hot-path I/O inside view bodies:**
  - `PeriodTotalsView.swift:24` calls `monitor.dayTotals(for: days)` from `body`. For each day (up to 366 in Year view) it may call `loadDayCurves`, which is a UserDefaults read plus a JSON decode (Monitor.swift:1160-1173). Because the view observes all of `Monitor`, this reruns on every poll.
  - `DayCurvesView.swift:100` reads `monitor.dayCurvesDays`, a full defaults scan, in `body`. `DayCurvesView.swift:33,196` decode curves in `body`.
  - `yesterdayWh` reads UserDefaults from bodies (MenuView.swift:269, DashboardView.swift:279).
- **Retention is behaviour, not an accident.** Local curves are kept 15 days and daily Wh 90 days. The collector fills the long horizon. Any new store must keep these limits or change them explicitly, for example raise the curve retention now that it would be cheap. That is a product decision to record.
- **Four separate `yyyy-MM-dd` formatters:** Monitor.swift:870, 986, 1012 and EnergyHistory.swift:16. Two of them are rebuilt on every call (870, 986). `WidgetFormat` in `ZendureWidget/ZendureWidget.swift` duplicates `Format` (`Packages/ZendureCore`), even though the widget target already links the `ZendureCore` package.
- **Downgrade compatibility is already practised** and must be preserved: the legacy `deviceHost` key is still written (Monitor.swift:139-146), and single-to-multi host migration is materialized on first read (294-302).

### 1.5 Concurrency model

- `Monitor` and `HistoryService` are `@MainActor`, so **all parsing, accumulation, JSON encoding and UserDefaults I/O run on the main thread**. URLSession awaits suspend, so the UI stays responsive, but CPU work does not move off main.
- `CloudService` and `MQTTClient` are `@unchecked Sendable` classes built on three `DispatchQueue`s (`CloudService.swift:41-42`, `MQTTClient.swift:26`):
  - `pollTimer` is written from the MQTT callback queue (CloudService.swift:134-135) and from `stop()`, which is called from the main actor through `Monitor`, with no synchronization;
  - `reconnectTask` is set and cleared inside a non-isolated `Task` (175-178) and read in `scheduleRetry` from the MQTT queue;
  - `lastConnectAt`/`rapidDropCount` rely on a comment ("only touched from MQTT callbacks", 33-38);
  - the comment at 210-212 documents a past `stateQueue.sync` re-entrancy deadlock.
  These are classic data races that Swift 6 would reject at compile time.
- Callbacks are bridged with `DispatchQueue.main.async` followed by `MainActor.assumeIsolated` (Monitor.swift:586-596, 363). This works, but the guarantee lives in a comment.
- **Re-entrancy in `Monitor.refresh()`:**
  - `writeProperties` ends with `await refresh()` (769), so a second `refresh()` can interleave with the loop's `refresh()` at any `await`. Both mutate `accumulator`, `todayCurves` and the watchdogs. Because they run on the main actor there are no data races, but `refresh()` is **not idempotent across suspension points**: two samples close together give a tiny dt, and the double sampling is harmless only by luck of `DailyAccumulator`'s `maxDt` logic.
  - `autoSwitchBackIfLocalReachable` can flip `connectionMode` in the middle of `refresh()`.
- `writeProperties(_ properties: [String: Any], …)` (753) takes a non-Sendable payload.
- `LocationFetcher`, `Discovery` and `PermissionsStatus` mix `Task.detached` and `DispatchQueue.main.async` (LocationFetcher.swift:27-80, Discovery.swift:37-96, PermissionsStatus.swift:17). `Discovery` uses `NetServiceBrowser`, which is deprecated in favour of `NWBrowser`.

### 1.6 Views and rendering

- **ObservableObject fan-out.** Every `@Published` write on `Monitor` fires `objectWillChange`. Each poll writes about 10 properties, which SwiftUI coalesces per runloop. Every view holding `@EnvironmentObject var monitor` then re-evaluates its body: MenuBarLabel, MenuView, DashboardContent, 8 Settings sub-views (SettingsView.swift:8, 35, 208, 279, 377, 446, 480, 543, 818), DayCurvesView, PeriodTotalsView, SunRoadView and SunRoadSidebar. Combined with 1.4, the open History window decodes up to 366 JSON blobs every 5 s.
- **Continuous animations:**
  - `SankeyFlowView.swift:409` runs `TimelineView(.animation(minimumInterval: 1/30, paused: false))` per flowing band, unconditionally.
  - `EnergyFlowView.swift:162` pauses only when watts ≤ 1.
  - Neither respects `accessibilityReduceMotion`, window occlusion or app inactivity.
  - `SunRoadView.swift:33` uses a 60 s `Timer.publish`.
- **Window/Dock policy.** `WindowPolicy` is a manual counter (ZendureMonitorApp.swift:48-64), retained by Dashboard, History and SunRoad on `onAppear`/`onDisappear`, but **not by Settings**. The Settings window can therefore open behind other apps without a Dock icon. `NSApp.activate(ignoringOtherApps:)` is used 9 times; it is deprecated since macOS 14 in favour of `NSApplication.activate()` (macOS 14 [verified]).
- **Duplicated design constants.** The solar, home, grid, charge and discharge colours are declared separately in `MenuView.swift:19-23` and `DashboardView.swift:31-35` (and likely in other views). There are no design tokens.
- **Accessibility is almost absent:**
  - the only explicit modifier is `.accessibilityHidden(true)` (MetricCard.swift:64);
  - there is no `accessibilityLabel`/`Value`, no `AXChartDescriptor`, and no reduce-motion handling;
  - the menu-bar label is a tinted non-template `NSImage` with `accessibilityDescription: nil` (ZendureMonitorApp.swift:108).
- **SunRoad** uses SceneKit (`SunRoadSceneView.swift:1`; internals not reviewed in this pass). SceneKit is in maintenance mode; RealityKit is Apple's forward path. Treat that as a later, optional migration, not part of this redesign.

### 1.7 Notifications, widget, intents, logging

- **Notifications.** `notify(id:title:body:)` (Monitor.swift:1083-1091) posts content only: no `categoryIdentifier`, no actions, no `threadIdentifier`, no `interruptionLevel`. **No `UNUserNotificationCenterDelegate` is installed** (grep finds none), so banners are not presented while the app is frontmost, and clicking a notification just activates the app with no routing. Authorization is requested at init whenever the low-SOC alert is enabled, which is the default (350).
- **Widget.** One `StaticConfiguration` with small, medium and large families (ZendureWidget.swift:32-42). There is **no `widgetURL`/`Link`** (grep), so a click just launches the app. There is **no URL scheme** (no `CFBundleURLTypes` in project.yml). Timeline: 10 min, plus an app-driven reload every 2 min.
- **App Intents / Shortcuts / Spotlight:** none.
- **Logging:** no `Logger`, no `os_signpost`, no `print`. The only diagnostics are the in-memory HTTP exchange log in `HistoryService` (HistoryService.swift:227-242) and error strings in `@Published lastError`.
- **Localization.** `Localizable.xcstrings`: source `fr`, `en` 440/440 translated (checked by script). However, the Info.plist usage strings (`NSLocalNetworkUsageDescription`, `NSLocationUsageDescription`, …) are hardcoded French in project.yml, so English users see French permission prompts. Notification bodies are built by concatenation (Monitor.swift:1044-1045), which breaks word order in translation.

### 1.8 Testability

- **Strong:** `Shared/*`, the parsers, `MQTTPacket`, `CloudKey`, `ZendureAppAPI` and `SunRoadGeometry` are pure and tested (18 test files, 159 tests, XCTest only, no Swift Testing).
- **Weak:** `Monitor` is untestable as written. It hard-codes `UserDefaults.standard`, `URLSession`, `Date.now`, `UNUserNotificationCenter`, `WidgetCenter` and `KeychainHelper`. All orchestration rules (fallback stickiness, auto-switch, staleness, per-device watchdogs, collector merge) have **zero tests**. Those rules are exactly where regressions have happened (comments cite incidents: Monitor.swift:228-229, 294-296).
- **Structural:** the hand-maintained file list in project.yml means each new pure file must be added in two places. The widget compiles `Sources/Shared` directly. A local Swift package fixes both. (Done for `Sources/Shared`: it is now `Packages/ZendureCore`, linked by the app, the widget and the tests.)

### 1.9 Weakness ranking

| # | Weakness | Impact | Evidence |
|---|---|---|---|
| W1 | God object `Monitor` (12 responsibilities) | Every change risks regressions; untestable | Monitor.swift (whole) |
| W2 | ObservableObject fan-out combined with I/O in `body` | CPU and energy every 5 s; History window cost O(days) per poll | PeriodTotalsView.swift:24, DayCurvesView.swift:33,100, Monitor.swift:1160 |
| W3 | UserDefaults used as a time-series DB | Write amplification, O(keys) scans, 15-day curve horizon | Monitor.swift:959-973, 992, 1130, 1198 |
| W4 | Hand-rolled GCD concurrency in Cloud | Latent races; deadlock history | CloudService.swift:41-42, 134, 175-178, 210-212 |
| W5 | Orchestration without tests | Behaviour pinned only by comments | project.yml test sources |
| W6 | Settings in 4 mechanisms, string keys | Inconsistency, hidden coupling | 1.3 |
| W7 | No system integration (intents, deep links, actionable notifications) | Below the "Apple-made" bar | 1.7 |
| W8 | Accessibility and reduce motion missing | Fails an accessibility audit | 1.6 |
| W9 | No structured logging | Field issues are hard to diagnose | 1.7 |
| W10 | Duplication: Weather ×2, Discovery ×2, formatters ×4, Format vs WidgetFormat, colours | Waste, drift | 1.3, 1.4, 1.6 |
| W11 | Sparkle never started at launch | Users miss updates | Updater.swift:7-16, MenuView.swift:340 |

---

## 2. Target architecture

### 2.1 Principles

1. **Behaviour-preserving.** Every rule listed in 4.1 (P0) stays green throughout.
2. **Sources produce readings, the store integrates, view models present.** No view does I/O in `body`.
3. **Isolation by construction.** Swift 6 language mode; the main actor is used only for UI state; device I/O runs in actors.
4. **Pure core in a package.** `ZendureCore` (SPM, local) holds models, parsers, math and the store logic, and is linked by the app, the widget and the tests.

### 2.2 Package and module layout

```
Packages/ZendureCore/            (local SPM package, swift-tools 6.x, platforms: .macOS(.v14))
  Sources/ZendureModels/         DeviceState, DeviceReading, CTReport, DayCurves, DayTotals,
                                 WidgetSnapshot, PanelArray, Settings schema (Codable)
  Sources/ZendureCore/           Parsers (ZendureParser, SmartCTParser), EnergyMath,
                                 DailyAccumulator, OutageWatchdog, BatteryAlerts, SunCalc,
                                 SolarGeometry, SolarForecast, PeriodTotals, Format (single),
                                 DayKey (single yyyy-MM-dd formatter)
  Sources/ZendureTransport/      LocalDeviceClient, SmartCTClient, CollectorClient,
                                 MQTTClient + MQTTPacket, ZendureAPI, ZendureAppAPI, CloudKey
  Sources/ZendureStore/          EnergyStore (actor), SettingsStore, KeychainStore
  Tests/…                        Swift Testing suites (+ existing XCTest kept as is)
App target                       Scenes, view models (@Observable), views, AppIntents,
                                 notification service, Sparkle
Widget target                    links ZendureModels + ZendureCore (Format) only
```

This removes the explicit test file list from project.yml (W5), `WidgetFormat` (W10) and the formatter copies.

### 2.3 Observation: `@Observable` vs `ObservableObject`

**Decision: `@Observable` (Observation framework, macOS 14 [verified]).** No OS bump is needed.

- It tracks per property: `MenuBarLabel` re-renders only when the properties it reads change (`state.solarInputPower`, `electricLevel`, `ctReport`, `offlineAlert`, three bar toggles), not on every sparkline append.
- Required patterns and pitfalls:
  - Inject with `.environment(model)` and read with `@Environment(LiveModel.self)`. Use `@Bindable var settings` in Settings forms for `$settings.pollInterval`.
  - `@AppStorage` does not work inside an `@Observable` class. Settings persistence moves to `SettingsStore` (2.6) with explicit `didSet` or a property wrapper-free `persist()` call; `didSet` on stored properties still works under the macro.
  - Mark tasks, caches and debouncers `@ObservationIgnored` to avoid spurious tracking.
  - Avoid computed properties that do I/O. Observation will happily track them and call them in `body`. W2 becomes impossible by rule: view models expose only stored, precomputed values.
  - `withObservationTracking` is one-shot. Where non-view code must react to model changes (for example the menu-bar label image cache), use explicit callbacks or `AsyncStream`s from the store. `Observations` (an async sequence of changes) needs **macOS 26** [verified] and is not usable on a 14 baseline.

### 2.4 Data layer

```
                    ┌──────────────────────── DeviceSource (protocol, Sendable) ───────────────────────┐
                    │ func readings() async -> [DeviceReading]                                           │
                    │ var events: AsyncStream<SourceEvent>   (phase changes, pushed states)              │
                    └──────────────────────────────────────────────────────────────────────────────────┘
   LocalHTTPSource (actor)     CloudMQTTSource (actor)       SmartCTSource (actor)     CollectorSource (actor)
   - hosts, fallback sticky    - CloudKey → deviceList        - ctHost → CTReport?       - /daily /today /curves
     120 s, TaskGroup            → MQTT, getAll every 60 s                                 /days /totals, ≤1/min
   - writeProperties           - takeover detection           (always local)             (off the poll path)
            │                          │                           │                          │
            └──────────── PollCoordinator (actor) ─────────────────┘                          │
               - single serialized tick (no re-entrancy), mode + auto-switch policy          │
               - clock injected; cadence policy                                               │
                        │ TickResult (Sendable: readings, combined state, ct, errors)         │
                        ▼                                                                     ▼
                 EnergyStore (actor) ◀──────────────── merge (max-of-both rule) ───────────────┘
                 - DailyAccumulator, DayCurves ingestion, retention, persistence
                 - queries: dayCurves(day), dayTotals(range), dailyEnergy(n), days()
                 - snapshot stream: AsyncStream<LiveSnapshot>
                        │
          ┌─────────────┼──────────────────────────┬──────────────────────┐
          ▼             ▼                          ▼                      ▼
   AlertEngine     WidgetPublisher           LiveModel (@MainActor     History view models
   (watchdogs,     (App Group JSON,          @Observable): state,      (@MainActor @Observable,
   BatteryAlerts,   reload ≤ 2 min,          devices, sparklines,       load via store queries
   NotificationSvc) reloadTimelines(ofKind:)) today totals, phases      in .task(id:))
```

Key decisions:

- **`PollCoordinator` is an actor with one serialized tick.** `writeProperties` requests an immediate tick through the coordinator instead of calling `refresh()` re-entrantly (fixes Monitor.swift:769). Auto-switch becomes a pure state machine (`ConnectionPolicy`: failure streak ≥ 2 goes to cloud when a key exists; a 60 s local probe goes back), unit-testable with a fake clock.
- **Cloud.** `CloudMQTTSource` is an actor. `MQTTClient` keeps `NWConnection` but runs on the actor via a custom executor (`DispatchSerialQueue` as `unownedExecutor`), or keeps its queue and exposes `AsyncStream<MQTTEvent>`. Timers become `Task { while … try await Task.sleep }` owned by the actor, so cancellation is structured. All `@unchecked Sendable` goes away.
- **Collector off the poll path.** The collector runs as its own task at 60 s cadence, so a slow collector no longer delays the live tick (Monitor.swift:454).
- **Control writes** take a typed `Sendable` payload: `enum DeviceCommand { case acMode(Int), inputLimit(Int), outputLimit(Int), socRange(min:max:) … }`. The `[String: Any]` encoding happens inside the transport. The cloud read-only guard stays (Monitor.swift:754).

### 2.5 Persistence: SwiftData vs files vs UserDefaults

| Criterion | SwiftData | Actor-backed JSON/binary files (recommended) | Status quo UserDefaults |
|---|---|---|---|
| Data shape | Small, append-only, per day: 1 `DayCurves` (~3×288 doubles) + 1 totals row per day | Natural: one file per day or per month | Abused: plist rewrite per set |
| Volume | ~365 days × ~10 KB ≈ 4 MB/year | Same | Same, but in the prefs domain |
| Query needs | Range by day, list of days | Directory listing / in-memory index | O(all keys) scans |
| Widget access | Store in the App Group plus a ModelContainer in the extension: extra complexity, schema shared across processes | Widget keeps reading one snapshot JSON (unchanged) | n/a |
| Concurrency | `@ModelActor` is fine, but `ModelContext` isolation rules add friction under Swift 6 | Plain actor, `Codable` values | Main thread |
| Indexing | `#Index`/`#Unique` need **macOS 15** [verified]; history API `HistoryDescriptor` macOS 15 [verified] | Not needed | — |
| Downgrade safety (already a project value) | A store written by a new version is unreadable by older builds; migrations are one-way | Versioned `Codable` with a `schemaVersion` field; older builds ignore unknown files | — |
| Testability | In-memory container | Temp directory | — |
| Precedent in codebase | none | `HistoryCache` already does this (EnergyHistory.swift:48-81) | — |

**Recommendation: no SwiftData.** Use an `EnergyStore` actor writing to `Application Support/ZendureMonitor/energy/YYYY/YYYY-MM.json`, one file per month holding `DayCurves` and `DayTotals`, with atomic writes, an in-memory LRU of decoded months, and a write coalescing interval of 60 s with a flush on sleep and terminate.

- **Import.** A one-shot import from the `energyWh-*`, `dayCurves-*`, `storedWh-*` … UserDefaults keys, behind a `storeVersion` flag. During one release, keep **dual-writing** `energyWh-<today>` and `dayCurves-<today>` to UserDefaults so a downgrade still sees today's data (consistent with Monitor.swift:139-146 practice).
- **Retention.** Preserve 90 days for daily Wh and 15 days for local curves by default, and expose them as constants in one place. Raising curve retention (file storage makes 365 days cheap) is a **product decision to record**, not a silent change.

Steelman for SwiftData: free CloudKit sync between Macs, and a query layer if features like cross-day analytics grow. Counter: the 24/7 collector is already the cross-Mac source of truth. CloudKit sync needs sandbox-compatible entitlements and an iCloud container, a heavy addition for an unsandboxed Developer ID app. Revisit only if a multi-Mac sync requirement appears.

**Settings** stay in UserDefaults, which is the right tool, but behind one typed `SettingsStore` (`@MainActor @Observable`) that is the **only** writer. Keys are declared once (`enum SettingsKey: String`). `@AppStorage` remains acceptable for pure view state (collapsed cards, chart period) through those same key constants. Keychain access goes behind a `CredentialStore` protocol for tests.

### 2.6 Swift 6 strict concurrency

- Switch `SWIFT_VERSION` to 6 in steps:
  1. turn on `SWIFT_STRICT_CONCURRENCY=complete` with Swift 5 mode and fix warnings per module;
  2. switch the package targets to the Swift 6 language mode first;
  3. switch the app target last.
- **Default actor isolation.** Xcode 26 / Swift 6.2 offers `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` per target, a build setting with no OS requirement. Use it **for the app target only** (UI code) and keep the package `nonisolated` by default, so transport and store code are not accidentally main-bound.
- Value types crossing actors (`DeviceState`, `DeviceReading`, `CTReport`, `DayCurves`, `TickResult`) become `Sendable`. `DeviceReading.error: Error?` becomes a `Sendable` error enum (`ReadingError`) with a localized description. This also makes the UI error presentation uniform.
- Locks, where an actor is overkill: `OSAllocatedUnfairLock` (macOS 13 [verified]). `Synchronization.Mutex` needs macOS 15 [verified].
- Bridge `NSWorkspace.didWakeNotification` with `NotificationCenter.default.notifications(named:)` as an async sequence in a task owned by the coordinator. That removes `MainActor.assumeIsolated` (Monitor.swift:363).

### 2.7 Scene structure

```swift
@main struct ZendureMonitorApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate   // Sparkle start, UNUserNotificationCenter delegate, activation policy
  @State private var env = AppEnvironment.live()                 // stores, coordinator, view models

  var body: some Scene {
    MenuBarExtra { MenuPanel() } label: { MenuBarLabel() }       // .window style kept
      .menuBarExtraStyle(.window)
    Window("Dashboard", id: SceneID.dashboard) { DashboardScene() }
    Window("History",   id: SceneID.history)   { HistoryScene() }  // merges History (app API) + DayCurves/PeriodTotals
    Window("SunRoad",   id: SceneID.sunroad)   { SunRoadScene() }
    Settings { SettingsScene() }
    // .commands { AppCommands() } — Refresh ⌘R, Open Dashboard ⌘1, History ⌘2, SunRoad ⌘3, Export CSV ⇧⌘E
  }
  // .environment(env.live) etc. injected per scene
}
```

- **Activation policy.** Replace the `WindowPolicy` counter with one `WindowCoordinator`. It observes `NSWindow.didBecomeKeyNotification`/`willCloseNotification` for windows whose identifier matches `SceneID.*` **or the Settings window** (fixes the Settings gap), and uses `NSApplication.activate()` (macOS 14 [verified]) instead of the deprecated `activate(ignoringOtherApps:)`.
- **`openWindow(id:)` / `dismissWindow`** (macOS 14 [verified]) and **`openSettings`** (macOS 14 [verified]) are already compatible; `SettingsLink` can replace the custom button. `handlesExternalEvents(preferring:allowing:)` (macOS 11 [verified]) routes deep links to the right window.
- **Commands.** The app is LSUIElement, so the main menu appears only while a window is key. Commands still matter for keyboard users there. Every command is mirrored as an App Intent (2.8).
- **macOS 15 only** [verified]: `.defaultLaunchBehavior(.suppressed)` and `.restorationBehavior(.disabled)` make windows not reopen at launch, an LSUIElement best practice. Also `UtilityWindow`, `.windowLevel(.floating)`, `WindowStyle.plain` and `windowManagerRole`. On 14, emulate the suppressed restoration with `NSWindow.isRestorable = false` from the coordinator.

### 2.8 App Intents, Shortcuts, Spotlight

All on macOS 13+ unless noted [verified for `AppEntity`, `AppShortcutsProvider`, `OpenIntent`, `AppDependencyManager`].

- **Entities:** `SolarFlowEntity: AppEntity` (id = SN or host; name) with an `EntityQuery` backed by `PollCoordinator`'s last readings, and `EnergyDayEntity` (day, solar Wh, grid Wh).
- **Read intents** (safe, in-process, no confirmation):
  - `GetCurrentProductionIntent` returns `Measurement<UnitPower>` and a dialog: "1.2 kW, battery 64 %";
  - `GetBatteryLevelIntent`;
  - `GetEnergyTodayIntent`;
  - `GetEnergyForDayIntent(date)`;
  - `ExportHistoryCSVIntent` returns `IntentFile`.
- **Navigation intents:** `OpenDashboardIntent`, `OpenHistoryIntent(day?)`, `OpenSunRoadIntent` (`openAppWhenRun = true`, routed via the same deep-link router as the widget).
- **Write intents** (`SetACModeIntent`, `SetOutputLimitIntent`, …) drive a real battery (`Monitor.swift:747-753`):
  - must call `requestConfirmation` with the device name and target value;
  - refuse in cloud mode (same `cloudReadOnly` guard);
  - must execute **in the app process** (intent types compiled only in the app target; dependency resolved through `AppDependencyManager`);
  - ship them in a later phase than read intents, after the confirmation UX is reviewed.
- **`AppShortcutsProvider`** with French and English phrases ("Production solaire dans ${applicationName}").
- **Spotlight.** `IndexedEntity` is macOS 15 [verified]. `URLRepresentableEntity` is macOS 15 [verified]. On a 14 baseline, provide App Shortcuts (which surface in Spotlight) and gate `IndexedEntity` conformance behind `@available(macOS 15, *)`. `SnippetIntent` (interactive snippets) is macOS 26 [verified], optional.

### 2.9 Widget: interactivity and deep links

- **Deep links.** Register a URL scheme `zendure-monitor://` (`CFBundleURLTypes`). Routes: `dashboard`, `history?day=YYYY-MM-DD`, `sunroad`, `settings/<tab>`. Apply `widgetURL` (macOS 11 [verified]) on small widgets and `Link` per region on medium and large (for example, the 14-day bar opens `history?day=`). `onOpenURL` feeds a `DeepLinkRouter` that calls `openWindow`.
- **Configuration.** Move to `AppIntentConfiguration` (macOS 14 [verified]) so the user can pick a device (multi-SolarFlow) and the metric emphasis.
- **Interactivity.** `Button(intent:)`/`Toggle(intent:)` are macOS 14 [verified]. **Constraint:** the widget extension is sandboxed with no `network.client` entitlement (ZendureWidget.entitlements), so an intent running *in the extension* cannot reach the device. Which process executes a widget button's `perform()` was **not verified** here. Design so it doesn't matter: widget buttons only (a) open the app at a route, or (b) post a "refresh requested" marker in the App Group plus a Darwin notification that the running app observes. **No battery-control buttons in widgets.**
- **Reloads.** Use `reloadTimelines(ofKind:)` instead of `reloadAllTimelines()` (Monitor.swift:789). Keep the 2-minute floor. Use `invalidatableContent()` (macOS 14 [verified]) for values that will change after an interaction.
- **Rendering modes.** Support the accented/vibrant desktop rendering (`widgetRenderingMode` environment). The `widgetAccentedRenderingMode` modifier availability was **[unverified]** in this pass.
- **macOS 26 [verified]:** `ControlWidget` (Control Center and menu-bar controls) and `WidgetPushHandler`. A "Current production" control (read-only value plus open-app action) is the most compelling 26-only feature for a menu-bar utility. It is subject to the same sandbox and confirmation constraints.

### 2.10 Notifications

- Install a `UNUserNotificationCenterDelegate` at launch in `AppDelegate`. It provides `willPresent` → `.banner, .sound` while the app is active, and `didReceive` → route by action or category.
- **Categories:**

  | Category | Actions |
  |---|---|
  | `OUTAGE` (unreachable, production anomaly) | `Open Dashboard`, `Snooze 1 h` |
  | `BATTERY` (low, full) | `Open Dashboard`, `Mute today` |
  | `GRID_DRAW` | `Open Dashboard` |
  | `RECORD` | `Open History (today)` |

  Use `threadIdentifier` per device so multi-SolarFlow alerts group, and `interruptionLevel = .timeSensitive` for outage only. That needs the `com.apple.developer.usernotifications.time-sensitive` entitlement; verify it is allowed for Developer ID before relying on it **[unverified]**.
- Keep the identifiers (`low-soc-<id>`, `unreachable-<id>` …) so replacement semantics are unchanged.
- Build bodies from single localized format strings, not concatenation (Monitor.swift:1044-1045).
- Request authorization when the first alert toggle is turned on, not at launch (current: Monitor.swift:350). Precondition: the default-on outage alert still needs authorization, so ask contextually in onboarding.

### 2.11 Charts accessibility

- Every Swift Chart gets `.accessibilityChartDescriptor(_:)` (macOS 12 [verified]) through a reusable `EnergySeriesDescriptor: AXChartDescriptorRepresentable`, with an x axis in time or day, a y axis in W/Wh/%, and a series per flow. That gives VoiceOver Audio Graphs.
- Add `chartXSelection` (macOS 14 [verified]) for keyboard and pointer scrubbing with an accessible value readout.
- The custom `Canvas` and `Shape` visualizations (EnergyFlowView, SankeyFlowView, SkyDomeView, CircularGauge) get an `accessibilityElement(children: .ignore)` container with a computed label ("Solar 1.2 kW, 800 W to home, 400 W charging battery"), plus `accessibilityRotor` (macOS 13 [verified]) for flows on the dashboard.
- Animations: when `@Environment(\.accessibilityReduceMotion)` is set, show static dashed strokes, and pause `TimelineView` when the window is not key or occluded (`NSWindow.occlusionState`) or when `scenePhase != .active`.

### 2.12 Localization

- Keep `Localizable.xcstrings`. Consider switching the **development language to English** with French as a full translation, only if contributors are expected; otherwise keep fr.
- Add `InfoPlist.xcstrings` for the usage descriptions (currently French-only in project.yml) and an `AppShortcuts.xcstrings` for intent phrases.
- Units: format through `Measurement<UnitPower>`/`UnitEnergy` with `.formatted(.measurement(width:usage:))`, so locale-correct separators and spaces come for free. Replace the custom `Format`, keeping the compact menu-bar variant.
- Plurals via String Catalog variations ("%lld device(s)" at Monitor.swift:432).

### 2.13 Logging and signposts

- `Logger(subsystem: "fr.lauriat.ZendureMonitor", category:)` with categories `poll`, `local`, `cloud`, `mqtt`, `ct`, `collector`, `store`, `alerts`, `widget`, `intents` (macOS 11+). Mark hosts and serials `privacy: .private`. Never log tokens (Cloud Key, app password).
- `OSSignposter` (macOS 12 [verified]) intervals: `tick`, `fetch.local`, `fetch.ct`, `collector.sync`, `store.flush`, `history.query`. These feed the performance budgets in section 5.
- Add a "Copy diagnostics" button in Settings › General. It exports the last N log entries via `OSLogStore(scope: .currentProcessIdentifier)` plus the redacted exchange log already in `HistoryService`.

### 2.14 Error presentation

- One `AppIssue` model (`Sendable`, `Identifiable`) with severity, a recovery suggestion and an optional action (`openSettings(tab:)`, `openSystemSettings(.localNetwork)`, `retry`). It is produced by the coordinator and the stores.
- Surfaces:
  - **menu panel:** inline banner (keep the existing `LocalNetworkHint`, partial-totals, stale/greyed behaviour);
  - **windows:** a toolbar status item;
  - **notifications:** only for issues that persist past the watchdog threshold.
- Never present a frozen value as live. The current rules (stale greying, `ctReport = nil` on failure, widget stale after 15 min) become tests.

---

## 3. Minimum macOS version

Baseline today: **macOS 14** (app and widget). Everything in section 2 except items explicitly gated works on 14: `@Observable`, `MenuBarExtra`, `openSettings`, `dismissWindow`, interactive widgets, `AppIntentConfiguration`, `chartXSelection`, `containerBackground`, `symbolEffect`, `AXChartDescriptor`, `OSSignposter`, `OSAllocatedUnfairLock` [all verified].

| Raise to | Unlocks concretely (verified unless noted) | Worth it? |
|---|---|---|
| **15 (Sequoia)** | `Scene.defaultLaunchBehavior(_:)`, `restorationBehavior(_:)`, `UtilityWindow`, `windowLevel(_:)`, `WindowStyle.plain`, `windowManagerRole(_:)`; `IndexedEntity` + `URLRepresentableEntity` (Spotlight); `TabViewStyle.sidebarAdaptable`; Swift Charts `LinePlot` (function plots, useful for the clear-sky curve); `onScrollVisibilityChange`; `Synchronization.Mutex`; SwiftData `#Index`/`HistoryDescriptor` (not needed by this proposal) | **Recommended at phase 5** if analytics show ≤ 5 % of users on 14. Cost: drop Sonoma users; Sparkle can serve a last-14 build via `sparkle:minimumSystemVersion` |
| **26 (Tahoe)** | `glassEffect(_:in:)`, `GlassEffectContainer`, `.buttonStyle(.glass)`, `backgroundExtensionEffect()`, `ToolbarSpacer`; `ControlWidget` (Control Center/menu-bar controls); `WidgetPushHandler`; `SnippetIntent`; `AppIntent.supportedModes`; `Observations` async sequence; Foundation Models | Only if the designer needs custom glass surfaces **without** availability branches, or Controls are a must. Otherwise gate per feature with `if #available(macOS 26, *)` |

**Liquid Glass specifics:**

- Building with the macOS 26 SDK (Xcode 26/27, already the case) makes **standard** controls, toolbars, sidebars, menus, popovers and the `MenuBarExtra` window chrome adopt the new appearance on macOS 26 automatically, with no availability checks needed.
- Only **explicit** API needs `@available(macOS 26, *)`: `glassEffect`, `GlassEffectContainer`, `.glass`/`.glassProminent` button styles, `backgroundExtensionEffect`, `ToolbarSpacer`. Wrap them in a `View.adaptiveGlass(...)` helper that falls back to `.background(.regularMaterial, in: shape)` on 14/15. The design system should own that helper so the designer's tokens map to one implementation.
- Avoid custom opaque backgrounds behind standard chrome (the current cards use custom fills). Those can fight the glass layering. Have the designer review per surface.
- Liquid Glass compatibility opt-out (`UIDesignRequiresCompatibility` for UIKit): an AppKit/SwiftUI equivalent was **not verified** and should not be relied on.

**Recommendation:** keep 14 through phases 0 to 4. Decide 15 at phase 5 based on Sparkle analytics (the appcast already exists). Gate 26 features individually.

---

## 4. Migration plan (strangler pattern)

Each phase ends with: green CI, a signed and notarized build, and a manual smoke test (local, cloud, CT, collector, widget, alerts). Sizes are rough (S ≤ 2 days, M ≤ 1 week, L ≤ 2 weeks of focused work).

### Phase 0: safety net (M, low risk)

- **Fix W11:** start Sparkle at launch.
- Create `Packages/ZendureCore` and move `Sources/Shared/*`, the parsers and Cloud codecs **unchanged** into it. The widget and tests link it, and the project.yml test file list disappears. Delete `WidgetFormat` in favour of `Format`, and unify the `yyyy-MM-dd` formatter (`DayKey`).
- Make `Monitor` injectable without changing behaviour: `HTTPTransport` protocol (wrapping `URLSession`), `Clock`/`now` provider, `UserDefaults` instance, `Notifier`, `WidgetReloader`, `CredentialStore`.
- **Characterization tests** (Swift Testing, new suite `MonitorBehaviourTests`), each pinning one current rule:
  - fallback host stickiness of 120 s and primary retry (Monitor.swift:724-743);
  - auto-switch to cloud after 2 local failures **only** with a Cloud Key present; 60 s probe back (465-476, 669-687);
  - cloud staleness of 180 s per device (621-629);
  - partial-totals message when k of n devices answer (430-432);
  - last values kept on error, `lastError` set, sample clocks reset (455-463);
  - per-device watchdogs: an unreachable notification only when others answer; a production anomaly only with sun elevation available (507-534);
  - global watchdog outage notification and `offlineAlert` (480-487);
  - battery alerts per device with a suffixed id only when several devices exist (1033-1060);
  - grid-draw at most once an hour; daily record once a day with ≥ 4 days of history (1064-1081);
  - collector merge keeps the max of local and remote per day, keeps 14 days, and `mergeSolarWh` (882-900);
  - widget reload ≤ 1 per 120 s (787-790);
  - the legacy `deviceHost` key is written with the first host (144); single-to-multi migration (297-302);
  - retention of 90 days for Wh and 15 days for curves (989-997, 1198);
  - `cloudReadOnly` guard on writes (754);
  - wake: 3 s delay, then restart cloud and poll (371-380);
  - MQTT takeover detection after 3 rapid drops in under 10 s (CloudService.swift:136-146), via a fake `MQTTClient`.
- **Risk:** low; the refactor is mechanical. **Exit:** about 159 + 40 tests green.

### Phase 1: store extraction (M, medium risk)

- `EnergyStore` actor with file persistence (2.5), a one-shot import from UserDefaults, and one release of dual-write.
- `Monitor` delegates `accumulateEnergy`, `dayCurves(for:)`, `dayTotals(for:)`, `dayCurvesDays`, `collectDailyEnergy`, `yesterdayWh` and `historyCSV` to the store.
- **Views stop doing I/O in `body`.** `PeriodTotalsView`/`DayCurvesView` load via `.task(id:)` into `@State` results (fixes W2/W3 before Observation even lands).
- **Tests:** store round-trip, import from a fixture `UserDefaults(suiteName:)` with legacy keys, retention pruning, downgrade simulation (dual-written keys present), concurrent ingest and query.
- **Risk:** data loss on import. Mitigation: import is non-destructive (old keys deleted only one version later) and logged.

### Phase 2: sources and coordinator, Swift 6 in the package (L, medium-high risk)

- `LocalHTTPSource`, `SmartCTSource`, `CollectorSource` and `CloudMQTTSource` as actors; `PollCoordinator` with a serialized tick and a `ConnectionPolicy` state machine.
- The collector moves off the tick path. `CloudService` and `MQTTClient` lose `@unchecked Sendable` and the GCD queues.
- `Monitor` becomes a thin `@MainActor` facade that forwards the coordinator's `TickResult` to its existing `@Published` properties, so **views are unchanged**.
- Package targets switch to the Swift 6 language mode.
- **Tests:** `ConnectionPolicy` table tests, coordinator with fake sources (no re-entrancy: `writeProperties` during a tick results in exactly one extra tick), MQTT session with a scripted fake broker (`MQTTPacket` fixtures already exist), wake handling.
- **Risk:** the cloud path is hard to test against the real broker. Run a beta channel via Sparkle (`sparkle:channel`) for one cycle.

### Phase 3: Observation and view models (M, low-medium risk)

- Replace `Monitor` with `@Observable` `LiveModel`, `SettingsStore`, `ConnectionModel` and `HistoryModel`. Use `.environment(...)` injection and `@Bindable` in Settings.
- Single `WeatherService` and `DeviceDiscovery` (`NWBrowser`) instances owned by the environment (W10).
- Design tokens (colours, spacing) in one `Theme`, ready for the designer.
- `WindowCoordinator` replaces `WindowPolicy`, including Settings.
- App target moves to Swift 6 with `MainActor` default isolation.
- **Tests:**
  - view-model unit tests (formatting, staleness, partial);
  - a **render-count test**: a debug-only `Self._printChanges()`-style counter via a `@MainActor` probe asserting that the `MenuBarLabel` body does not re-evaluate on a sparkline-only change;
  - snapshot tests (section 5) for the menu panel in 6 states.
- This is the phase where the designer's new UI lands, view by view, on top of stable models.

### Phase 4: system integration (M, low risk)

- URL scheme, `DeepLinkRouter`, `widgetURL`/`Link`, `AppIntentConfiguration` widget (device picker).
- Read and navigation App Intents plus `AppShortcutsProvider`.
- Notification delegate, categories, actions, thread ids.
- `Logger`/`OSSignposter` everywhere, "Copy diagnostics".
- Accessibility pass: chart descriptors, labels on custom views, reduce motion, animation pausing.
- `InfoPlist.xcstrings`.
- **Tests:** intent `perform()` unit tests with injected dependencies, URL routing table tests, notification action routing, Accessibility Inspector audit (manual) plus XCUITest `performAccessibilityAudit()` (Xcode 15+, macOS 14) on each window.

### Phase 5: OS 15 decision, control intents (S-M, medium risk)

- If the baseline moves to 15: `defaultLaunchBehavior(.suppressed)`, `restorationBehavior(.disabled)`, `IndexedEntity` for days and devices, `LinePlot` for the forecast.
- Write intents with `requestConfirmation`, local mode only, in-process.
- **Tests:** a confirmation-refused path and a cloud-mode refusal.

### Phase 6: macOS 26 extras (S, low risk, optional)

- `ControlWidget` "Solar now", explicit glass surfaces through the `adaptiveGlass` helper, `SnippetIntent` for "Production today".

**Not in scope:** SceneKit to RealityKit for SunRoad (separate project), and SwiftData (see 2.5).

---

## 5. Technical excellence markers

| Area | Target | How it is measured |
|---|---|---|
| Launch | Menu-bar item visible < 300 ms after login; first live value < 1 tick + network RTT | `OSSignposter` `launch` interval; Instruments App Launch; XCTest `XCTApplicationLaunchMetric` |
| Idle CPU (panel closed) | < 0.3 % average at 5 s poll; zero main-thread work besides publishing a `TickResult` | Activity Monitor "Energy Impact" ≤ 1.0 average; Instruments Time Profiler over 10 min |
| Tick cost | ≤ 5 ms CPU per tick, main-thread portion ≤ 1 ms | Signpost `tick` histogram |
| History window | Year view render ≤ 16 ms after first load; **0 disk reads per poll** | Signpost `history.query`; File Activity instrument |
| Disk writes | ≤ 1 write/min steady state (store flush) vs ~3-5 writes/5 s today | `fs_usage -w -f filesys` filtered on the app |
| Animations | 0 frames when window not key/occluded or reduce motion on; ≤ 30 fps otherwise | Core Animation FPS instrument; `TimelineView` paused flags |
| Polling energy | Adaptive cadence: 5 s while a window or panel is visible, 15-30 s when only the menu bar shows, 60 s at night when the sun is below the horizon (SunCalc already present) and SOC is stable | **Coupled** to `maxDt = pollInterval*3` (Monitor.swift:918) and watchdog thresholds. These must derive from the *effective* cadence, with tests before enabling. Default stays 5 s until the integration error is measured (compare Wh vs the collector over a week) |
| Wake/network | Recover within 5 s of network availability using `NWPathMonitor` instead of a fixed 3 s sleep | Signpost `wake.recovered` |
| Memory | < 60 MB resident with all windows closed | `footprint` / Instruments Allocations |
| Accessibility | 0 issues from `XCUIApplication.performAccessibilityAudit()` on all windows; full VoiceOver pass; Audio Graphs on every chart; Dynamic Type not applicable on macOS, but test with "Larger text" in Accessibility › Display | UI test in CI |
| UI tests | Smoke: open each window from the panel, settings round-trip, deep link routing | XCUITest with a `--uitest-fake-sources` launch argument injecting fixture sources (no hardware) |
| Snapshot tests | Panel (no data / live / stale / partial / offline / multi-device), Dashboard flow (schematic and Sankey), widget families × light/dark | `ImageRenderer`-based snapshots (already used for `DashboardContent`, DashboardView.swift:17-19), so no third-party dependency; golden PNGs per appearance; perceptual tolerance |
| Concurrency | Swift 6 mode, zero `@unchecked Sendable`, zero `assumeIsolated`, Thread Sanitizer job in CI | CI matrix: `-enableThreadSanitizer YES` test run |
| Test coverage | ≥ 85 % on `ZendureCore`, ≥ 70 % on view models; all P0 invariants tested | `xcodebuild -enableCodeCoverage YES` + `xccov` report in CI |
| Release hygiene | Sparkle started at launch; `minimumSystemVersion` in appcast; reproducible XcodeGen | Post-release Sparkle update check from N-1 (existing checklist) |
| Privacy | Logs redact hosts, serials and tokens; Privacy Manifest (`PrivacyInfo.xcprivacy`) declaring UserDefaults required-reason API usage | Review checklist |

---

## Trade-offs

| Option | Pros | Cons |
|---|---|---|
| Strangler refactor (proposed) | Shippable at each phase; behaviour pinned by tests; designer can land UI in phase 3 on stable models | Longer total path; a temporary facade `Monitor` lives through phases 1-2 |
| Big-bang rewrite | Clean slate, faster to "look" new | High risk of losing the many incident-driven rules (fallback, takeover, retention, migration); no shippable midpoint |
| File-based `EnergyStore` (proposed) | Matches the data shape; downgrade-friendly; precedent in `HistoryCache`; no OS bump | Hand-written querying and indexing; no free sync |
| SwiftData | Query layer, potential CloudKit sync | `#Index` needs 15; one-way migrations; App Group and widget complexity; Swift 6 friction with `ModelContext` |
| Stay on macOS 14 | Widest audience; nothing structural needs more | Window launch and restoration control and Spotlight entities need workarounds or availability gates |
| Raise to 15 | Clean window behaviour, Spotlight, `LinePlot`, `Mutex` | Drops Sonoma users |
| Raise to 26 | No availability branches for glass; Controls | Drops 14 and 15 users; too early for a utility app |

### Steelman against the favoured direction
"Monitor is ugly, but it works, it is commented in detail, and its rules are incident-hardened. Splitting it into four actors and a coordinator adds indirection and new failure modes (actor re-entrancy, stream lifetimes) for a single-developer app, and the redesign is visual."

**Answer:** the visual redesign *needs* phases 0, 1 and 3 regardless:

- per-property observation;
- no I/O in `body`;
- view models the designer can target.

Phase 2 (actors) is the only part whose value is mostly engineering quality. It can be deferred after phase 3 if time is short. The characterization tests from phase 0 are what make either order safe.

**Tension that remains:** adaptive polling saves energy but changes integration accuracy and watchdog timing. It must be measured, not assumed.

---

## References (evidence)

- `Sources/ZendureMonitorApp.swift:5-6` — two root ObservableObjects; `:9-41` scenes; `:48-64` WindowPolicy; `:108` tinted icon with nil a11y description
- `Sources/Monitor.swift:51-257` — ~40 @Published including settings with `didSet` persistence
- `Sources/Monitor.swift:285-365` — init does migration, loading, notifications authorization, wake observer
- `Sources/Monitor.swift:397-489` — poll loop and `refresh()`
- `Sources/Monitor.swift:453-454` — CT and collector awaited inside the poll
- `Sources/Monitor.swift:586-596`, `:363` — callback bridging with `MainActor.assumeIsolated`
- `Sources/Monitor.swift:669-743` — auto-switch probe, parallel local reads, fallback stickiness
- `Sources/Monitor.swift:753-770` — `writeProperties` (`[String: Any]`, re-entrant `refresh()`)
- `Sources/Monitor.swift:774-791` — widget snapshot plus `reloadAllTimelines` throttle
- `Sources/Monitor.swift:858-905` — collector merge
- `Sources/Monitor.swift:909-981` — energy integration plus per-poll UserDefaults writes
- `Sources/Monitor.swift:984-1003`, `:1129-1134`, `:1196-1209` — full `dictionaryRepresentation()` scans and retention
- `Sources/Monitor.swift:1083-1091` — notifications without category or actions
- `Sources/Monitor.swift:1160-1173` — `dayTotals(for:)` decoding per day
- `Sources/PeriodTotalsView.swift:24` — `dayTotals` called from `body`
- `Sources/DayCurvesView.swift:11,33,100,196` — duplicate WeatherService; I/O in body
- `Sources/SunRoad/SunRoadView.swift:13,33` — duplicate WeatherService; 60 s Timer
- `Sources/SettingsView.swift:36,209` — duplicate DeviceDiscovery
- `Sources/Components/SankeyFlowView.swift:409`, `Sources/Components/EnergyFlowView.swift:162` — 30 fps TimelineViews
- `Sources/Components/MetricCard.swift:27,64,71` — direct UserDefaults; only accessibility modifier in the app
- `Sources/Cloud/CloudService.swift:10,41-42,134-135,175-178,210-212,242-251` — GCD and unchecked Sendable, races, deadlock note
- `Sources/Cloud/MQTTClient.swift:11,26,37-43` — queue-confined client with callbacks
- `Sources/Cloud/HistoryService.swift:77-83,204-242` — Keychain decode on access; exchange log
- `Sources/Cloud/EnergyHistory.swift:12-20,48-81` — 4th day formatter; file cache precedent
- `Packages/ZendureCore/Sources/ZendureCore/WidgetSnapshot.swift` (`WidgetSnapshotStore`) — App Group hand-off
- `ZendureWidget/ZendureWidget.swift:32-42,89-104` — StaticConfiguration, no widgetURL, WidgetFormat duplicate
- `Sources/Updater.swift:4-16`, `Sources/MenuView.swift:340` — lazy Sparkle controller
- `ZendureMonitor.entitlements`, `ZendureWidget/ZendureWidget.entitlements` — unsandboxed app, sandboxed widget without network
- `project.yml` — Swift 5.9, macOS 14, explicit test file list, French-only usage strings
- `.github/workflows/ci.yml` — build and test only
- Apple docs JSON (developer.apple.com/tutorials/data/documentation/…), checked 2026-12-02, for every [verified] availability above
