import SwiftUI
import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

/// Rendus hors écran des sections, écrits dans TEST_RUNNER_RENDER_DIR quand il
/// est défini (vérification visuelle sans simulateur affiché). Les `List`
/// (UIKit) ne se rendent pas hors écran : Appareils se vérifie sur l'appareil.
@MainActor
final class PhoneRenderTests: XCTestCase {
    private func render<V: View>(_ view: V, size: CGSize, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else {
            throw XCTSkip("RENDER_DIR non défini")
        }
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height)
            .background(Color(uiColor: .systemBackground)))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        let data = try XCTUnwrap(image.pngData())
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func demoModel() async -> NowModel {
        let name = "render-\(UUID().uuidString)"
        let model = NowModel(defaults: UserDefaults(suiteName: name)!, tokens: MemoryTokens().store)
        model.server = NowModel.demoServer
        await model.refresh()
        return model
    }

    private func measures(_ period: MeasuresScreen.Period, day: Date, curves: DayCurves? = nil,
                          totals: [String: DayTotals]? = nil, forecast: TodayForecast? = nil, note: String? = nil,
                          size: CGSize, touch: TouchedTime = TouchedTime()) -> MeasuresContent {
        MeasuresContent(period: .constant(period), anchor: .constant(day), curves: curves, totals: totals,
                        isLoaded: true, forecast: forecast, forecastNote: note, capacityWh: 9600,
                        size: size, scrolls: false, touch: touch)
    }

    /// Compte Zendure : ni consommation, ni réseau, ni autosuffisance.
    func testRenderAccount() throws {
        let day = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let curves = try XCTUnwrap(DemoData.measuredDay(DayKey.string(from: day)))
        let days = MeasuresRange(period: .week, anchor: day).days
        let totals = Dictionary(uniqueKeysWithValues: DemoData.totals(days: days).map { ($0.day, $0) })
        func content(_ period: MeasuresScreen.Period, hidden: Set<ZendureAppAPI.Quantity>, height: CGFloat) -> some View {
            MeasuresContent(period: .constant(period), anchor: .constant(day), curves: curves, totals: totals,
                            hidden: hidden, wholeHome: false, silenceNote: MeasuresScreen.silence(1), isLoaded: true,
                            size: CGSize(width: 382, height: height), scrolls: false)
        }
        try render(content(.day, hidden: [], height: 1500), size: CGSize(width: 382, height: 1500), name: "account-day")
        try render(content(.week, hidden: [.solar], height: 1250), size: CGSize(width: 382, height: 1250), name: "account-week")
        var now = DemoData.now
        now.gridIn = 120
        let figures = VStack(spacing: 16) {
            NowFigures(now: now, status: .live, updatedAt: Date(), selfSufficiency: nil, wholeHome: false, silentDevices: 1)
            DayChart(curves: curves, height: 180, wholeHome: false, notes: [DayCards.hiddenCurve])
        }
        try render(figures.padding(), size: CGSize(width: 382, height: 860), name: "account-now")
        try render(TentView(now: now, status: .accountError(ZendureAccount.Failure.signInRequired.localizedDescription), wholeHome: false, silentDevices: 1),
                   size: CGSize(width: 644, height: 382), name: "account-tent")
        let sample = PhoneWidgetSample(now, stale: false, wholeHome: false, silentDevices: 1)
        try render(PhoneWidgetView(entry: PhoneWidgetEntry(date: Date(), content: .sample(sample)), family: .systemMedium).padding(),
                   size: CGSize(width: 338, height: 158), name: "account-widget")
        try render(PhoneWidgetView(entry: PhoneWidgetEntry(date: Date(), content: .sample(sample)), family: .systemSmall).padding(),
                   size: CGSize(width: 158, height: 158), name: "account-widget-small")
    }

    /// Aujourd'hui à 11 h : mesuré, prévision en pointillés, heure touchée.
    func testRenderMeasuresToday() throws {
        let midnight = Calendar.current.startOfDay(for: Date())
        let now = midnight.addingTimeInterval(11 * 3600)
        let day = try XCTUnwrap(DemoData.measuredDay(DayKey.string(from: now), now: now))
        let settings = DemoData.settings()
        let forecast = ProjectionCalculator.result(ProjectionSource(
            now: now, latitude: settings.latitude, longitude: settings.longitude, arrays: settings.arrays,
            hourlyCloud: DemoData.weather(now: now).hourlyCloud, weatherError: nil,
            recentDays: DemoData.recentDays(now: now), todayCurves: day,
            battery: BatteryReading(electricLevel: day.soc.means.compactMap { $0 }.last, batteryCapacityWh: 9600))).today
        XCTAssertTrue(forecast.hasSimulation)
        let closed = CGSize(width: 382, height: 1980)
        try render(measures(.day, day: now, curves: day, forecast: forecast, size: closed), size: closed, name: "measures-today")
        let touch = TouchedTime()
        touch.date = midnight.addingTimeInterval(9.5 * 3600)
        let open = CGSize(width: 867, height: 1080)
        try render(measures(.day, day: now, curves: day, forecast: forecast, size: open, touch: touch),
                   size: open, name: "measures-today-open")
        let large = CGSize(width: 382, height: 3900)
        try render(measures(.day, day: now, curves: day, forecast: forecast, size: large)
            .environment(\.dynamicTypeSize, .accessibility3), size: large, name: "measures-today-ax3")
    }

    /// Jour passé sans Smart CT, avec un trou de deux heures.
    func testRenderMeasuresPastDayWithoutMeter() throws {
        var curves = DayCurves(day: "2026-12-14")
        for minute in stride(from: 0, to: 24 * 60, by: 5) where !(600..<720).contains(minute) {
            let solar = max(0, sin((Double(minute) / 60 - 8) / 9 * .pi)) * 1800
            curves.ingest(.init(solar: solar, home: 420, battery: 420 - solar, soc: 50),
                          at: Date(timeIntervalSince1970: Double(minute) * 60), minuteOfDay: minute, maxDt: 600)
        }
        let size = CGSize(width: 382, height: 1500)
        try render(measures(.day, day: DayKey.date(from: "2026-12-14")!, curves: curves, size: size),
                   size: size, name: "measures-past-no-meter")
    }

    /// Jour mesuré à partir de 6 h, Smart CT muet de 12 h à 16 h : les deux durées sont dites.
    func testRenderMeasuresPartialDay() throws {
        var curves = DayCurves(day: "2026-12-14")
        for minute in stride(from: 6 * 60, to: 24 * 60, by: 5) {
            let solar = max(0, sin((Double(minute) / 60 - 8) / 9 * .pi)) * 1800
            let meter: Double? = (12 * 60..<16 * 60).contains(minute) ? nil : max(0, 420 - solar)
            curves.ingest(.init(solar: solar, home: 420, battery: 0, gridToHome: meter),
                          at: Date(timeIntervalSince1970: Double(minute) * 60), minuteOfDay: minute, maxDt: 600)
        }
        let size = CGSize(width: 382, height: 1900)
        try render(measures(.day, day: DayKey.date(from: "2026-12-14")!, curves: curves, size: size),
                   size: size, name: "measures-partial-day")
    }

    /// Changements d'heure (23 et 25 h) : production maximale à 14:00, heure touchée.
    func testRenderMeasuresClockChangeDays() throws {
        for (key, elapsed) in [("2026-03-29", 13.0), ("2026-10-25", 15.0)] {
            var curves = DayCurves(day: key)
            for minute in stride(from: 0, to: 24 * 60, by: 5) {
                let distance: Double = abs(Double(minute) / 60 - 14)
                let solar: Double = max(0, 1 - distance / 5) * 1800
                curves.ingest(.init(solar: solar, home: 420, battery: 420 - solar, soc: 50),
                              at: Date(timeIntervalSince1970: Double(minute) * 60), minuteOfDay: minute, maxDt: 600)
            }
            let day = try XCTUnwrap(DayKey.date(from: key))
            let touch = TouchedTime()
            touch.date = day.addingTimeInterval(elapsed * 3600)
            let size = CGSize(width: 382, height: 1500)
            try render(measures(.day, day: day, curves: curves, size: size, touch: touch),
                       size: size, name: "measures-clock-change-\(key)")
        }
    }

    func testRenderMeasuresPeriods() throws {
        let anchor = DayKey.date(from: "2026-11-18")!
        let closed = CGSize(width: 382, height: 1800)
        for period in [MeasuresScreen.Period.week, .month, .year] {
            var totals: [String: DayTotals] = [:]
            // Un jour sur neuf manque : un trou, pas un zéro.
            for (index, row) in DemoData.totals(days: MeasuresRange(period: period, anchor: anchor).days).enumerated()
            where index % 9 != 3 { totals[row.day] = row }
            // Et un jour sur six n'est mesuré qu'à moitié : un bâton clair.
            for (index, key) in totals.keys.sorted().enumerated() where index % 6 == 1 {
                totals[key]?.homeSlots = 140
                totals[key]?.matchedSlots = 140
                totals[key]?.solarWh /= 2
                totals[key]?.homeWh /= 2
            }
            try render(measures(period, day: anchor, totals: totals, size: closed), size: closed,
                       name: "measures-\(period.rawValue)")
            if period == .month {
                let open = CGSize(width: 867, height: 1000)
                try render(measures(period, day: anchor, totals: totals, size: open), size: open, name: "measures-month-open")
            }
            if period == .week {
                let large = CGSize(width: 382, height: 3000)
                try render(measures(period, day: anchor, totals: totals, size: large)
                    .environment(\.dynamicTypeSize, .accessibility3), size: large, name: "measures-week-ax3")
            }
        }
        try render(measures(.week, day: anchor, totals: [:], size: closed),
                   size: CGSize(width: 382, height: 300), name: "measures-week-empty")
    }

    /// Jour passé, avec un trou de deux heures : la ligne s'y coupe.
    func testRenderPastDay() throws {
        var curves = DayCurves(day: "2026-12-14")
        for minute in stride(from: 0, to: 24 * 60, by: 5) where !(600..<720).contains(minute) {
            let solar = max(0, sin((Double(minute) / 60 - 8) / 9 * .pi)) * 1800
            curves.ingest(.init(solar: solar, home: 420, battery: 0, gridToHome: max(0, 420 - solar)),
                          at: Date(timeIntervalSince1970: Double(minute) * 60), minuteOfDay: minute, maxDt: 600)
        }
        try render(DayChart(curves: curves, height: 240, isToday: false).padding(),
                   size: CGSize(width: 382, height: 380), name: "day-chart-past")
        try render(DayChart(curves: nil, height: 240, isToday: false).padding(),
                   size: CGSize(width: 382, height: 240), name: "day-chart-past-empty")
    }

    func testRenderTent() async throws {
        let model = await demoModel()
        try render(TentView(now: model.now, status: model.status),
                   size: CGSize(width: 644, height: 382), name: "tent")
    }

    /// Projections en démonstration : Duo fermé (une colonne) et ouvert (pli au centre).
    func testRenderProjections() async throws {
        let (_, model) = await ProjectionsModelTests.demoModels()
        let closed = CGSize(width: 382, height: 644)
        try render(ProjectionsContent(model: model, size: closed, scrolls: false), size: closed, name: "projections")
        let open = CGSize(width: 867, height: 553)
        try render(ProjectionsContent(model: model, size: open, scrolls: false), size: open, name: "projections-open")
    }

    // MARK: - Texte agrandi

    /// « Maintenant » : une tuile par ligne, rien de coupé ; la taille courante
    /// et le plus grand texte sans tuiles empilées servent de comparaison.
    func testRenderNowAtAccessibilitySize() async throws {
        let model = await demoModel()
        let figures = NowFigures(now: model.now, status: model.status, updatedAt: model.updatedAt,
                                 selfSufficiency: model.selfSufficiency).padding()
        try render(figures.environment(\.dynamicTypeSize, .large),
                   size: CGSize(width: 382, height: 460), name: "now")
        for (size, height, name) in [(DynamicTypeSize.large, 480.0, "now-no-rate"), (.accessibility3, 1220, "now-no-rate-ax3")] {
            try render(NowFigures(now: model.now, status: model.status, updatedAt: model.updatedAt,
                                  selfSufficiency: nil, lacksMeterSamples: true).padding()
                .environment(\.dynamicTypeSize, size),
                       size: CGSize(width: 382, height: height), name: name)
        }
        try render(figures.environment(\.dynamicTypeSize, .xxLarge),
                   size: CGSize(width: 382, height: 520), name: "now-xxl")
        try render(figures.environment(\.dynamicTypeSize, .accessibility3),
                   size: CGSize(width: 382, height: 1150), name: "now-ax3")
    }

    func testRenderDevicesCardAtAccessibilitySize() async throws {
        let model = await demoModel()
        try render(DeviceList(now: model.now).padding(),
                   size: CGSize(width: 382, height: 160), name: "devices")
        try render(DeviceList(now: model.now).padding().environment(\.dynamicTypeSize, .accessibility3),
                   size: CGSize(width: 382, height: 420), name: "devices-ax3")
    }

    func testRenderChartsAtAccessibilitySize() async throws {
        let model = await demoModel()
        try render(DayChart(curves: model.curves, height: 180).padding()
            .environment(\.dynamicTypeSize, .accessibility3),
                   size: CGSize(width: 382, height: 520), name: "day-chart-ax3")
        try render(DayChart(curves: model.curves, height: 180).padding()
            .environment(\._accessibilityDifferentiateWithoutColor, true),
                   size: CGSize(width: 382, height: 320), name: "day-chart-without-color")
    }

    func testRenderProjectionsAtAccessibilitySize() async throws {
        let (_, model) = await ProjectionsModelTests.demoModels()
        let size = CGSize(width: 382, height: 1660)
        try render(ProjectionsContent(model: model, size: size, scrolls: false)
            .environment(\.dynamicTypeSize, .accessibility3), size: size, name: "projections-ax3")
    }

    func testRenderTentAtAccessibilitySize() async throws {
        let model = await demoModel()
        try render(TentView(now: model.now, status: .stale(seconds: 600))
            .environment(\.dynamicTypeSize, .accessibility3),
                   size: CGSize(width: 644, height: 382), name: "tent-stale-ax3")
    }

    // MARK: - Scène

    /// Les deux styles, de jour, le soir et la nuit, ouvert et fermé.
    func testRenderScenes() async throws {
        let (_, model) = await ProjectionsModelTests.demoModels()
        let outcome = try XCTUnwrap(model.pair?.scenario)
        let midnight = Calendar.current.startOfDay(for: outcome.storage.levels[0].date)
        for style in SceneStyle.allCases {
            for (name, hour) in [("matin", 33.0), ("midi", 12.5), ("soir", 17.0), ("nuit", 23.0)] {
                var date = midnight.addingTimeInterval(hour.truncatingRemainder(dividingBy: 24) * 3600)
                if date < outcome.storage.levels[0].date { date.addTimeInterval(86400) }
                let moment = SceneMoment.projected(outcome, at: date)
                let scene = EnergyScene(moment: moment, sun: SceneSun(at: date, latitude: 45, longitude: 7.5), style: style,
                                        clouds: name == "matin" ? 0.8 : name == "midi" ? 0.3 : 0, frozen: true)
                try render(scene, size: CGSize(width: 382, height: 250), name: "scene-\(style.rawValue)-\(name)")
                try render(scene, size: CGSize(width: 390, height: 540), name: "scene-\(style.rawValue)-\(name)-open")
            }
            var now = DemoData.now
            now.gridIn = 0
            let live = EnergyScene(moment: SceneMoment(live: now, wholeHome: false), sun: SceneSun(at: midnight.addingTimeInterval(43200), latitude: 45, longitude: 7.5),
                                   style: style, wholeHome: false, frozen: true)
            try render(live, size: CGSize(width: 382, height: 250), name: "scene-\(style.rawValue)-compte")
            // La carte entière, avec l'heure et les boutons.
            let card = SceneCard(cursor: SceneCursor(), moment: { _ in SceneMoment(live: DemoData.now, wholeHome: true) }, latitude: 45, longitude: 7.5,
                                 decorNow: midnight.addingTimeInterval(43200), replay: midnight...midnight.addingTimeInterval(43200), forcedStyle: style)
            try render(card.frame(width: 350, height: 250).environment(\.colorScheme, .dark), size: CGSize(width: 382, height: 270), name: "card-\(style.rawValue)-dark")
            try render(card, size: CGSize(width: 380, height: 500), name: "card-\(style.rawValue)-open")
            let cursor = SceneCursor()
            cursor.date = outcome.storage.levels[0].date.addingTimeInterval(5 * 3600)
            for (name, size) in [("open", CGSize(width: 867, height: 553)), ("closed", CGSize(width: 382, height: 760))] {
                try render(ProjectionsContent(model: model, size: size, scrolls: false, sceneStyle: style, cursor: cursor),
                           size: size, name: "projections-\(style.rawValue)-\(name)")
            }
        }
    }

    /// Écrans entiers dans une fenêtre aux dimensions du Duo ouvert, défilement et sélecteurs compris.
    /// Le simulateur plié garde ses marges : la colonne de droite y est plus étroite qu'en vrai.
    func testRenderOpenScreens() async throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR non défini") }
        let (source, model) = await ProjectionsModelTests.demoModels()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = CGSize(width: 867, height: 640)
        func capture<V: View>(_ view: V, _ name: String) async throws {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = UIHostingController(rootView: view.environment(source))
            window.isHidden = false
            try await Task.sleep(for: .seconds(1))
            let image = UIGraphicsImageRenderer(size: size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            window.isHidden = true
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        try await capture(NowScreen(projections: model, showingSettings: .constant(false)), "screen-now-open")
        try await capture(ProjectionsScreen(model: model), "screen-projections-open")
    }
}
