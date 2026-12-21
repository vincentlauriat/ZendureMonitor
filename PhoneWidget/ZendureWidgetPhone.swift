import SwiftUI
import WidgetKit
import ZendureCore

@main
struct ZendureWidgetPhoneBundle: WidgetBundle {
    var body: some Widget {
        PhoneNowWidget()
    }
}

/// Lit `/now` sur le collecteur à chaque rafraîchissement (une entrée, environ
/// toutes les 15 min selon le budget d'iOS). Adresse dans l'App Group, jeton
/// dans le trousseau partagé ; il n'est jamais journalisé.
struct PhoneNowProvider: TimelineProvider {
    func placeholder(in context: Context) -> PhoneWidgetEntry {
        PhoneWidgetLoader.demo(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (PhoneWidgetEntry) -> Void) {
        if context.isPreview {
            completion(PhoneWidgetLoader.demo(date: .now))
            return
        }
        Task { completion(await Self.load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PhoneWidgetEntry>) -> Void) {
        Task {
            let entry = await Self.load()
            completion(Timeline(entries: [entry],
                                policy: .after(entry.date.addingTimeInterval(PhoneWidgetLoader.refreshInterval))))
        }
    }

    private static func load() async -> PhoneWidgetEntry {
        let defaults = SharedStore.defaults
        let address = defaults.string(forKey: SharedStore.serverKey) ?? ""
        return await PhoneWidgetLoader.entry(date: .now, address: address, defaults: defaults) {
            let token = Keychain.read(Keychain.collectorTokenAccount)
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
        .description("Niveau de la batterie, production solaire et maison, lus sur le collecteur.")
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
