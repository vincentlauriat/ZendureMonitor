import SwiftUI
import WidgetKit
import ZendureCore

@main
struct ZendureWidgetPhoneBundle: WidgetBundle {
    var body: some Widget {
        PhoneNowWidget()
    }
}

/// Lit `/now` sur le collecteur à chaque rafraîchissement (environ toutes les
/// 15 min selon le budget d'iOS ; la mesure passe « ancienne » entre-temps).
/// Adresse dans l'App Group, jeton dans le trousseau partagé ; il n'est jamais journalisé.
struct PhoneNowProvider: TimelineProvider {
    func placeholder(in context: Context) -> PhoneWidgetEntry {
        PhoneWidgetLoader.demo(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (PhoneWidgetEntry) -> Void) {
        if context.isPreview {
            completion(PhoneWidgetLoader.demo(date: .now))
            return
        }
        Task { completion(await Self.load(address: Self.address)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PhoneWidgetEntry>) -> Void) {
        Task {
            let address = Self.address
            let entry = await Self.load(address: address)
            completion(Timeline(entries: PhoneWidgetLoader.timeline(for: entry, address: address),
                                policy: .after(entry.date.addingTimeInterval(PhoneWidgetLoader.refreshInterval))))
        }
    }

    /// Source choisie dans l'app : adresse du collecteur, « demo » ou compte Zendure.
    private static var address: String {
        switch SharedStore.sourceKind(in: SharedStore.defaults) {
        case .account: SharedStore.defaults.string(forKey: SharedStore.accountIDKey) ?? ""
        case .demo: SharedStore.demoServer
        case .collector, nil: SharedStore.defaults.string(forKey: SharedStore.serverKey) ?? ""
        }
    }

    private static func load(address: String) async -> PhoneWidgetEntry {
        if SharedStore.sourceKind(in: SharedStore.defaults) == .account, !address.isEmpty {
            return await PhoneWidgetLoader.entry(date: .now, address: address, defaults: SharedStore.defaults, wholeHome: false) {
                try await ZendureAccount(id: address, urlSession: PhoneWidgetLoader.session).now().now
            }
        }
        return await PhoneWidgetLoader.entry(date: .now, address: address, defaults: SharedStore.defaults) {
            let token: String?
            switch Keychain.read(Keychain.collectorTokenAccount) {
            case .found(let value): token = value
            case .absent: token = nil
            case .unavailable: throw PhoneWidgetLoader.TokenUnavailable()
            }
            let client = CollectorClient(server: address.trimmingCharacters(in: .whitespacesAndNewlines),
                                         token: token, session: PhoneWidgetLoader.session)
            return try await client.now()
        }
    }
}

struct PhoneNowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PhoneNow", provider: PhoneNowProvider()) { entry in
            PhoneNowWidgetView(entry: entry)
        }
        .configurationDisplayName("Batterie et production")
        .description("Niveau de la batterie, production solaire et maison.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct PhoneNowWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: PhoneWidgetEntry

    var body: some View {
        PhoneWidgetView(entry: entry, family: family)
            // Fond système : suit clair/sombre et disparaît en rendu teinté.
            .containerBackground(.fill.tertiary, for: .widget)
            // Toucher ouvre l'app sur « Maintenant ».
            .widgetURL(URL(string: "zendure-monitor://dashboard"))
    }
}
