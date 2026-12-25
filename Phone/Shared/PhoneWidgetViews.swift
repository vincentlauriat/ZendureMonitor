import SwiftUI
import WidgetKit
import ZendureCore

/// Vue du widget iPhone. La famille est passée explicitement (rendus hors
/// écran des tests) ; dans le widget, c'est `\.widgetFamily`.
struct PhoneWidgetView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var entry: PhoneWidgetEntry
    var family: WidgetFamily

    var body: some View {
        // Le cadre d'un widget ne grandit pas avec le texte : au-delà de ces
        // tailles, une valeur serait coupée.
        switch family {
        case .accessoryCircular, .accessoryInline, .accessoryRectangular:
            entryView.dynamicTypeSize(...DynamicTypeSize.xxLarge)
        default:
            entryView.dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    /// Texte agrandi : la place de l'anneau revient aux chiffres.
    private var compact: Bool { typeSize >= .xxLarge }

    @ViewBuilder
    private var entryView: some View {
        switch entry.content {
        case .sample(let sample):
            content(sample)
        case .notConfigured:
            message(Text("Ouvre l'app pour choisir d'où viennent les mesures"), short: "À régler", symbol: "gearshape")
        case .unavailable(let reason):
            message(Text(verbatim: reason), short: "Injoignable", symbol: "wifi.exclamationmark")
        }
    }

    @ViewBuilder
    private func content(_ sample: PhoneWidgetSample) -> some View {
        // Une batterie manque aux chiffres : dit partout où tient l'heure.
        let time = PhoneWidgetFormat.measureTime(sample.measuredAt, now: entry.date)
            + (sample.silentDevices > 0 ? " · incomplet" : "")
        switch family {
        case .accessoryCircular:
            // Ancienne : jauge estompée, horloge sous le pourcentage.
            Gauge(value: min(max(sample.soc ?? 0, 0), 100), in: 0...100) {
                Image(systemName: PhoneWidgetBattery.symbol(sample.soc))
            } currentValueLabel: {
                VStack(spacing: 0) {
                    Text(verbatim: sample.soc.map { "\(Int($0.rounded()))" } ?? "–")
                    if sample.silentDevices > 0, !sample.stale {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 9))
                    }
                    if sample.stale {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 9))
                    }
                }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .opacity(sample.stale ? 0.6 : 1)
            .accessibilityLabel(sample.stale ? Text("Batterie, dernière mesure connue \(time)")
                                : sample.silentDevices > 0 ? Text("Batterie, mesure incomplète") : Text("Batterie"))
            .accessibilityValue(Text(verbatim: Spoken.level(sample.soc)))
        case .accessoryInline:
            Label {
                Text(verbatim: "\(PhoneWidgetFormat.percent(sample.soc)) · \(Format.wattsCompact(sample.solar)) \(time)")
            } icon: {
                Image(systemName: sample.stale ? "clock.badge.exclamationmark"
                                               : PhoneWidgetBattery.symbol(sample.soc))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Batterie : \(Spoken.level(sample.soc)), solaire \(Spoken.power(sample.solar, digits: 1)), \(sample.stale ? "dernière mesure connue" : "mesure") \(time)")
        case .accessoryRectangular:
            rectangular(sample, time: time)
        case .systemMedium:
            medium(sample, time: time)
        default:
            small(sample, time: time)
        }
    }

    // MARK: - Petit : l'anneau de charge, la production et la maison

    private func small(_ sample: PhoneWidgetSample, time: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                if compact {
                    LevelValue(soc: sample.soc)
                } else {
                    PhoneSocRing(soc: sample.soc, lineWidth: 7)
                        .frame(width: 62, height: 62)
                }
                Spacer(minLength: 0)
                PowerValue(watts: sample.solar, symbol: "sun.max.fill", color: Palette.solar,
                           label: "Production solaire")
                PowerValue(watts: sample.home, symbol: "house.fill", color: Palette.home,
                           label: sample.grid == .unknown ? "Fourni par la batterie et le solaire" : "Maison")
            }
            .opacity(sample.stale ? 0.55 : 1)
            MeasureTime(text: time, stale: sample.stale)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Moyen : batterie, puis solaire / maison / réseau

    private func medium(_ sample: PhoneWidgetSample, time: String) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(spacing: 6) {
                PhoneSocRing(soc: sample.soc, lineWidth: 10)
                    .frame(width: compact ? 78 : 92, height: compact ? 78 : 92)
                Text("Batterie")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .opacity(sample.stale ? 0.55 : 1)
            VStack(alignment: .leading, spacing: compact ? 3 : 10) {
                Group {
                    Row(title: "Solaire", watts: sample.solar,
                        symbol: "sun.max.fill", color: Palette.solar)
                    Row(title: sample.grid == .unknown ? "Fourni" : "Maison", watts: sample.home,
                        symbol: "house.fill", color: Palette.home)
                    gridRow(sample.grid)
                }
                .opacity(sample.stale ? 0.55 : 1)
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    MeasureTime(text: time, stale: sample.stale)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func gridRow(_ grid: PhoneWidgetSample.Grid) -> some View {
        switch grid {
        case .fromGrid(let watts):
            Row(title: "Du réseau", watts: watts,
                symbol: "bolt.horizontal.fill", color: Palette.grid)
        case .toGrid(let watts):
            Row(title: "Vers le réseau", watts: watts,
                symbol: "bolt.horizontal.fill", color: Palette.grid)
        case .unknown:
            EmptyView()
        case .unmeasured:
            Row(title: "Réseau", watts: nil,
                symbol: "bolt.horizontal.fill", color: Palette.grid)
        }
    }

    // MARK: - Écran verrouillé

    private func rectangular(_ sample: PhoneWidgetSample, time: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label {
                Text(verbatim: PhoneWidgetFormat.percent(sample.soc))
            } icon: {
                Image(systemName: PhoneWidgetBattery.symbol(sample.soc))
            }
            .font(.headline.monospacedDigit())
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Batterie"))
            .accessibilityValue(Text(verbatim: Spoken.level(sample.soc)))
            Label {
                Text(verbatim: Format.wattsCompact(sample.solar))
            } icon: {
                Image(systemName: "sun.max.fill")
            }
            .font(.body.monospacedDigit())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Production solaire"))
            .accessibilityValue(Text(verbatim: Spoken.power(sample.solar, digits: 1)))
            Label {
                Text(verbatim: time)
            } icon: {
                Image(systemName: sample.stale ? "clock.badge.exclamationmark" : "clock")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MeasureTime.spoken(time, stale: sample.stale))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Messages (pas de mesure à montrer)

    @ViewBuilder
    private func message(_ text: Text, short: LocalizedStringKey, symbol: String) -> some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol).font(.title3)
            }
            .accessibilityLabel(text)
        case .accessoryInline:
            Label { Text(short) } icon: { Image(systemName: symbol) }
        case .accessoryRectangular:
            Label { text.font(.caption) } icon: { Image(systemName: symbol) }
                .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                text
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Glyphe de niveau de charge : mêmes seuils que le widget Mac (BatteryLevel).
enum PhoneWidgetBattery {
    static func symbol(_ soc: Double?) -> String {
        guard let soc else { return "battery.100percent" }
        switch BatteryLevel.severity(soc) {
        case .low: return "battery.0percent"
        case .warning: return "battery.25percent"
        case .normal: return "battery.100percent"
        }
    }

    /// Rouge (faible) et orange (à surveiller) sont des couleurs d'état,
    /// doublées par le pourcentage ; au-delà, la teinte batterie.
    static func color(_ soc: Double?) -> Color {
        switch soc.map(BatteryLevel.severity) {
        case .low: .red
        case .warning: .orange
        default: Palette.battery
        }
    }
}

/// Anneau de charge 0–100 % avec le pourcentage au centre ; primaire en rendu teinté.
private struct PhoneSocRing: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    var soc: Double?
    var lineWidth: CGFloat

    var body: some View {
        let tint = renderingMode == .fullColor ? PhoneWidgetBattery.color(soc) : Color.primary
        ZStack {
            Circle().stroke(Color.primary.opacity(0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(soc ?? 0, 0), 100) / 100))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            Text(verbatim: PhoneWidgetFormat.percent(soc))
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(lineWidth)
        }
        .padding(lineWidth / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Batterie"))
        .accessibilityValue(Text(verbatim: Spoken.level(soc)))
    }
}

/// Niveau en une ligne, sans anneau (petit widget, texte agrandi).
private struct LevelValue: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    var soc: Double?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: PhoneWidgetBattery.symbol(soc))
                .imageScale(.small)
                .foregroundStyle(renderingMode == .fullColor ? PhoneWidgetBattery.color(soc) : Color.primary)
                .widgetAccentable()
            Text(verbatim: PhoneWidgetFormat.percent(soc))
                .monospacedDigit()
        }
        .font(.system(.headline, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Batterie"))
        .accessibilityValue(Text(verbatim: Spoken.level(soc)))
    }
}

/// Puissance avec son glyphe dans la teinte du rôle (petit widget).
private struct PowerValue: View {
    @ScaledMetric(relativeTo: .headline) private var glyphWidth = 18.0
    var watts: Double
    var symbol: String
    var color: Color
    var label: LocalizedStringKey

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: glyphWidth)
            Text(verbatim: Format.wattsCompact(watts))
                .font(.system(.headline, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: Spoken.power(watts, digits: 1)))
    }
}

/// Ligne « glyphe, rôle … valeur » du widget moyen.
private struct Row: View {
    @ScaledMetric(relativeTo: .subheadline) private var glyphWidth = 20.0
    var title: LocalizedStringKey
    /// Nil : non mesuré.
    var watts: Double?
    var symbol: String
    var color: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: glyphWidth)
            Text(title)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 4)
            Text(verbatim: watts.map { Format.wattsCompact($0) } ?? String(localized: "non mesuré"))
                .font(.system(.headline, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(watts.map { Spoken.power($0, digits: 1) } ?? String(localized: "non mesuré"))
    }
}

/// Heure de la mesure ; ancienne, en texte plein avec une horloge d'alerte orange
/// (l'orange se lit mal en petit texte).
private struct MeasureTime: View {
    var text: String
    var stale: Bool

    var body: some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: stale ? "clock.badge.exclamationmark" : "clock")
                .foregroundStyle(stale ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
        .font(.caption)
        .foregroundStyle(stale ? .primary : .secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(text, stale: stale))
    }

    static func spoken(_ text: String, stale: Bool) -> Text {
        stale ? Text("Dernière mesure connue, \(text)") : Text("Mesure \(text)")
    }
}
