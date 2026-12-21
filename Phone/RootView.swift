import SwiftUI

/// Sections de l'app : onglets sur iPhone et Duo fermé, barre latérale
/// adaptative quand le Duo est ouvert. Le relevé tourne ici, au premier plan,
/// quelle que soit la section affichée.
struct RootView: View {
    @Environment(NowModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showingSettings = false

    var body: some View {
        Group {
            // Duo fermé posé en paysage (tente) : afficheur permanent.
            if verticalSizeClass == .compact {
                TentView(now: model.now, status: model.status)
            } else {
                TabView {
                    Tab("Maintenant", systemImage: "bolt.circle") {
                        NowScreen(showingSettings: $showingSettings)
                    }
                    Tab("Mesures", systemImage: "chart.bar.xaxis") {
                        MeasuresScreen()
                    }
                    Tab("Appareils", systemImage: "batteryblock") {
                        DevicesScreen()
                    }
                }
                .tabViewStyle(.sidebarAdaptable)
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheet().environment(model)
        }
        .task(id: scenePhase == .active ? model.server : nil) {
            guard scenePhase == .active else { return }
            await model.run()
        }
        .onAppear { if !model.isConfigured { showingSettings = true } }
    }
}
