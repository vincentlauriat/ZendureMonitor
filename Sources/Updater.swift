import AppKit
import Sparkle

/// Sparkle 2 updater. `SUEnableAutomaticChecks` and the feed URL / EdDSA
/// public key live in Info.plist.
///
/// `controller` is a static let, so Swift creates it lazily: it must be
/// touched at launch (`start()`, from the App's init), otherwise the
/// automatic checks only begin after a manual "Check for updates".
enum Updater {
    /// Sparkle keeps its delegate weakly: this static holds it for the
    /// lifetime of the app.
    private static let delegate = UpdaterDelegate()

    static let controller = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: delegate,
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

/// Opt-in beta channel: `defaults write fr.lauriat.ZendureMonitor betaUpdates
/// -bool true` also offers appcast items tagged `<sparkle:channel>beta</sparkle:channel>`.
/// Read on every check, so the key takes effect without relaunching.
final class UpdaterDelegate: NSObject, SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        UserDefaults.standard.bool(forKey: "betaUpdates") ? ["beta"] : []
    }
}
