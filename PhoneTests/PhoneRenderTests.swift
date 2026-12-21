import SwiftUI
import XCTest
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

}
