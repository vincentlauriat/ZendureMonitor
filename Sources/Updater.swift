import AppKit
import Sparkle

/// Sparkle 2 updater. `SUEnableAutomaticChecks` and the feed URL / EdDSA
/// public key live in Info.plist.
///
/// `controller` is a static let, so Swift creates it lazily: it must be
/// touched at launch (`start()`, from the App's init), otherwise the
/// automatic checks only begin after a manual "Check for updates".
enum Updater {
    static let controller = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    static func start() {
        _ = controller
    }

    static func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.updater.checkForUpdates()
    }
}
