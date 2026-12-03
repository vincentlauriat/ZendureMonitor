import Foundation

/// First-run onboarding sheet (main window): when to offer it.
///
/// The sheet is shown only while the install is unconfigured (no local device
/// host and no Cloud Key) and the user has not dismissed it. Dismissal is
/// permanent, deliberately simple: clearing every device later does not bring
/// the sheet back — Settings → Connection stays the place for that. Existing
/// installs always have a host or a key, so they never see it.
public enum Onboarding {
    /// UserDefaults bool set when the sheet is closed (skipped or finished).
    public static let dismissedKey = "onboardingDismissed"

    /// True when the install has a device to read: a non-blank local host or a
    /// stored Cloud Key. `hasCloudKey` is only evaluated when no host is set
    /// (it reads the keychain).
    public static func isConfigured(deviceHosts: [String],
                                    hasCloudKey: @autoclosure () -> Bool) -> Bool {
        let hasHost = deviceHosts.contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return hasHost || hasCloudKey()
    }

    public static func shouldShow(deviceHosts: [String],
                                  hasCloudKey: @autoclosure () -> Bool,
                                  dismissed: Bool) -> Bool {
        guard !dismissed else { return false }
        return !isConfigured(deviceHosts: deviceHosts, hasCloudKey: hasCloudKey())
    }
}
