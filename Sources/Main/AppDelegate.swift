import AppKit

/// Regular Dock app: the main window opens at launch, except when macOS
/// starts the app as a login item (data collection starts silently, the menu
/// bar extra is there); a click on the Dock icon brings it back.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Recorded as early as possible: the launch Apple event is only current
    /// while the app is launching.
    func applicationWillFinishLaunching(_ notification: Notification) {
        LaunchContext.recordLoginItemLaunch(Self.launchedAsLoginItem())
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            MainNavigation.shared.openMainWindow()
            return false
        }
        return true
    }

    /// Closing the last window keeps the app (and data collection) running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// True when the launch Apple event (`oapp`) carries the "launched as
    /// login item" property — set by macOS for apps in Open at Login.
    /// Only meaningful while the launch event is current, i.e. at launch.
    static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

/// Whether this launch came from Open at Login, so the main window presented
/// at launch can step aside (silent login launch).
@MainActor
enum LaunchContext {
    private static var loginItemLaunch: Bool?
    private static var handled = false

    static func recordLoginItemLaunch(_ value: Bool) {
        if loginItemLaunch == nil { loginItemLaunch = value }
    }

    /// True once, for the first main window of a login-item launch.
    static func shouldHideFirstWindow() -> Bool {
        defer { handled = true }
        guard !handled else { return false }
        if loginItemLaunch == nil { loginItemLaunch = AppDelegate.launchedAsLoginItem() }
        return loginItemLaunch == true
    }
}
