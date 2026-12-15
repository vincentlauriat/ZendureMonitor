import SwiftUI
import ZendureCore

/// Main window « Zendure Monitor » : sidebar (Suivi / Installation) and the
/// selected section's screen.
struct MainWindowView: View {
    @ObservedObject private var navigation = MainNavigation.shared
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var monitor: Monitor
    @AppStorage(Onboarding.dismissedKey) private var onboardingDismissed = false
    @State private var showOnboarding = false

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                Section("Suivi") {
                    row(.now)
                    row(.energy)
                    row(.projections)
                    row(.history)
                    row(.sun)
                }
                Section("Installation") {
                    row(.devices)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
        } detail: {
            detail
                .navigationTitle(Text(navigation.section.title))
        }
        .frame(minWidth: 780, minHeight: 520)
        .onAppear {
            MainNavigation.shared.register(openWindow)
            if LaunchContext.shouldHideFirstWindow() {
                dismissWindow(id: MainNavigation.windowID)
            }
        }
        .task {
            // Une fois par ouverture de la fenêtre : jamais pour une
            // installation déjà configurée (hôte local ou Cloud Key).
            showOnboarding = Onboarding.shouldShow(
                deviceHosts: monitor.deviceHosts,
                hasCloudKey: !(monitor.loadCloudKey() ?? "").isEmpty,
                dismissed: onboardingDismissed)
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingSheet()
        }
        .onOpenURL { url in
            if let link = DeepLink.parse(url) { navigation.handle(link) }
        }
    }

    private var selection: Binding<MainSection?> {
        Binding(get: { navigation.section },
                set: { if let section = $0 { navigation.section = section } })
    }

    private func row(_ section: MainSection) -> some View {
        Label(section.title, systemImage: section.systemImage)
            .tag(section)
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.section {
        case .now:
            NowScreen()
        case .energy:
            HistoryView(content: .day)
        case .projections:
            ProjectionsView()
        case .history:
            HistoryView(content: .history)
        case .sun:
            SunRoadView()
        case .devices:
            DevicesScreen()
        }
    }
}
