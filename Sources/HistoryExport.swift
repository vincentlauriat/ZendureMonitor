import AppKit
import UniformTypeIdentifiers

/// "Export history" save panel, shared by the panel button and File menu (⇧⌘E).
@MainActor
enum HistoryExport {
    static func present(monitor: Monitor) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "zendure-production.csv"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            try? monitor.historyCSV().write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
