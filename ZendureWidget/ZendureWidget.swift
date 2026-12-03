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
        Group {
            switch family {
            case .systemSmall: smallContent(snapshot, stale: stale)
            case .systemMedium: mediumContent(snapshot, stale: stale)
            default: largeContent(snapshot, stale: stale)
            }
        }
        .opacity(stale ? 0.55 : 1)
    }

    // MARK: - Petit : l'anneau de charge, puis la production

    private func smallContent(_ snapshot: WidgetSnapshot, stale: Bool) -> some View {
        VStack(spacing: 6) {
            SocRing(soc: snapshot.electricLevel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            SolarValue(watts: snapshot.solarInputPower, font: .system(.title3, design: .rounded).weight(.semibold))
            UpdatedValue(capturedAt: snapshot.capturedAt, stale: stale)
        }
    }

    // MARK: - Moyen : trois colonnes (solaire, batterie, maison)

    private func mediumContent(_ snapshot: WidgetSnapshot, stale: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                column(title: "Solaire") {
                    SolarValue(watts: snapshot.solarInputPower,
                               font: .system(.title2, design: .rounded).weight(.semibold))
                }
                column(title: "Batterie") {
                    if let soc = snapshot.electricLevel {
                        BatteryValue(soc: soc, font: .system(.title2, design: .rounded).weight(.semibold))
                    } else {
                        Text(verbatim: "–").font(.title2).foregroundStyle(.secondary)
                    }
                }
                column(title: "Maison") {
                    HomeValue(watts: snapshot.outputHomePower,
                              font: .system(.title2, design: .rounded).weight(.semibold))
                }
            }
            .frame(maxHeight: .infinity)
            HStack {
                TodayValue(wh: snapshot.energyTodayWh, font: .subheadline)
                Spacer()
                UpdatedValue(capturedAt: snapshot.capturedAt, stale: stale)
            }
        }
    }

    private func column<Content: View>(title: LocalizedStringKey,
                                       @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            content()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Grand : courbe du jour, économies, histogramme 14 jours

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
            TodayChart(solar: snapshot.todaySolarHourly ?? [], home: snapshot.todayHomeHourly ?? [])
                .frame(height: 64)
            if let price = snapshot.kwhPrice, let co2 = snapshot.co2GramsPerKWh {
                SavingsLine(savings: Format.savings(wh: snapshot.energyTodayWh,
                                                    pricePerKWh: price, co2GramsPerKWh: co2))
            }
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

/// Anneau de charge fixe 0–100 % : couleur d'état en plein couleur, primaire
/// en rendu teinté ; le pourcentage au centre double la couleur.
private struct SocRing: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    var soc: Double?

    var body: some View {
        let tint = renderingMode == .fullColor ? EnergyPalette.soc(soc ?? 100) : Color.primary
        ZStack {
            Circle().stroke(Color.primary.opacity(0.15), lineWidth: 9)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(soc ?? 0, 0), 100) / 100))
                .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            VStack(spacing: 0) {
                Image(systemName: BatteryValue.symbol(soc ?? 100))
                    .font(.subheadline)
                    .foregroundStyle(tint)
                Text(verbatim: soc.map { "\(Int($0)) %" } ?? "–")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(4)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Batterie"))
        .accessibilityValue(Text(verbatim: soc.map { "\(Int($0)) %" } ?? "–"))
    }
}

/// Économies du jour, même texte que l'écran Maintenant.
private struct SavingsLine: View {
    var savings: (money: String, co2: String)

    var body: some View {
        Label {
            Text("Économies du jour ≈ \(savings.money) · \(savings.co2) de CO₂ évités")
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } icon: {
            Image(systemName: "leaf.fill")
                .foregroundStyle(EnergyPalette.battery)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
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

/// Courbe du jour : production solaire en aire, consommation de la maison en
/// ligne pointillée ; les deux partagent l'échelle. La valeur courante est
/// lue dans l'en-tête, le graphique n'est donc pas exposé à VoiceOver.
struct TodayChart: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    /// 24 moyennes horaires (0 h → 23 h), nil = heure sans mesure : un trou.
    var solar: [Double?]
    var home: [Double?]

    var body: some View {
        let full = renderingMode == .fullColor
        let maxValue = (solar + home).compactMap { $0 }.max() ?? 0
        GeometryReader { geo in
            if maxValue > 0 {
                ZStack {
                    ForEach(Array(Self.runs(solar).enumerated()), id: \.offset) { _, run in
                        let points = Self.points(run, in: geo.size, maxValue: maxValue)
                        if points.count > 1 {
                            Path { path in
                                path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                                points.forEach { path.addLine(to: $0) }
                                path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geo.size.height))
                                path.closeSubpath()
                            }
                            .fill((full ? EnergyPalette.solar : Color.primary).opacity(0.28))
                            Path { path in
                                path.move(to: points[0])
                                points.dropFirst().forEach { path.addLine(to: $0) }
                            }
                            .stroke(full ? EnergyPalette.solar : Color.primary,
                                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .widgetAccentable()
                        }
                    }
                    ForEach(Array(Self.runs(home).enumerated()), id: \.offset) { _, run in
                        let points = Self.points(run, in: geo.size, maxValue: maxValue)
                        if points.count > 1 {
                            Path { path in
                                path.move(to: points[0])
                                points.dropFirst().forEach { path.addLine(to: $0) }
                            }
                            // Pointillé : distingue la maison de la production
                            // sans dépendre de la teinte (rendu teinté).
                            .stroke(full ? EnergyPalette.home : Color.primary.opacity(0.7),
                                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [4, 3]))
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Plages continues d'heures mesurées, avec leur position sur 0–24 h.
    private static func runs(_ values: [Double?]) -> [[(hour: Int, value: Double)]] {
        var result: [[(hour: Int, value: Double)]] = []
        var current: [(hour: Int, value: Double)] = []
        for (hour, value) in values.enumerated() {
            if let value { current.append((hour, value)) }
            else if !current.isEmpty { result.append(current); current = [] }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Axe fixe de 0 h à 24 h : chaque heure est placée en son milieu.
    private static func points(_ run: [(hour: Int, value: Double)], in size: CGSize,
                               maxValue: Double) -> [CGPoint] {
        run.map { item in
            CGPoint(x: size.width * (CGFloat(item.hour) + 0.5) / 24,
                    y: size.height * (1 - CGFloat(max(item.value, 0) / maxValue) * 0.9))
        }
    }
}
