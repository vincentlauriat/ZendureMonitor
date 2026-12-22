import Charts
import SwiftUI
import ZendureCore

/// Mesures : un jour (courbes), une semaine ou un mois (un bâton par jour),
/// lus sur le collecteur. Seulement ce qui a été mesuré, jamais de prévision ;
/// semaines et totaux calculés comme sur le Mac (`PeriodCalendar`).
struct MeasuresScreen: View {
    enum Period: String, CaseIterable, Identifiable {
        case day, week, month
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .day: "Jour"
            case .week: "Semaine"
            case .month: "Mois"
            }
        }
        /// Ce que font les flèches, dit par VoiceOver.
        var previous: LocalizedStringKey {
            switch self {
            case .day: "Jour précédent"
            case .week: "Semaine précédente"
            case .month: "Mois précédent"
            }
        }
        var next: LocalizedStringKey {
            switch self {
            case .day: "Jour suivant"
            case .week: "Semaine suivante"
            case .month: "Mois suivant"
            }
        }
    }

    @Environment(NowModel.self) private var model
    @Binding var period: Period
    @Binding var anchor: Date
    /// Données affichées, avec la requête (période, jours, collecteur) qui les a
    /// produites : rien d'une autre période ne s'affiche sous le titre courant.
    @State private var loaded: (key: String, curves: DayCurves?, totals: [String: DayTotals])?
    @State private var loading = false
    @State private var failure: String?

    /// Lundi en tête et semaines ISO, quelle que soit la région : comme le Mac.
    private var calendar: Calendar { PeriodCalendar.calendar }
    private var today: String { DayKey.string(from: Date()) }

    private var kind: PeriodKind? {
        switch period {
        case .day: nil
        case .week: .week
        case .month: .month
        }
    }

    /// Jours couverts, bornés à aujourd'hui.
    private var days: [String] {
        guard let kind else { return [DayKey.string(from: anchor)] }
        return PeriodCalendar.dayKeys(kind, containing: anchor).filter { $0 <= today }
    }

    private var requestKey: String {
        "\(period.rawValue)|\(days.first ?? "")|\(days.last ?? "")|\(model.server)"
    }

    private var shown: (curves: DayCurves?, totals: [String: DayTotals])? {
        guard let loaded, loaded.key == requestKey else { return nil }
        return (loaded.curves, loaded.totals)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Période", selection: $period) {
                        ForEach(Period.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    navigator
                    if let failure {
                        Label {
                            Text(failure)
                        } icon: {
                            Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                        }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let kind {
                        let totals = shown?.totals ?? [:]
                        PeriodBars(rows: days.compactMap { totals[$0] })
                        if shown != nil {
                            summary(PeriodCalendar.summary(kind, containing: anchor, totals: totals, today: today))
                        }
                    } else {
                        DayChart(curves: shown?.curves, height: 240, isToday: days.first == today)
                        if let curves = shown?.curves {
                            let day = DayTotals(curves: curves)
                            summary(PeriodSummary(day))
                        }
                    }
                }
                .padding()
            }
            .overlay {
                if loading && shown == nil { ProgressView().accessibilityLabel("Chargement des mesures") }
            }
            .navigationTitle("Mesures")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: requestKey) { await load() }
            .refreshable { await load() }
        }
    }

    // MARK: - Navigation

    private var navigator: some View {
        HStack {
            Button("Précédent", systemImage: "chevron.left") { shift(-1) }
                .labelStyle(.iconOnly)
                .accessibilityLabel(period.previous)
            Spacer()
            Text(title).font(.headline)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Suivant", systemImage: "chevron.right") { shift(1) }
                .labelStyle(.iconOnly)
                .accessibilityLabel(period.next)
                .disabled((days.last ?? today) >= today)
        }
        .buttonStyle(.bordered)
    }

    private var title: String {
        switch period {
        case .day: anchor.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week:
            String(localized: "Semaine du \(PeriodCalendar.interval(.week, containing: anchor).start.formatted(.dateTime.day().month()))")
        case .month: anchor.formatted(.dateTime.month(.wide).year())
        }
    }

    private func shift(_ step: Int) {
        if let kind {
            anchor = PeriodCalendar.shift(kind, anchor, by: step)
        } else {
            anchor = calendar.date(byAdding: .day, value: step, to: anchor) ?? anchor
        }
        // Jamais au-delà d'aujourd'hui (fin de mois reportée, etc.).
        if anchor > Date() { anchor = Date() }
    }

    // MARK: - Données

    private func load() async {
        let key = requestKey
        let days = days
        failure = nil
        loading = true
        defer { loading = false }
        if model.isDemo {
            loaded = (key, kind == nil ? DemoData.curves() : nil,
                      Dictionary(uniqueKeysWithValues: DemoData.totals(days: days).map { ($0.day, $0) }))
            return
        }
        guard let client = model.client else {
            failure = String(localized: "Collecteur non configuré")
            return
        }
        do {
            if kind == nil {
                let curves: DayCurves?
                do {
                    curves = try await client.curves(day: days[0])
                } catch CollectorClient.Failure.http(404) {
                    curves = nil
                }
                guard key == requestKey, !Task.isCancelled else { return }
                loaded = (key, curves, [:])
            } else {
                let rows = try await client.totals(from: days.first ?? today, to: days.last ?? today)
                guard key == requestKey, !Task.isCancelled else { return }
                loaded = (key, nil, Dictionary(rows.map { ($0.day, $0) }, uniquingKeysWith: { $0.merging($1) }))
            }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard key == requestKey else { return }
            failure = error.localizedDescription
        }
    }

    private func summary(_ totals: PeriodSummary) -> some View {
        TileGrid {
            Tile(title: "Produit", value: Format.kilowattHours(totals.solarWh), spoken: Spoken.energy(totals.solarWh),
                 symbol: "sun.max.fill", color: Palette.solar)
            Tile(title: "Consommé", value: Format.kilowattHours(totals.homeWh), spoken: Spoken.energy(totals.homeWh),
                 symbol: "house.fill", color: Palette.home)
            Tile(title: "Du réseau", value: totals.gridWh.map { Format.kilowattHours($0) } ?? String(localized: "non mesuré"),
                 spoken: totals.gridWh.map { Spoken.energy($0) },
                 symbol: "bolt.horizontal.fill", color: Palette.grid)
            Tile(title: "Autosuffisance", value: totals.selfSufficiency.map { Format.percent($0) },
                 spoken: totals.selfSufficiency.map { Format.percent($0) } ?? String(localized: "non mesurée"),
                 symbol: "leaf.fill", color: .green,
                 caption: totals.measuredDays > 0 && totals.selfSufficiency == nil ? Tile.lacksMeterSamples : nil)
        }
    }
}

/// Un bâton par jour : production et consommation côte à côte.
struct PeriodBars: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.dynamicTypeSize) private var typeSize
    let rows: [DayTotals]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Par jour").font(.headline).accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text("Aucune mesure sur cette période.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Chart {
                    ForEach(rows, id: \.day) { row in
                        if let date = DayKey.date(from: row.day) {
                            BarMark(x: .value("Jour", date, unit: .day),
                                    y: .value("kWh", row.solarWh / 1000))
                                .foregroundStyle(by: .value("Série", String(localized: "Produit")))
                                .position(by: .value("Série", String(localized: "Produit")))
                            BarMark(x: .value("Jour", date, unit: .day),
                                    y: .value("kWh", row.homeWh / 1000))
                                .foregroundStyle(by: .value("Série", String(localized: "Consommé")))
                                .position(by: .value("Série", String(localized: "Consommé")))
                        }
                    }
                }
                .chartForegroundStyleScale([
                    String(localized: "Produit"): Palette.solar,
                    String(localized: "Consommé"): Palette.home,
                ])
                .chartYAxisLabel("kWh")
                .chartXAxis {
                    // `.aligned` : dates centrées sous leur jour, la dernière comprise.
                    AxisMarks(preset: .aligned, values: Self.ticks(rows)) { _ in
                        AxisGridLine()
                        // Texte agrandi : le quantième seul, sinon le mois est coupé.
                        AxisValueLabel(format: typeSize.stacks ? .dateTime.day()
                                                               : .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: typeSize.stacks ? 320 : 220)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Production et consommation par jour")
                .accessibilityValue(Self.summary(rows))
                .accessibilityChartDescriptor(descriptor)
                if differentiate {
                    Text("Pour chaque jour, à gauche le produit, à droite le consommé.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    /// Graduations posées sur les jours mesurés, au milieu de leur bâton : cinq
    /// au plus, jamais deux fois la même date (graduations automatiques d'un
    /// ou deux jours).
    static func ticks(_ rows: [DayTotals]) -> [Date] {
        let dates = rows.compactMap { DayKey.date(from: $0.day)?.addingTimeInterval(12 * 3600) }
        let step = max(1, Int((Double(dates.count) / 5).rounded(.up)))
        return stride(from: 0, to: dates.count, by: step).map { dates[$0] }
    }

    private var descriptor: ChartDescriptor {
        func points(_ energy: KeyPath<DayTotals, Double>) -> [(x: String, y: Double)] {
            rows.map { (Self.dayName($0.day), $0[keyPath: energy] / 1000) }
        }
        return ChartDescriptor(
            title: String(localized: "Production et consommation par jour"), summary: Self.summary(rows),
            xTitle: String(localized: "Jour"), unit: String(localized: "kilowatt-heures"),
            series: [
                .init(name: String(localized: "Produit"), points: points(\.solarWh), isContinuous: false),
                .init(name: String(localized: "Consommé"), points: points(\.homeWh), isContinuous: false),
            ],
            spokenValue: { Spoken.energy($0 * 1000) })
    }

    /// Extrêmes de la période : « Produit : de 3,1 kilowatt-heures (lundi 14
    /// décembre) à … » ; un seul jour mesuré : sa valeur et sa date.
    static func summary(_ rows: [DayTotals]) -> String {
        func line(_ name: String, _ energy: KeyPath<DayTotals, Double>) -> String? {
            guard let low = rows.min(by: { $0[keyPath: energy] < $1[keyPath: energy] }),
                  let high = rows.max(by: { $0[keyPath: energy] < $1[keyPath: energy] }) else { return nil }
            if rows.count == 1 {
                return String(localized: "\(name) : \(Spoken.energy(low[keyPath: energy])) (\(dayName(low.day))).")
            }
            return String(localized: "\(name) : de \(Spoken.energy(low[keyPath: energy])) (\(dayName(low.day))) à \(Spoken.energy(high[keyPath: energy])) (\(dayName(high.day))).")
        }
        return [line(String(localized: "Produit"), \.solarWh), line(String(localized: "Consommé"), \.homeWh)]
            .compactMap { $0 }.joined(separator: " ")
    }

    private static func dayName(_ day: String) -> String {
        DayKey.date(from: day)?.formatted(.dateTime.weekday(.wide).day().month(.wide)
            .locale(Locale(identifier: "fr_FR"))) ?? day
    }
}

extension PeriodSummary {
    /// Résumé d'un seul jour (vue Jour).
    init(_ day: DayTotals) {
        self.init()
        elapsedDays = 1
        measuredDays = day.isMeasured ? 1 : 0
        solarWh = day.solarWh
        homeWh = day.homeWh
        chargedWh = day.chargedWh
        dischargedWh = day.dischargedWh
        gridWh = day.gridWh
        selfSufficiency = day.selfSufficiency
    }
}
