import SwiftUI
import ZendureCore

/// Inspecteur de Soleil : ce que vaut l'instant affiché, l'ombre du quartier,
/// les repères du jour, puis les champs de panneaux. Les curseurs
/// d'orientation écrivent `sunArrays` : les panneaux pivotent dans la scène
/// pendant le geste.
struct SunRoadSidebar: View {
    @EnvironmentObject private var projections: ProjectionService
    let moment: SunMoment
    /// Nébulosité (%) à l'instant affiché.
    let cloud: Double?
    /// Ciel prévu à cet instant, avec son rayonnement quand la météo le donne.
    let sky: SolarForecast.CloudCover?
    let correction: SolarCorrection
    /// Le modèle est calé sur des mesures (et non laissé à 1).
    let learntGain: Bool
    @ObservedObject var weather: WeatherService
    let latitude: Double
    let longitude: Double
    let isLive: Bool
    @Binding var picking: SunRoadPicking

    @AppStorage(PanelArrayStore.key) private var arraysJSON: String = ""
    @State private var showsSunDetails = false
    @State private var dayCache = DayCache()

    private var arrays: [PanelArray] { PanelArrayStore.decode(arraysJSON) }
    private var date: Date { moment.date }

    var body: some View {
        let sun = SunCalc.compute(at: date, latitude: latitude, longitude: longitude)
        let day = dayCache.facts(on: date, latitude: latitude, longitude: longitude,
                                 arrays: arrays, correction: correction)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                momentCard(sun)
                shadeCard(day.shade)
                sunCard(sun)
                weatherCard
                arraysCard(sun, day: day)
            }
            .padding(12)
        }
    }

    private func binding(for id: UUID) -> Binding<PanelArray> {
        Binding(
            get: { arrays.first { $0.id == id } ?? PanelArray(peakWatts: 0) },
            set: { updated in
                var list = arrays
                guard let index = list.firstIndex(where: { $0.id == id }) else { return }
                list[index] = updated
                arraysJSON = PanelArrayStore.encode(list)
            }
        )
    }

    // MARK: - L'instant affiché

    private func momentCard(_ sun: SunCalc.Ephemeris) -> some View {
        MetricCard(title: "Production", systemImage: "sun.max.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: moment.solar.map(Format.watts) ?? "—")
                        .font(.system(.title, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    Text(SunRoadView.sourceLabel(moment.source))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if arrays.isEmpty {
                    note("Décrivez vos champs de panneaux dans Réglages → Installation pour comparer la production à ce que le soleil permet.")
                } else if sun.elevation <= 0 {
                    note("Le soleil est sous l'horizon.")
                } else {
                    expectedRows(moment.source == .forecast ? quarterSun : sun)
                }
                if moment.source != .forecast {
                    Button("Voir cette journée dans Mesures") {
                        HistoryNavigation.shared.show(.history(day: DayKey.string(from: date)))
                        MainNavigation.shared.show(.energy)
                    }
                } else {
                    Button("Ouvrir Projections") { MainNavigation.shared.show(.projections) }
                }
            }
            .controlSize(.small)
        }
    }

    /// Le soleil au début du quart d'heure prévu : la prévision vaut pour tout
    /// le quart d'heure, le ciel clair doit être pris au même instant.
    private var quarterSun: SunCalc.Ephemeris {
        let start = (date.timeIntervalSince1970 / SunTimeline.step).rounded(.down) * SunTimeline.step
        return SunCalc.compute(at: Date(timeIntervalSince1970: start), latitude: latitude, longitude: longitude)
    }

    /// Mesuré face à attendu. L'attendu tient compte des nuages quand on les
    /// connaît, du calage et de l'ombre ; le libellé dit lesquels.
    @ViewBuilder
    private func expectedRows(_ sun: SunCalc.Ephemeris) -> some View {
        let model = SolarGeometry.clearSkyWatts(for: arrays, sunElevation: sun.elevation,
                                                sunAzimuth: sun.azimuth, correction: correction)
        // Même calcul que la prévision, pour le même chiffre que Mesures.
        let expected = sky.map {
            SolarForecast.watts($0, arrays: arrays, sunElevation: sun.elevation, sunAzimuth: sun.azimuth,
                                correction: correction)
        }
        let clear = max(model, expected ?? 0)
        VStack(spacing: 5) {
            LegendRow(color: EnergyPalette.solar.opacity(0.45), label: "Possible par ciel clair", value: Format.watts(clear))
            if let expected, moment.source != .forecast {
                LegendRow(color: EnergyPalette.solar.opacity(0.7), label: "Estimation avec ces nuages", value: Format.watts(expected))
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Ombre du quartier

    @ViewBuilder
    private func shadeCard(_ day: Shading.Day?) -> some View {
        if !arrays.isEmpty {
            MetricCard(title: "Ombre du quartier", systemImage: "building.2.fill") {
                VStack(alignment: .leading, spacing: 10) {
                    if let day {
                        if day.spans.isEmpty {
                            Text("Aucun bâtiment ne fait d'ombre aux panneaux ce jour-là.")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(verbatim: day.spans.map { range($0.start, $0.end) }.joined(separator: "\n"))
                                .font(.callout.weight(.medium).monospacedDigit())
                            LegendRow(color: .gray, label: "Perdu par ciel clair",
                                      value: Format.kilowattHours(day.lostWh) + " · "
                                          + "\(Int((day.lostWh / max(day.clearSkyWh, 1) * 100).rounded())) %")
                        }
                        note("Calculé avec les hauteurs d'OpenStreetMap, 6 m quand elles manquent. Arbres et relief non compris.")
                    } else if arrays.contains(where: { $0.placement != nil }) {
                        note("Le quartier n'est pas encore chargé : l'ombre sera calculée ensuite.")
                    } else {
                        note("Indiquez où sont posés vos panneaux : l'app calculera quand les bâtiments voisins leur font de l'ombre, et en tiendra compte dans les prévisions.")
                    }
                    ForEach(Array(arrays.enumerated()), id: \.element.id) { index, array in
                        placementRow(array, index: index)
                    }
                }
                .controlSize(.small)
            }
        }
    }

    private func placementRow(_ array: PanelArray, index: Int) -> some View {
        HStack(spacing: 8) {
            if arrays.count > 1 {
                Text(verbatim: SunRoadArrayRow.name(array, index: index))
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
            }
            if picking == .panels(array.id) {
                Button("Annuler") { picking = .none }
            } else if array.placement == nil {
                Button("Placer les panneaux…") { picking = .panels(array.id) }
            } else {
                Button("Déplacer…") { picking = .panels(array.id) }
                Button("Retirer l'emplacement") {
                    var cleared = array
                    cleared.placement = nil
                    binding(for: array.id).wrappedValue = cleared
                    projections.siteChanged()
                }
            }
        }
    }

    // MARK: - Soleil

    private func sunCard(_ sun: SunCalc.Ephemeris) -> some View {
        MetricCard(title: "Soleil", systemImage: "sun.horizon.fill",
                   collapseKey: "sunroadCollapseEphemeris", collapsedSummary: range(sun.sunrise, sun.sunset)) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 5) {
                    plainRow("Lever – coucher", range(sun.sunrise, sun.sunset))
                    plainRow("Midi solaire", time(sun.solarNoon))
                    plainRow("Hauteur", String(format: "%.0f° (max %.0f°)", sun.elevation, sun.maxElevation))
                    plainRow("Direction", "\(Int(sun.azimuth.rounded()))° · " + Cardinal.label(azimuth: sun.azimuth))
                    plainRow("Durée du jour", Format.duration(minutes: sun.daylight / 60))
                }
                DisclosureGroup(isExpanded: $showsSunDetails) {
                    sunDetails(sun).padding(.top, 6)
                } label: {
                    Text("Crépuscules et saison").font(.caption)
                }
            }
        }
    }

    private func sunDetails(_ sun: SunCalc.Ephemeris) -> some View {
        let twilight = SunCalc.twilight(on: date, latitude: latitude, longitude: longitude)
        let yesterday = SunCalc.compute(at: date.addingTimeInterval(-86400), latitude: latitude, longitude: longitude)
        return VStack(spacing: 5) {
            plainRow("Aube astronomique", time(twilight.astronomicalDawn))
            plainRow("Aube nautique", time(twilight.nauticalDawn))
            plainRow("Aube civile", time(twilight.civilDawn))
            plainRow("Heure dorée du matin", range(sun.sunrise, twilight.goldenHourMorningEnd))
            plainRow("Heure dorée du soir", range(twilight.goldenHourEveningStart, sun.sunset))
            plainRow("Crépuscule civil", time(twilight.civilDusk))
            plainRow("Crépuscule nautique", time(twilight.nauticalDusk))
            plainRow("Crépuscule astronomique", time(twilight.astronomicalDusk))
            plainRow("Durée du jour depuis la veille", signedSeconds(sun.daylight - yesterday.daylight))
            if let airMass = SolarGeometry.airMass(sunElevation: sun.elevation) {
                plainRow("Masse d'air", airMass.formatted(.number.precision(.fractionLength(2))))
            }
            if let shadow = SolarGeometry.shadowRatio(sunElevation: sun.elevation) {
                plainRow("Longueur d'ombre", String(format: String(localized: "%.1f × la hauteur"), shadow))
            }
            if let event = SunCalc.nextSolarEvent(after: date) {
                plainRow(label(for: event.kind), event.date.formatted(date: .abbreviated, time: .omitted)
                    + " · " + relative(to: event.date, from: date))
            }
        }
    }

    /// Ligne sans pastille : ici la couleur ne dirait rien.
    private func plainRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: value).font(.caption.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Météo

    private var weatherCard: some View {
        MetricCard(title: "Météo locale", systemImage: "cloud.sun.fill",
                   collapseKey: "sunroadCollapseWeather",
                   collapsedSummary: cloud.map { "\(Int($0.rounded())) %" }) {
            if let current = weather.weather {
                VStack(alignment: .leading, spacing: 8) {
                    if isLive {
                        let wmo = WMOCode.describe(current.weatherCode)
                        HStack(spacing: 8) {
                            Image(systemName: wmo.symbol).foregroundStyle(EnergyPalette.solar, .secondary)
                            Text(wmo.label)
                            Spacer()
                            Text("\(Int(current.temperature.rounded())) °C").monospacedDigit()
                        }
                        .font(.callout)
                    }
                    plainRow("Couverture nuageuse", cloud.map { "\(Int($0.rounded())) %" } ?? "—")
                    if isLive, let sunshine = current.sunshineForecastSec {
                        plainRow("Ensoleillement prévu aujourd'hui", Format.duration(minutes: sunshine / 60))
                    }
                    Text("Source : Open-Meteo, rafraîchie toutes les 30 min.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else if let error = weather.lastError {
                Text("Météo indisponible : \(error)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Chargement de la météo…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Champs de panneaux (curseurs branchés sur la 3D)

    private func arraysCard(_ sun: SunCalc.Ephemeris, day: DayCache.Facts) -> some View {
        MetricCard(title: "Panneaux", systemImage: "square.stack.3d.up",
                   collapseKey: "sunroadCollapseArrays",
                   collapsedSummary: Format.watts(arrays.reduce(0) { $0 + $1.peakWatts })) {
            if arrays.isEmpty {
                note("Décrivez vos champs de panneaux dans Réglages → Installation (puissance crête, azimut, inclinaison) : ils apparaîtront dans la scène et ici, avec leurs curseurs d'orientation.")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(arrays.enumerated()), id: \.element.id) { index, array in
                        if index > 0 { Divider() }
                        SunRoadArrayRow(array: binding(for: array.id), index: index, sun: sun,
                                        correction: correction,
                                        best: day.best[array.id],
                                        dailyWh: day.energyWh[array.id] ?? 0)
                    }
                    Divider()
                    if learntGain {
                        plainRow("Calage sur vos mesures",
                                 "× " + (correction.irradianceGain ?? correction.gain).formatted(.number.precision(.fractionLength(2))))
                        note("Rapport entre votre production réelle et le modèle, appris sur les derniers jours. Toutes les prévisions en tiennent compte.")
                    } else {
                        note("Pas encore assez de ciel dégagé mesuré pour caler le modèle sur votre production.")
                    }
                }
            }
        }
    }

    // MARK: - Textes

    private func time(_ date: Date?) -> String {
        date?.formatted(date: .omitted, time: .shortened) ?? "—"
    }

    private func range(_ start: Date?, _ end: Date?) -> String {
        guard let start, let end else { return "—" }
        return time(start) + " – " + time(end)
    }

    /// « dans 1 h 12 », « il y a 24 min », « dans 46 j » — au-delà de deux
    /// jours, un compte en heures ne dit plus rien.
    private func relative(to target: Date, from now: Date) -> String {
        let interval = target.timeIntervalSince(now)
        let magnitude = abs(interval)
        let quantity = magnitude >= 172_800
            ? String(format: String(localized: "%d j"), Int((magnitude / 86400).rounded()))
            : Format.duration(minutes: magnitude / 60)
        return interval >= 0 ? String(localized: "dans \(quantity)")
                             : String(localized: "il y a \(quantity)")
    }

    /// Écart de durée du jour, à la seconde — c'est là qu'on voit tourner l'année.
    private func signedSeconds(_ seconds: TimeInterval) -> String {
        let rounded = Int(seconds.rounded())
        let sign = rounded >= 0 ? "+" : "−"
        let absolute = abs(rounded)
        if absolute >= 60 {
            return "\(sign)\(absolute / 60) min \(String(format: "%02d", absolute % 60)) s"
        }
        return "\(sign)\(absolute) s"
    }

    private func label(for kind: SunCalc.SolarEventKind) -> LocalizedStringKey {
        switch kind {
        case .springEquinox: return "Équinoxe de printemps"
        case .summerSolstice: return "Solstice d'été"
        case .autumnEquinox: return "Équinoxe d'automne"
        case .winterSolstice: return "Solstice d'hiver"
        }
    }
}

/// Ce qui ne dépend que du jour affiché : gardé tant que le jour, les champs et
/// la correction ne changent pas (la lecture avance vingt fois par seconde).
@MainActor
final class DayCache {
    struct Facts {
        var shade: Shading.Day?
        var best: [UUID: (date: Date, watts: Double)] = [:]
        var energyWh: [UUID: Double] = [:]
    }

    private struct Key: Equatable {
        var day: Date
        var latitude, longitude: Double
        var arrays: [PanelArray]
        var correction: SolarCorrection
    }

    private var cached: (key: Key, facts: Facts)?

    func facts(on date: Date, latitude: Double, longitude: Double,
               arrays: [PanelArray], correction: SolarCorrection) -> Facts {
        let key = Key(day: Calendar.current.startOfDay(for: date), latitude: latitude, longitude: longitude,
                      arrays: arrays, correction: correction)
        if let cached, cached.key == key { return cached.facts }
        let track = SunCalc.track(on: date, latitude: latitude, longitude: longitude)
        var facts = Facts(shade: Shading.day(arrays: arrays, track: track, correction: correction))
        for array in arrays {
            facts.best[array.id] = SolarGeometry.bestMoment(for: array, track: track, correction: correction)
            facts.energyWh[array.id] = SolarGeometry.clearSkyEnergyWh(for: [array], track: track,
                                                                      correction: correction)
        }
        cached = (key, facts)
        return facts
    }
}

// MARK: - Ligne de champ (sliders) — portée de SunView

private struct SunRoadArrayRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var array: PanelArray
    var index: Int
    var sun: SunCalc.Ephemeris
    var correction: SolarCorrection
    var best: (date: Date, watts: Double)?
    var dailyWh: Double

    static func name(_ array: PanelArray, index: Int) -> String {
        array.name.isEmpty ? String(localized: "Champ \(index + 1)") : array.name
    }

    private var color: Color { ArrayPalette.color(index) }

    private var factor: Double {
        SolarGeometry.planeOfArrayFactor(for: array,
                                         sunElevation: sun.elevation,
                                         sunAzimuth: sun.azimuth)
    }

    private var incidence: Double {
        SolarGeometry.incidenceAngle(sunElevation: sun.elevation, sunAzimuth: sun.azimuth,
                                     tilt: array.tilt, azimuth: array.azimuth)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                PanelGlyph(color: color)
                    .frame(width: 18, height: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: Self.name(array, index: index))
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(verbatim: Cardinal.label(azimuth: array.azimuth) + " · "
                         + Format.watts(array.peakWatts) + " " + String(localized: "crête"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Format.watts(SolarGeometry.clearSkyWatts(for: array,
                                                                  sunElevation: sun.elevation,
                                                                  sunAzimuth: sun.azimuth,
                                                                  correction: correction)))
                        .font(.callout.monospacedDigit())
                    Text(sun.elevation > 0
                         ? String(localized: "incidence \(Int(incidence.rounded()))°")
                         : String(localized: "sous l'horizon"))
                        .font(.caption2)
                        .foregroundStyle(sun.elevation > 0 && incidence < 25 ? color : .secondary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule()
                        .fill(LinearGradient(colors: [color.opacity(0.55), color],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, factor))))
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: factor)
            }
            .frame(height: 5)
            // Réglage direct : la scène 3D suit le geste (les panneaux
            // pivotent en direct), le productible aussi.
            HStack(spacing: 12) {
                SunRoadAngleSlider(symbol: "location.north.line.fill", value: $array.azimuth,
                                   range: 0...360, step: 5, tint: color,
                                   hint: "Azimut du champ : 0° = nord, 90° = est, 180° = plein sud, 270° = ouest.")
                SunRoadAngleSlider(symbol: "angle", value: $array.tilt,
                                   range: 0...90, step: 1, tint: color,
                                   hint: "Inclinaison du champ : 0° à plat, 30° pour une toiture courante, 90° en façade.")
            }
            HStack(spacing: 8) {
                if let best {
                    Text(verbatim: String(localized: "meilleure heure") + " " + best.date.formatted(date: .omitted, time: .shortened)
                         + " · " + Format.watts(best.watts))
                }
                Spacer()
                if dailyWh > 1 {
                    Text(verbatim: String(localized: "potentiel du jour") + " " + Format.kilowattHours(dailyWh))
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

/// Curseur d'angle compact : un symbole, la piste, la valeur en degrés.
private struct SunRoadAngleSlider: View {
    var symbol: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var tint: Color
    var hint: LocalizedStringKey

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 12)
            Slider(value: $value, in: range, step: step)
                .controlSize(.mini)
                .tint(tint)
                .accessibilityLabel(Text(hint))
            Text(verbatim: "\(Int(value.rounded()))°")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
        .help(Text(hint))
    }
}
