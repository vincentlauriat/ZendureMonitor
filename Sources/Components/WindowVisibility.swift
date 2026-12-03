import AppKit
import SwiftUI

extension View {
    /// Tient `isVisible` à jour d'après `NSWindow.occlusionState` de la fenêtre
    /// hôte : les animations continues peuvent s'arrêter quand la fenêtre est
    /// masquée, réduite dans le Dock ou sur un autre bureau.
    func trackingWindowVisibility(_ isVisible: Binding<Bool>) -> some View {
        background(WindowVisibilityReader(isVisible: isVisible))
    }
}

private struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> ObservingView {
        let view = ObservingView()
        view.onChange = { isVisible = $0 }
        return view
    }

    func updateNSView(_ view: ObservingView, context: Context) {
        view.onChange = { isVisible = $0 }
    }

    final class ObservingView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in self?.report() }
            report()
        }

        private func report() {
            guard let window else { return }
            let visible = window.occlusionState.contains(.visible)
            // Hors de la mise à jour de vue en cours : modifier l'état SwiftUI
            // pendant viewDidMoveToWindow déclencherait un avertissement.
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }
}
