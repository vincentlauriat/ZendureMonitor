import AppKit

/// Regular Dock app: the main window opens at launch, except when macOS
/// starts the app as a login item (data collection starts silently, the menu
/// bar extra is there); a click on the Dock icon brings it back.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // The main window scene is `.suppressed` at launch: it is opened here
        // unless this launch is a login-item launch.
        if !Self.launchedAsLoginItem() {
            MainNavigation.shared.openMainWindow()
        }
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
    private static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
