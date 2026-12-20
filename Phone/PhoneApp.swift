import SwiftUI

/// Zendure Monitor pour iPhone (prototype, étape 1 de ETUDE-IOS.md) :
/// « Maintenant » en lecture seule, alimenté par le collecteur 24/7.
@main
struct PhoneApp: App {
    @State private var model = NowModel()

    var body: some Scene {
        WindowGroup {
            NowScreen()
                .environment(model)
        }
    }
}
