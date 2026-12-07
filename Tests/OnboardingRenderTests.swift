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
        let root = DayCurveChart(day: day, runs: [soc], title: "Niveau de batterie",
                                 color: .green, unit: "%", fixedDomain: 0...100,
                                 secondaryValue: { Format.kilowattHours(BatteryPack.storedWh(percent: $0, capacityWh: capacity)) },
                                 hover: .constant(midnight.addingTimeInterval(11 * 3600)))
            .frame(width: 600)
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
        try render(root, appearance: .darkAqua, to: "\(dir)/soc-kwh-dark.png")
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
