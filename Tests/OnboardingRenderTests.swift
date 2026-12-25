import AppKit
import SwiftUI
import XCTest
import ZendureCore

/// Rendu PNG de la feuille de bienvenue, hors CI : ignoré sauf si
/// RENDER_ONBOARDING=1. RENDER_DIR désigne le dossier de sortie.
/// Aucun accès aux vrais réglages ni au trousseau : suite UserDefaults jetable,
/// identifiants factices, aucun réseau, aucune boucle de Monitor.
@MainActor
final class OnboardingRenderTests: XCTestCase {

    func testRenderOnboardingSheet() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let suite = "test-onboarding-render-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let monitor = Monitor(defaults: defaults,
                              transport: MonitorBehaviourTests.FakeTransport(),
                              notifier: MonitorBehaviourTests.FakeNotifier(),
                              widgets: MonitorBehaviourTests.FakeWidgets(),
                              credentials: MonitorBehaviourTests.FakeCredentials(),
                              startLoops: false)

        for step in 0..<3 {
            for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let root = OnboardingSheet(startingStep: step)
                    .environmentObject(monitor)
                    .defaultAppStorage(defaults)
                    .background(Color(nsColor: .windowBackgroundColor))
                try render(root, appearance: appearance, to: "\(dir)/onboarding-step\(step + 1)-\(name).png")
            }
        }
    }

    /// Réglage Smart CT en mode « Via Home Assistant » (jeton enregistré).
    func testRenderSmartCTViaHomeAssistant() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let suite = "test-ct-render-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set("homeAssistant", forKey: "ctSource")
        defaults.set("http://homeassistant.local:8123", forKey: "homeAssistantURL")
        let credentials = MonitorBehaviourTests.FakeCredentials()
        credentials.save("tok", account: KeychainHelper.homeAssistantTokenAccount)
        let monitor = Monitor(defaults: defaults,
                              transport: MonitorBehaviourTests.FakeTransport(),
                              notifier: MonitorBehaviourTests.FakeNotifier(),
                              widgets: MonitorBehaviourTests.FakeWidgets(),
                              credentials: credentials,
                              startLoops: false)
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let root = Form {
                Section("Compteur Smart CT (optionnel)") { SmartCTControls() }
            }
            .formStyle(.grouped)
            .frame(width: 560, height: 420)
            .environmentObject(monitor)
            .background(Color(nsColor: .windowBackgroundColor))
            try render(root, appearance: appearance, to: "\(dir)/smartct-ha-\(name).png")
        }
    }

    /// Réglages → Connexion avec un collecteur et un jeton enregistré.
    func testRenderCollectorToken() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let suite = "test-collector-render-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set("raspberrypi.local:8897", forKey: "historyServer")
        defaults.set("connection", forKey: "settingsPane")
        defaults.set(true, forKey: "connectionOptionsExpanded")
        let credentials = MonitorBehaviourTests.FakeCredentials()
        credentials.save("tok", account: KeychainHelper.collectorTokenAccount)
        let monitor = Monitor(defaults: defaults,
                              transport: MonitorBehaviourTests.FakeTransport(),
                              notifier: MonitorBehaviourTests.FakeNotifier(),
                              widgets: MonitorBehaviourTests.FakeWidgets(),
                              credentials: credentials,
                              startLoops: false)
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let root = SettingsView()
                .environmentObject(monitor)
                .defaultAppStorage(defaults)
                .frame(height: 900)
                .background(Color(nsColor: .windowBackgroundColor))
            try render(root, appearance: appearance, to: "\(dir)/settings-collector-\(name).png")
        }
    }

    /// Panneau de la barre des menus (MenuBarExtra), alimenté par un transport factice :
    /// deux SolarFlow (~600 W solaire, SOC ~75 %) et un Smart CT qui soutire un peu.
    func testRenderMenuBarPanel() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let suite = "test-panel-render-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set(["sf-a.local", "sf-b.local"], forKey: "deviceHosts")
        defaults.set("ct.local", forKey: "ctHost")

        func url(_ host: String) -> String { "http://\(host)/properties/report" }
        func report(sn: String, solar: Int, home: Int, soc: Int, pack: Int) -> String {
            #"{"sn":"\#(sn)","properties":{"solarInputPower":\#(solar),"outputHomePower":\#(home),"electricLevel":\#(soc),"outputPackPower":\#(pack),"packInputPower":0,"gridInputPower":0}}"#
        }
        let transport = MonitorBehaviourTests.FakeTransport()
        transport.set(url("sf-a.local"), json: report(sn: "SN-A", solar: 320, home: 250, soc: 76, pack: 60))
        transport.set(url("sf-b.local"), json: report(sn: "SN-B", solar: 280, home: 230, soc: 74, pack: 40))
        transport.set(url("ct.local"), json: #"{"a_aprt_power":40,"b_aprt_power":30,"c_aprt_power":50,"total_power":120}"#)

        let monitor = Monitor(defaults: defaults, transport: transport,
                              notifier: MonitorBehaviourTests.FakeNotifier(),
                              widgets: MonitorBehaviourTests.FakeWidgets(),
                              credentials: MonitorBehaviourTests.FakeCredentials(),
                              startLoops: false)
        await monitor.refresh()
        XCTAssertNotNil(monitor.state, "le panneau doit avoir des données")
        XCTAssertNotNil(monitor.ctReport)

        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let root = MenuView()
                .environmentObject(monitor)
                .defaultAppStorage(defaults)
                .background(Color(nsColor: .windowBackgroundColor))
            try render(root, appearance: appearance, to: "\(dir)/panel-\(name).png")
        }
    }

    /// Sankey en injection (sortie 580 W, Smart CT −352 W) avec quatre packs :
    /// le ruban Maison doit porter 228 W, l'injection son propre nœud, et les
    /// pastilles de SOC ne jamais se couper.
    func testRenderSankeyWhileExporting() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        var state = DeviceState()
        state.solarInputPower = 580
        state.outputHomePower = 580
        state.electricLevel = 100
        for (packCount, width) in [(4, 800.0), (4, 520.0), (3, 520.0), (6, 520.0)] {
            state.packs = (1...packCount).map { PackInfo(serialNumber: "P\($0)", socLevel: 100) }
            for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let root = SankeyFlowView(state: state, ctTotalPower: -352)
                    .frame(width: width, height: 300)
                    .padding()
                    .background(Color(nsColor: .windowBackgroundColor))
                try render(root, appearance: appearance, to: "\(dir)/sankey-export-\(packCount)p-\(Int(width))-\(name).png")
            }
        }
    }

    /// Courbe « Niveau de batterie » survolée : la bulle lit le % et les kWh
    /// (capacité de deux SolarFlow 2400 Pro + AB3000L, 10,56 kWh).
    func testRenderSocChartWithKilowattHours() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let day = "2026-12-07"
        let midnight = try XCTUnwrap(Monitor.date(fromDayKey: day))
        let soc: [Double?] = (0..<DayCurves.bucketCount).map { i in
            let h = Double(i) / 12
            return h < 9 ? 60 - h * 3 : min(100, 33 + (h - 9) * 14)
        }
        let capacity = try XCTUnwrap(BatteryPack.totalCapacityWh(packTypes: [500, 350, 500, 350]))
        let hover = HoverState()
        hover.date = midnight.addingTimeInterval(11 * 3600)
        let root = DayCurveChart(day: day, runs: [soc], title: "Niveau de batterie",
                                 color: .green, unit: "%", fixedDomain: 0...100,
                                 capacityWh: capacity, hover: hover)
            .frame(width: 600)
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
        try render(root, appearance: .darkAqua, to: "\(dir)/soc-kwh-dark.png")
    }

    /// Changements d'heure (23 et 25 h) : production maximale à 14:00, heure survolée.
    func testRenderClockChangeDays() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let solar: [Double?] = (0..<DayCurves.bucketCount).map { bucket -> Double? in
            let hour = Double(bucket) / 12
            let distance: Double = abs(hour - 14)
            return max(0, 1 - distance / 5) * 1.8
        }
        for (day, elapsed) in [("2026-03-29", 13.0), ("2026-10-25", 15.0)] {
            let axis = DayAxis(day: day)
            let hover = HoverState()
            hover.date = axis.midnight.addingTimeInterval(elapsed * 3600)
            let root = DayCurveChart(day: day, runs: DayCurvesView.runs(solar, on: axis), title: "Production solaire",
                                     color: .orange, unit: "kW", hover: hover)
                .frame(width: 600)
                .padding()
                .background(Color(nsColor: .windowBackgroundColor))
            try render(root, appearance: .darkAqua, to: "\(dir)/clock-change-\(day).png")
        }
    }

    /// Mois avec des jours mesurés à moitié (barres claires) et des jours sans mesure.
    func testRenderPartialDays() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let anchor = try XCTUnwrap(Monitor.date(fromDayKey: "2026-11-15"))
        var totals: [String: DayTotals] = [:]
        for (index, key) in PeriodCalendar.dayKeys(.month, containing: anchor).enumerated() where index % 9 != 3 {
            let isPartial = index % 6 == 1
            totals[key] = DayTotals(day: key, solarWh: 0, homeWh: isPartial ? 3500 : 7000 + Double(index % 5) * 300,
                                    chargedWh: 0, dischargedWh: 0, gridToHomeWh: 0,
                                    homeSlots: isPartial ? 140 : 288, gridSamples: 0)
        }
        let root = PeriodBarChart(kind: .month, bars: PeriodCalendar.bars(.month, containing: anchor, totals: totals),
                                  title: "Consommation", series: [
                                      .init(name: "total", label: "Consommation", color: .blue) { $0.homeWh },
                                  ])
            .frame(width: 600)
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
        try render(root, appearance: .darkAqua, to: "\(dir)/partial-days-dark.png")
        try render(root, appearance: .aqua, to: "\(dir)/partial-days-light.png")
    }

    /// Projections : solaire prévu et consommation type sur 24 h glissantes,
    /// puis niveau projeté avec réserve et plafond, survolés à 13:00.
    func testRenderProjectionCharts() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let start = try XCTUnwrap(Monitor.date(fromDayKey: "2026-12-07")).addingTimeInterval(10 * 3600)
        let quarters = (0..<96).map { start.addingTimeInterval(Double($0) * 900) }
        func hour(_ date: Date) -> Double {
            Calendar.current.dateComponents([.hour, .minute], from: date).hour.map(Double.init)! +
                Double(Calendar.current.component(.minute, from: date)) / 60
        }
        let solar = quarters.map { ChartPoint(date: $0, value: max(0, 2.3 * sin((hour($0) - 8.5) / 8 * .pi))) }
        let home = quarters.map { ChartPoint(date: $0, value: (4...6).contains(hour($0)) ? 1.1 : 0.3) }
        var level = 62.0
        let levels = zip(solar, home).map { s, h -> ChartPoint in
            level = min(100, max(10, level + (s.value - h.value) * 250 / 100))
            return ChartPoint(date: s.date, value: level)
        }
        let hover = HoverState()
        hover.date = start.addingTimeInterval(3 * 3600)
        let domain = start...start.addingTimeInterval(24 * 3600)
        let root = VStack(spacing: 24) {
            ProjectionChart(series: [.init(name: "Solaire prévu", color: .orange, points: solar, filled: true),
                                     .init(name: "Consommation type", color: .blue, points: home, filled: false)],
                            domain: domain, unit: "kW", title: "Production et consommation", hover: hover)
            ProjectionChart(series: [.init(name: "Niveau projeté", color: .green, points: levels, filled: true)],
                            domain: domain, unit: "%", fixedDomain: 0...100,
                            rules: [.init(value: 10, label: "Réserve"), .init(value: 100, label: "Plafond")],
                            title: "Niveau projeté", hover: hover)
        }
            .frame(width: 600)
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
        try render(root, appearance: .darkAqua, to: "\(dir)/projections-dark.png")

        // Flux et bilan, simulés par le moteur réel sur les mêmes courbes.
        let battery = EnergyForecast.Battery(level: 62, floor: 10, ceiling: 100, outputLimit: 800)
        let steps = EnergyForecast.simulate(
            battery: battery, calibration: .init(capacityWh: 10_000),
            solar: solar.map { SolarForecast.Point(date: $0.date, watts: $0.value * 1000) },
            load: { date in home.first { $0.date == date }.map { $0.value * 1000 } })
        let flows = VStack(alignment: .leading, spacing: 12) {
            FlowChart(steps: steps, domain: domain, hover: hover)
            FlowLegend()
            BalanceBars(balance: EnergyForecast.balance(steps))
            HStack {
                RatioGauge(value: EnergyForecast.balance(steps).selfSufficiency, tint: .green)
                RatioGauge(value: EnergyForecast.balance(steps).selfConsumption, tint: .orange)
            }
        }
            .frame(width: 700)
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
        try render(flows, appearance: .darkAqua, to: "\(dir)/projection-flows-dark.png")
    }

    private func render<V: View>(_ view: V, appearance: NSAppearance.Name, to path: String) throws {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path))
    }
}
