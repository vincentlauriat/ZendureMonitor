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

    func testRenderMeasuresWeek() throws {
        try render(PeriodBars(rows: DemoData.totals(days: (1...7).map { "2026-12-1\($0)" }))
            .padding(), size: CGSize(width: 382, height: 320), name: "measures-week")
    }

    /// Dates sous les bâtons : ni répétées (un ou deux jours) ni coupées (mois).
    func testRenderMeasuresByNumberOfDays() throws {
        for count in [1, 2, 31] {
            let days = (1...count).map { String(format: "2026-12-%02d", $0) }
            try render(PeriodBars(rows: DemoData.totals(days: days)).padding(),
                       size: CGSize(width: 382, height: 320), name: "measures-\(count)-days")
        }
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
        try render(PeriodBars(rows: DemoData.totals(days: (1...7).map { "2026-12-1\($0)" })).padding()
            .environment(\.dynamicTypeSize, .accessibility3)
            .environment(\._accessibilityDifferentiateWithoutColor, true),
                   size: CGSize(width: 382, height: 640), name: "measures-week-ax3")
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
}
