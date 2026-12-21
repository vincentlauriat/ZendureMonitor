import Charts
import SwiftUI
import ZendureCore

/// Mesures : un jour (courbes), une semaine ou un mois (un bâton par jour),
/// lus sur le collecteur. Seulement ce qui a été mesuré, jamais de prévision.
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
    @State private var period: Period = .day
    @State private var anchor = Date()
    @State private var curves: DayCurves?
    @State private var rows: [DayTotals] = []
    @State private var loading = false
    @State private var failure: String?

    private var calendar: Calendar { .current }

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
                    if period == .day {
                        DayChart(curves: curves, height: 240)
                        if let curves { summary(DayTotals(curves: curves)) }
                    } else {
                        PeriodBars(rows: rows)
                        if !rows.isEmpty { summary(total(rows)) }
                    }
                }
                .padding()
            }
            .overlay { if loading && curves == nil && rows.isEmpty { ProgressView() } }
            .navigationTitle("Mesures")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: "\(period.rawValue)-\(range.from)-\(model.server)") { await load() }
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
                .disabled(range.to >= DayKey.string(from: Date()))
        }
        .buttonStyle(.bordered)
    }

    private var title: String {
        switch period {
        case .day: anchor.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week: String(localized: "Semaine du \(start.formatted(.dateTime.day().month()))")
        case .month: anchor.formatted(.dateTime.month(.wide).year())
        }
    }

    private func shift(_ step: Int) {
        let component: Calendar.Component = switch period {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        anchor = calendar.date(byAdding: component, value: step, to: anchor) ?? anchor
    }

    private var start: Date {
        switch period {
        case .day: calendar.startOfDay(for: anchor)
        case .week: calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor
        case .month: calendar.dateInterval(of: .month, for: anchor)?.start ?? anchor
        }
    }

    /// Jours couverts, bornés à aujourd'hui.
    private var days: [String] {
        let count = switch period {
        case .day: 1
        case .week: 7
        case .month: calendar.range(of: .day, in: .month, for: anchor)?.count ?? 30
        }
        let today = calendar.startOfDay(for: Date())
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .filter { $0 <= today }
            .map { DayKey.string(from: $0) }
    }

    private var range: (from: String, to: String) {
        (days.first ?? DayKey.string(from: start), days.last ?? DayKey.string(from: start))
    }

    // MARK: - Données

    private func load() async {
        failure = nil
        loading = true
        defer { loading = false }
        if model.isDemo {
            curves = period == .day ? DemoData.curves() : nil
            rows = period == .day ? [] : DemoData.totals(days: days)
            return
        }
        guard let client = model.client else {
            failure = String(localized: "Collecteur non configuré")
            return
        }
        do {
            if period == .day {
                rows = []
                curves = try await client.curves(day: range.from)
            } else {
                curves = nil
                rows = try await client.totals(from: range.from, to: range.to)
            }
        } catch CollectorClient.Failure.http(404) {
            curves = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            failure = error.localizedDescription
        }
    }

    /// Somme d'une période ; l'autosuffisance pondérée par l'énergie des
    /// tranches où le Smart CT a répondu (comme sur le Mac).
    private func total(_ rows: [DayTotals]) -> DayTotals {
        DayTotals(day: range.from,
                  solarWh: rows.reduce(0) { $0 + $1.solarWh },
                  homeWh: rows.reduce(0) { $0 + $1.homeWh },
                  chargedWh: rows.reduce(0) { $0 + $1.chargedWh },
                  dischargedWh: rows.reduce(0) { $0 + $1.dischargedWh },
                  gridToHomeWh: rows.reduce(0) { $0 + $1.gridToHomeWh },
                  homeSlots: rows.reduce(0) { $0 + $1.homeSlots },
                  gridSamples: rows.reduce(0) { $0 + $1.gridSamples },
                  matchedHomeWh: rows.reduce(0) { $0 + ($1.matchedHomeWh ?? 0) },
                  matchedGridWh: rows.reduce(0) { $0 + ($1.matchedGridWh ?? 0) },
                  matchedSlots: rows.reduce(0) { $0 + ($1.matchedSlots ?? 0) })
    }

    private func summary(_ totals: DayTotals) -> some View {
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
