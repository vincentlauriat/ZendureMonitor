import SwiftUI
import SceneKit
import ZendureCore

extension Date {
    /// Demo clock: DEMO_HOUR (decimal local hour) of today, then running.
    static let demoOffset: TimeInterval = {
        let hour = Double(ProcessInfo.processInfo.environment["DEMO_HOUR"] ?? "") ?? 11.17
        let real = Date(timeIntervalSinceNow: 0)
        return Calendar.current.startOfDay(for: real).addingTimeInterval(hour * 3600).timeIntervalSince(real)
    }()
    static var demoNow: Date { Date(timeIntervalSinceNow: demoOffset) }
}

/// Synthetic but coherent house: 3 kWp, 5.76 kWh battery, Smart CT.
final class DemoHouse: @unchecked Sendable {
    static let shared = DemoHouse()
    static let latitude = 42.6886, longitude = 2.8700
    static let arrays = [PanelArray(name: "", peakWatts: 3000, azimuth: 180, tilt: 25)]
    var days: [String: DayCurves] = [:]
    var last = (solar: 0.0, home: 0.0, battery: 0.0, soc: 50.0, grid: 0.0)

    private func noise(_ n: Int) -> Double { let x = sin(Double(n) * 12.9898) * 43758.5453; return x - x.rounded(.down) }

    private func home(_ bucket: Int, _ day: Int) -> Double {
        let h = Double(bucket) / 12
        func bump(_ c: Double, _ w: Double, _ a: Double) -> Double { a * exp(-pow((h - c) / w, 2)) }
        let shift = noise(day) * 0.5
        var w = 170 + bump(7.4 + shift, 0.8, 330) + bump(12.4 + shift, 0.7, 420) + bump(19.6 + shift, 1.5, 560) + bump(21.5, 1, 160)
        w += (noise(bucket / 3 + day * 400) - 0.5) * 90
        if noise(bucket / 2 + day * 777) > 0.985 { w += 700 }
        return max(w, 110)
    }

    func build(clouds: [Int: Double], now: Date) {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        var soc = 46.0
        for back in stride(from: 14, through: 0, by: -1) {
            let midnight = calendar.date(byAdding: .day, value: -back, to: today)!
            let key = DayKey.string(from: midnight)
            var curves = DayCurves(day: key)
            for bucket in 0..<288 {
                let date = midnight.addingTimeInterval(Double(bucket) * 300 + 150)
                guard date <= now else { break }
                let sun = SunCalc.compute(at: date, latitude: Self.latitude, longitude: Self.longitude)
                let c0 = clouds[Int(date.timeIntervalSince1970 / 3600)] ?? 30
                var solar = SolarGeometry.clearSkyWatts(for: Self.arrays, sunElevation: sun.elevation, sunAzimuth: sun.azimuth) * EnergyMath.cloudFactor(coverPercent: c0) * 1.04
                solar *= 1 - (0.02 + 0.22 * min(c0, 100 - c0) / 50) * noise(bucket + back * 999)
                solar = max(solar, 0).rounded()
                let load = home(bucket, back).rounded()
                var battery = min(max(load - solar, -2400), 800)
                if battery > 0, soc <= 10 { battery = 0 }
                if battery < 0, soc >= 100 { battery = 0; solar = min(solar, load) }
                soc = min(max(soc - battery / 12 / 5760 * 100 * (battery > 0 ? 1.06 : 0.94), 10), 100)
                let grid = max(load - solar - battery, 0)
                curves.ingest(.init(solar: solar, home: load, battery: battery, soc: soc.rounded(), gridToHome: grid),
                              at: date, minuteOfDay: bucket * 5, maxDt: 600)
                last = (solar, load, battery, soc.rounded(), grid)
            }
            days[key] = curves
        }
    }
}

struct PreviewTransport: HTTPTransport {
    func data(from url: URL) async throws -> (Data, URLResponse) {
        let l = DemoHouse.shared.last
        let json: String
        if url.host == "smart-ct.local" {
            json = "{\"total_power\":\(Int(l.grid)),\"a_aprt_power\":\(Int(l.grid))}"
        } else {
            let out = Int(l.home - l.grid), charge = Int(max(-l.battery, 0)), discharge = Int(max(l.battery, 0)), s = Int(l.solar)
            json = """
            {"sn":"DEMO-SF2400","product":"solarFlow2400Pro","properties":{"solarInputPower":\(s),"solarPower1":\(s * 52 / 100),"solarPower2":\(s - s * 52 / 100),"outputHomePower":\(out),"electricLevel":\(Int(l.soc)),"outputPackPower":\(charge),"packInputPower":\(discharge),"gridInputPower":0,"hyperTmp":3031,"socSet":1000,"minSoc":100,"outputLimit":800,"inputLimit":800,"rssi":-52,"acMode":2},
            "packData":[{"sn":"PACK-1","packType":500,"socLevel":\(Int(l.soc)),"maxTemp":2951,"power":\((charge + discharge) / 2)},{"sn":"PACK-2","packType":500,"socLevel":\(Int(l.soc) - 1),"maxTemp":2961,"power":\((charge + discharge) / 2)}]}
            """
        }
        return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url, request.httpMethod == nil || request.httpMethod == "GET" else { throw URLError(.cannotConnectToHost) }
        return try await data(from: url)
    }
}
struct SilentNotifier: Notifier {
    func add(identifier: String, title: String, body: String) {}
    func requestAuthorization() {}
    func fetchAuthorizationDenied(_ completion: @escaping (Bool) -> Void) { completion(false) }
}
struct SilentWidgets: WidgetReloader {
    func writeSnapshot(_ snapshot: WidgetSnapshot) {}
    func reloadAllTimelines() {}
}
struct NoCredentials: CredentialStore {
    func read(account: String) -> String? { nil }
    func save(_ value: String, account: String) {}
    func delete(account: String) {}
}

/// Windows drawn as active although the preview stays in the background.
extension NSWindow {
    @objc func demoActive() -> Bool { true }
    static func drawActive() {
        guard let yes = class_getInstanceMethod(NSWindow.self, #selector(demoActive)) else { return }
        for name in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance", "_hasActiveAppearance", "_hasActiveControls", "_hasKeyAppearance", "_hasMainAppearance"] {
            if let m = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(name)) { method_setImplementation(m, method_getImplementation(yes)) }
        }
    }
}
extension Notification.Name { static let openPanel = Notification.Name("demo.panel") }
struct OpenPanel: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Color.clear.onReceive(NotificationCenter.default.publisher(for: .openPanel)) { _ in openWindow(id: "panel") } }
}

@main
struct PreviewApp: App {
    @StateObject private var monitor: Monitor
    @StateObject private var history = HistoryService()
    @StateObject private var projections: ProjectionService
    init() {
        NSWindow.drawActive()
        let env = ProcessInfo.processInfo.environment
        var clouds: [Int: Double] = [:]
        if let p = env["DEMO_CLOUDS"], let d = try? Data(contentsOf: URL(fileURLWithPath: p)),
           let j = try? JSONDecoder().decode([String: Double].self, from: d) { for (k, v) in j { clouds[Int(k)!] = v } }
        DemoHouse.shared.build(clouds: clouds, now: Date.demoNow)
        // Written before the app reads its store.
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ZendurePreview/energy")
        let todayKey = DayKey.string(from: Date.demoNow)
        for (month, days) in Dictionary(grouping: DemoHouse.shared.days, by: { String($0.key.prefix(7)) }) {
            let file = EnergyStore.MonthFile(schemaVersion: EnergyStore.schemaVersion, month: month,
                days: Dictionary(uniqueKeysWithValues: days.map { ($0.key, EnergyStore.DayRecord(curves: $0.value, solarWh: $0.value.solarWh)) }))
            let dir = root.appendingPathComponent(String(month.prefix(4)))
            try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try! JSONEncoder().encode(file).write(to: dir.appendingPathComponent(month + ".json"))
        }
        let u = UserDefaults.standard
        if let t = DemoHouse.shared.days[todayKey] {
            for (k, v) in ["energyWh": t.solarWh, "storedWh": t.chargedWh, "gridWh": 0, "peakW": t.solar.means.compactMap { $0 }.max() ?? 0, "homePeakW": t.home.means.compactMap { $0 }.max() ?? 0] { u.set(v, forKey: "\(k)-\(todayKey)") }
            u.set(try! JSONEncoder().encode(t), forKey: "dayCurves-\(todayKey)")
            u.set(t.solar.means.map { $0 ?? 0 }, forKey: "solarCurve-\(todayKey)")
            u.set(t.home.means.map { $0 ?? 0 }, forKey: "homeCurve-\(todayKey)")
        }
        let m = Monitor(transport: PreviewTransport(), notifier: SilentNotifier(), widgets: SilentWidgets(), credentials: NoCredentials())
        _monitor = StateObject(wrappedValue: m)
        let p = ProjectionService(monitor: m); p.start()
        _projections = StateObject(wrappedValue: p)
    }
    var body: some Scene {
        Window("Zendure Monitor", id: MainNavigation.windowID) {
            MainWindowView().background(OpenPanel()).environmentObject(monitor).environmentObject(history).environmentObject(projections)
                .task { await commands() }
        }
        .defaultSize(width: 1040, height: 720)
        Window("Panel", id: "panel") { MenuView().environmentObject(monitor).environment(\.appearsActive, true).fixedSize().background(Color(nsColor: .windowBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)) }
            .windowStyle(.plain).windowResizability(.contentSize).defaultLaunchBehavior(.presented)
    }
    private func commands() async {
        guard let path = ProcessInfo.processInfo.environment["PREVIEW_CMD"] else { return }
        var done = 0
        while !Task.isCancelled {
            let lines = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            while done < lines.count {
                let parts = lines[done].split(separator: " ").map(String.init); done += 1
                switch parts[0] {
                case "section": if let s = MainSection(rawValue: parts[1]) { MainNavigation.shared.section = s }
                case "sun":
                    let d = Calendar.current.startOfDay(for: .demoNow).addingTimeInterval((Double(parts[1])! * 24 + Double(parts[2])!) * 3600)
                    MainNavigation.shared.sunDate = d; MainNavigation.shared.section = .sun
                case "frame":
                    guard let win = NSApp.windows.first(where: { $0.title != "Panel" && $0.isVisible }), let root = win.contentView?.superview ?? win.contentView else { break }
                    func find(_ v: NSView) -> SCNView? { (v as? SCNView) ?? v.subviews.lazy.compactMap(find).first }
                    if let scn = find(root) {
                        let img = scn.snapshot()
                        if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1] + "-3d.png")) }
                    }
                    if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                        root.cacheDisplay(in: root.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1] + "-ui.png"))
                    }
                    print("framed", parts[1])
                case "panel": NotificationCenter.default.post(name: .openPanel, object: nil)
                case "look": NSApp.appearance = NSAppearance(named: parts[1] == "light" ? .aqua : .darkAqua)
                case "size": NSApp.windows.first { $0.title != "Panel" && $0.isVisible }?.setContentSize(NSSize(width: Double(parts[1])!, height: Double(parts[2])!))
                case "info": print("gain", projections.snapshot?.correction.gain ?? -1, "state", String(describing: monitor.state?.solarInputPower), "today", monitor.energyTodayWh)
                case "window": for w in NSApp.windows where w.isVisible { print("window", w.windowNumber, w.title, w.frame.size) }
                default: break
                }
                fflush(stdout)
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
    }
}
