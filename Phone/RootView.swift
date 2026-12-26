import SwiftUI
import ZendureCore

/// Sections de l'app : onglets sur iPhone et Duo fermé, barre latérale
/// adaptative quand le Duo est ouvert. Le relevé tourne ici, au premier plan,
/// quelle que soit la section affichée.
struct RootView: View {
    enum Section: Hashable { case now, measures, projections, devices }

    @Environment(NowModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSettings = false
    // État des sections gardé ici : une rotation (tente) ne le perd pas.
    @State private var section: Section = .now
    @State private var period: MeasuresScreen.Period = .day
    @State private var anchor = Date()
    @State private var projections = ProjectionsModel()
    /// Tente quittée d'un toucher ; revient au prochain passage en paysage.
    @State private var tentDismissed = false
    @State private var announcer = StatusAnnouncer()

    var body: some View {
        GeometryReader { proxy in
            let tent = Self.isTent(proxy.size)
            ZStack {
                TabView(selection: $section) {
                    Tab("Maintenant", systemImage: "bolt.circle", value: .now) {
                        NowScreen(projections: projections, showingSettings: $showingSettings)
                    }
                    Tab("Mesures", systemImage: "chart.bar.xaxis", value: .measures) {
                        MeasuresScreen(projections: projections, period: $period, anchor: $anchor)
                    }
                    Tab("Projections", systemImage: "chart.line.uptrend.xyaxis", value: .projections) {
                        ProjectionsScreen(model: projections)
                    }
                    Tab("Appareils", systemImage: "batteryblock", value: .devices) {
                        DevicesScreen()
                    }
                }
                .tabViewStyle(.sidebarAdaptable)
                // Recouverts par l'afficheur : VoiceOver ne doit pas les atteindre.
                .accessibilityHidden(tent && !tentDismissed)
                .environment(\.scenePaused, tent && !tentDismissed)

                if tent && !tentDismissed {
                    TentView(now: model.now, status: model.status, wholeHome: model.measuresWholeHome,
                             silentDevices: model.live?.silentDevices ?? 0)
                        .background(Color(uiColor: .systemBackground))
                        .contentShape(Rectangle())
                        .onTapGesture { tentDismissed = true }
                        // Un seul élément, qui porte l'action de sortie.
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits([.updatesFrequently, .isModal])
                        .accessibilityHint("Touche deux fois pour quitter l'afficheur")
                        .accessibilityAction { tentDismissed = true }
                        .accessibilityAction(named: "Quitter l'afficheur") { tentDismissed = true }
                        .accessibilityAction(.escape) { tentDismissed = true }
                }
            }
            .onChange(of: tent) { _, isTent in if !isTent { tentDismissed = false } }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheet().environment(model)
        }
        // Une autre source : la projection de l'ancien disparaît, onglet affiché ou non.
        .onChange(of: model.sourceID) {
            projections.sourceChanged(model)
            announcer = StatusAnnouncer()
        }
        .onChange(of: model.status) { _, status in
            if let text = announcer.update(status) {
                AccessibilityNotification.Announcement(text).post()
            }
        }
        // Annulée si le relevé revient ou si l'app quitte le premier plan.
        .task(id: scenePhase == .active && announcer.isWaiting) {
            guard scenePhase == .active, announcer.isWaiting,
                  (try? await Task.sleep(for: StatusAnnouncer.delay)) != nil,
                  let text = announcer.outageAnnouncement() else { return }
            AccessibilityNotification.Announcement(text).post()
        }
        .task(id: scenePhase == .active ? model.sourceID : nil) {
            guard scenePhase == .active else { return }
            await model.run()
        }
        .onAppear { if !model.isConfigured { showingSettings = true } }
        // Le widget ouvre « Maintenant » (zendure-monitor://dashboard).
        .onOpenURL { url in if DeepLink.parse(url) == .dashboard { section = .now } }
    }

    /// iPhone Duo fermé (ou iPhone) posé en paysage : vue large et basse.
    /// Le Duo ouvert en paysage reste au-dessus de 450 pt de haut.
    static func isTent(_ size: CGSize) -> Bool {
        size.width > size.height && size.height < 450
    }
}
