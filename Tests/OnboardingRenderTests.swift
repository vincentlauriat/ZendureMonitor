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
