import SwiftUI
import WidgetKit

/// Zendure Monitor pour iPhone (prototype, étape 1 de ETUDE-IOS.md) :
/// « Maintenant » en lecture seule, alimenté par le collecteur 24/7.
@main
struct PhoneApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: NowModel

    init() {
        // Avant le premier NowModel : adresse (argument de lancement ou versions
        // précédentes) vers l'App Group, jeton lisible par le widget téléphone
        // verrouillé.
        if SharedStore.migrateAddress(from: .standard, domain: Bundle.main.bundleIdentifier ?? "",
                                      to: SharedStore.defaults, domain: SharedStore.appGroup,
                                      argument: SharedStore.launchArgumentAddress) {
            WidgetCenter.shared.reloadAllTimelines()
        }
        // Une adresse passée au lancement l'emporte aussi sur la source choisie.
        if SharedStore.launchArgumentAddress != nil { SharedStore.defaults.removeObject(forKey: SharedStore.sourceKey) }
        Self.migrateToken()
        _model = State(initialValue: NowModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        // Lancée en arrière-plan avant le premier déverrouillage, l'app n'a pas pu
        // lire le trousseau : la migration est reprise au premier plan.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Self.migrateToken()
            if UIApplication.shared.isProtectedDataAvailable { model.forgetOrphanAccount() }
        }
    }

    private static func migrateToken() {
        if Keychain.migrateAccessibility(Keychain.collectorTokenAccount) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
