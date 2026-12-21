import SwiftUI
import WidgetKit

/// Zendure Monitor pour iPhone (prototype, étape 1 de ETUDE-IOS.md) :
/// « Maintenant » en lecture seule, alimenté par le collecteur 24/7.
@main
struct PhoneApp: App {
    @State private var model: NowModel

    init() {
        // Avant le premier NowModel : adresse des versions précédentes vers
        // l'App Group, jeton lisible par le widget téléphone verrouillé.
        if SharedStore.migrateAddress(from: .standard, to: SharedStore.defaults) {
            WidgetCenter.shared.reloadAllTimelines()
        }
        Keychain.migrateAccessibility(Keychain.collectorTokenAccount)
        _model = State(initialValue: NowModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}
