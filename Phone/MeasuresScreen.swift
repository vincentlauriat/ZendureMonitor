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
                        Label(failure, systemImage: "wifi.exclamationmark")
                            .font(.footnote).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let kind {
                        let totals = shown?.totals ?? [:]
                        PeriodBars(rows: days.compactMap { totals[$0] })
                        if shown != nil {
                            summary(PeriodCalendar.summary(kind, containing: anchor, totals: totals, today: today))
                        }
                    } else {
                        DayChart(curves: shown?.curves, height: 240)
                        if let curves = shown?.curves {
                            let day = DayTotals(curves: curves)
                            summary(PeriodSummary(day))
                        }
                    }
                }
                .padding()
            }
            .overlay { if loading && shown == nil { ProgressView() } }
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
            Spacer()
            Text(title).font(.headline)
            Spacer()
            Button("Suivant", systemImage: "chevron.right") { shift(1) }
                .labelStyle(.iconOnly)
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
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            Tile(title: "Produit", value: Format.kilowattHours(totals.solarWh),
                 symbol: "sun.max.fill", color: Palette.solar)
            Tile(title: "Consommé", value: Format.kilowattHours(totals.homeWh),
                 symbol: "house.fill", color: Palette.home)
            Tile(title: "Du réseau", value: totals.gridWh.map { Format.kilowattHours($0) } ?? String(localized: "non mesuré"),
                 symbol: "bolt.horizontal.fill", color: Palette.grid)
            Tile(title: "Autosuffisance", value: totals.selfSufficiency.map { Format.percent($0) },
                 symbol: "leaf.fill", color: .green)
        }
    }
}

/// Un bâton par jour : production et consommation côte à côte.
struct PeriodBars: View {
    let rows: [DayTotals]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Par jour").font(.headline)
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
                .frame(height: 220)
            }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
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
