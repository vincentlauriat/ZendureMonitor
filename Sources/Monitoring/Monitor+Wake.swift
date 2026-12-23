import AppKit
import Foundation

/// Réveil de veille : seule partie du relevé qui dépend d'AppKit.
extension Monitor {
    /// Réveil de veille : le socket MQTT est mort (parfois silencieusement)
    /// et le Wi-Fi met quelques secondes à remonter — relancer la session
    /// cloud et le poll sans attendre le timeout du keepalive.
    func observeWake() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleWake() }
        }
    }

    /// Petit délai pour laisser le Wi-Fi se rattacher, puis redémarrage franc
    /// de la session cloud (si mode Cloud) et du cycle de poll. Si le réseau
    /// n'est toujours pas prêt, CloudService ré-essaie désormais tout seul
    /// toutes les 15 s.
    private func handleWake() {
        Task { @MainActor [weak self] in
            await self?.resumeAfterWake()
        }
    }

    func resumeAfterWake() async {
        await sleep(.seconds(3))
        if connectionMode == .cloud {
            startCloudService()
        }
        scheduleRestart()
    }
}
