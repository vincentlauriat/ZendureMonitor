import SwiftUI

/// TEMPORARY stand-in for the Devices screen (built on `feat/devices-settings`
/// as `DevicesScreen`); replaced when both branches merge.
struct DevicesScreenPlaceholder: View {
    var body: some View {
        ContentUnavailableView("Appareils", systemImage: "battery.100percent.bolt")
    }
}
