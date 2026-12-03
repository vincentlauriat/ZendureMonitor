import WidgetKit
import SwiftUI
import ZendureCore

@main
struct ZendureWidgetBundle: WidgetBundle {
    var body: some Widget {
        SolarProductionWidget()
    }
}

struct SolarEntry: TimelineEntry {
    let date: Date
    let result: WidgetSnapshotStore.ReadResult
}

struct SolarProvider: TimelineProvider {
    func placeholder(in context: Context) -> SolarEntry {
        SolarEntry(date: .now, result: .available(.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (SolarEntry) -> Void) {
        completion(SolarEntry(date: .now, result: context.isPreview ? .available(.sample) : WidgetSnapshotStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SolarEntry>) -> Void) {
        let entry = SolarEntry(date: .now, result: WidgetSnapshotStore.read())
        let refresh = Calendar.current.date(byAdding: .minute, value: 10, to: .now)!
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct SolarProductionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SolarProduction", provider: SolarProvider()) { entry in
            SolarWidgetView(entry: entry)
                // Fond système : il suit le mode clair/sombre et disparaît
                // de lui-même en rendu teinté (accented / vibrant).
                .containerBackground(.fill.tertiary, for: .widget)
                // Tap anywhere opens the main window on Now (`dashboard` is
                // the 2.x name); the large family's 14-day bars link to
                // Measurements (`history`).
                .widgetURL(URL(string: "zendure-monitor://dashboard"))
        }
        .configurationDisplayName("Production solaire")
        .description(String(localized: "Production, batterie et énergie du jour."))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Typographie : styles de texte uniquement (Dynamic Type), jamais sous
/// 11 pt — sur macOS `.caption`/`.caption2`/`.footnote` font 10 pt, le plus
/// petit style autorisé ici est donc `.subheadline` (11 pt).
struct SolarWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: SolarEntry

    var body: some View {
        switch entry.result {
        case .available(let snapshot):
            content(snapshot)
        case .notYetPublished:
            message("Ouvrez Zendure Monitor")
        case .containerUnavailable:
            message("Conteneur partagé indisponible")
        }
    }

    private func message(_ key: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "sun.max.trianglebadge.exclamationmark")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(key)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private func content(_ snapshot: WidgetSnapshot) -> some View {
        // Au-delà de 15 min, le snapshot est probablement figé (app fermée) :
        // on grise et on affiche l'ancienneté plutôt que de faire croire au temps réel.
        let stale = entry.date.timeIntervalSince(snapshot.capturedAt) > 15 * 60
        if family == .systemLarge {
            largeContent(snapshot, stale: stale)
        } else {
            smallMediumContent(snapshot, stale: stale)
        }
    }

    private func smallMediumContent(_ snapshot: WidgetSnapshot, stale: Bool) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SolarValue(watts: snapshot.solarInputPower, font: .system(.title3, design: .rounded).weight(.semibold))
                if let soc = snapshot.electricLevel {
                    BatteryValue(soc: soc, font: .subheadline)
                }
                HomeValue(watts: snapshot.outputHomePower, font: .subheadline)
                Spacer(minLength: 0)
                TodayValue(wh: snapshot.energyTodayWh, font: .subheadline)
                UpdatedValue(capturedAt: snapshot.capturedAt, stale: stale)
            }
            if family == .systemMedium {
                MiniSparkline(values: snapshot.solarHistory)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .opacity(stale ? 0.55 : 1)
    }

    // MARK: - Grand format : en-tête + histogramme 14 jours

    private func largeContent(_ snapshot: WidgetSnapshot, stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SolarValue(watts: snapshot.solarInputPower, font: .system(.title2, design: .rounded).weight(.semibold))
                Spacer()
                if let soc = snapshot.electricLevel {
                    BatteryValue(soc: soc, font: .callout)
                }
                HomeValue(watts: snapshot.outputHomePower, font: .callout)
            }
            MiniSparkline(values: snapshot.solarHistory)
                .frame(height: 42)
            if let days = snapshot.dailyEnergy, days.count > 1,
               let historyURL = URL(string: "zendure-monitor://history") {
                Link(destination: historyURL) {
                    VStack(alignment: .leading, spacing: 10) {
                        MiniBars(days: days)
                            .frame(maxHeight: .infinity)
                        HStack {
                            Text("\(days.count) derniers jours")
                                .foregroundStyle(.secondary)
                            Spacer()
                            let total = days.reduce(0) { $0 + $1.wh }
                            Text("Total : \(Format.kilowattHours(total))")
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                        .font(.subheadline)
                    }
                    // Une seule phrase : « 14 derniers jours, Total : 52,3 kWh ».
                    .accessibilityElement(children: .combine)
                }
            } else {
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                TodayValue(wh: snapshot.energyTodayWh, font: .subheadline)
                Spacer()
                UpdatedValue(capturedAt: snapshot.capturedAt, stale: stale)
            }
        }
        .opacity(stale ? 0.55 : 1)
    }
}

// MARK: - Valeurs (même glyphe et même teinte que dans l'app)

/// Production solaire : la valeur principale, accentuée en rendu teinté.
private struct SolarValue: View {
    var watts: Double
    var font: Font

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sun.max.fill")
                .foregroundStyle(EnergyPalette.solar)
            Text(Format.wattsCompact(watts))
                .font(font)
                .monospacedDigit()
                // .title3 (15 pt) × 0.75 ≥ 11 pt, le plancher du widget.
                .minimumScaleFactor(0.75)
        }
        .widgetAccentable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Production solaire"))
        .accessibilityValue(Text(verbatim: Format.wattsCompact(watts)))
    }
}

/// Niveau de charge : mêmes seuils que l'app (BatteryLevel, ZendureCore). La
/// couleur d'état est doublée par la forme du symbole et le pourcentage.
private struct BatteryValue: View {
    var soc: Double
    var font: Font

    var body: some View {
        Label("\(Int(soc)) %", systemImage: Self.symbol(soc))
            .font(font.monospacedDigit())
            .foregroundStyle(EnergyPalette.soc(soc))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Batterie"))
            .accessibilityValue(Text(verbatim: "\(Int(soc)) %"))
    }

    static func symbol(_ soc: Double) -> String {
        switch BatteryLevel.severity(soc) {
        case .low: "battery.0percent"
        case .warning: "battery.25percent"
        case .normal: "battery.100percent"
        }
    }
}

/// Puissance envoyée vers la maison.
private struct HomeValue: View {
    var watts: Double
    var font: Font

    var body: some View {
        Label {
            Text(verbatim: Format.wattsCompact(watts))
                .foregroundStyle(.secondary)
        } icon: {
            Image(systemName: "house.fill")
                .foregroundStyle(EnergyPalette.home)
        }
        .font(font.monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Vers la maison"))
        .accessibilityValue(Text(verbatim: Format.wattsCompact(watts)))
    }
}

/// Énergie solaire produite aujourd'hui.
private struct TodayValue: View {
    var wh: Double
    var font: Font

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: Format.kilowattHours(wh))
                .monospacedDigit()
            Text("aujourd'hui")
                .foregroundStyle(.secondary)
        }
        .font(font)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Aujourd'hui"))
        .accessibilityValue(Text(verbatim: Format.kilowattHours(wh)))
    }
}

/// Heure de l'instantané, ou son ancienneté quand il est figé (> 15 min).
private struct UpdatedValue: View {
    var capturedAt: Date
    var stale: Bool

    var body: some View {
        if stale {
            Label {
                Text(capturedAt, style: .relative)
            } icon: {
                Image(systemName: "clock.badge.exclamationmark")
            }
            .font(.subheadline)
            .foregroundStyle(.orange)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Dernières données il y a \(Text(capturedAt, style: .relative))"))
        } else {
            Text(capturedAt, style: .time)
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .accessibilityLabel(Text("Mis à jour à \(Text(capturedAt, style: .time))"))
        }
    }
}

// MARK: - Graphiques

/// Histogramme quotidien sans dépendance Charts — la barre du jour en plein,
/// les précédentes atténuées. En rendu teinté (accented / vibrant) la teinte
/// solaire n'a pas cours : les barres prennent la couleur primaire, que le
/// système recolore, et seule l'opacité distingue le jour courant.
struct MiniBars: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    var days: [WidgetSnapshot.DayWh]

    var body: some View {
        let tint = renderingMode == .fullColor ? EnergyPalette.solar : Color.primary
        GeometryReader { geo in
            let maxWh = max(days.map(\.wh).max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(tint.opacity(index == days.count - 1 ? 1 : 0.55))
                        .frame(height: max(2, (geo.size.height - 2) * day.wh / maxWh))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .widgetAccentable()
        // Les valeurs sont dites par la ligne « derniers jours / Total ».
        .accessibilityHidden(true)
    }
}

/// Mini-courbe sans dépendance Charts : un simple Path lissé suffit ici.
struct MiniSparkline: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    var values: [Double]

    var body: some View {
        let tint = renderingMode == .fullColor ? EnergyPalette.solar : Color.primary
        GeometryReader { geo in
            if values.count > 1, let maxValue = values.max(), maxValue > 0 {
                let points = values.enumerated().map { index, value in
                    CGPoint(
                        x: geo.size.width * CGFloat(index) / CGFloat(values.count - 1),
                        y: geo.size.height * (1 - CGFloat(value / maxValue) * 0.9)
                    )
                }
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .widgetAccentable()
                }
            }
        }
        // Tendance seulement : la valeur courante est lue juste à côté.
        .accessibilityHidden(true)
    }
}
