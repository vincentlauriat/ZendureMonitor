import Charts
import SwiftUI
import ZendureCore

/// « Maintenant » : flux en rubans (héros), quatre tuiles Solaire / Batterie /
/// Maison / Réseau, la courbe du jour et les économies du jour.
struct NowScreen: View {
    @EnvironmentObject private var monitor: Monitor

    var body: some View {
        ScrollView {
            NowContent()
                .padding(20)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ConnectionStatusPill()
            }
        }
    }
}

/// Contenu de « Maintenant », séparé du ScrollView (rendable hors fenêtre).
struct NowContent: View {
    @EnvironmentObject private var monitor: Monitor

    var body: some View {
        let status = ConnectionStatus(monitor: monitor)
        VStack(alignment: .leading, spacing: 16) {
            if status.isCloud { CloudReadOnlyBadge(autoSwitched: monitor.autoSwitchedToCloud) }
            banners(status)
            if let state = monitor.state {
                Group {
                    flowCard(state)
                    NowTiles(state: state)
                    TodayCard()
                    savingsLine
                }
                .opacity(status.isStale ? 0.55 : 1)
            } else {
                emptyState
            }
        }
    }

    // MARK: - Bandeaux

    @ViewBuilder
    private func banners(_ status: ConnectionStatus) -> some View {
        if status.isStale, let updatedAt = monitor.state?.updatedAt {
            banner(String(localized: "Hors ligne — dernières données à \(updatedAt.formatted(date: .omitted, time: .standard))"),
                   systemImage: "exclamationmark.triangle.fill", retry: true)
        }
        if let partial = monitor.partialMessage {
            banner(partial, systemImage: "exclamationmark.triangle.fill", retry: false)
        }
        if monitor.localNetworkDenied {
            LocalNetworkHint { monitor.restart() }
        }
    }

    private func banner(_ text: String, systemImage: String, retry: Bool) -> some View {
        HStack(spacing: 10) {
            Label(text, systemImage: systemImage)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if retry {
                Button("Réessayer") { monitor.restart() }
            }
        }
        .font(.callout)
        .padding(12)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    // MARK: - Flux

    private func flowCard(_ state: DeviceState) -> some View {
        NowCard(title: "Flux d'énergie", systemImage: "arrow.triangle.swap") {
            SankeyFlowView(state: state, ctTotalPower: monitor.ctReport?.totalPower)
                .frame(height: 280)
        }
    }

    // MARK: - Économies

    private var savingsLine: some View {
        let savings = Format.savings(wh: monitor.energyTodayWh, pricePerKWh: monitor.kwhPrice,
                                     co2GramsPerKWh: monitor.co2Factor)
        return Label {
            Text("Économies du jour ≈ \(savings.money) · \(savings.co2) de CO₂ évités")
                .monospacedDigit()
        } icon: {
            Image(systemName: "leaf.fill")
                .foregroundStyle(EnergyPalette.battery)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    // MARK: - États vides

    @ViewBuilder
    private var emptyState: some View {
        if let error = monitor.lastError {
            ContentUnavailableView {
                Label("Pas de données", systemImage: "sun.max.trianglebadge.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Réessayer") { monitor.restart() }
            }
            .frame(maxWidth: .infinity, minHeight: 360)
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Connexion au SolarFlow en cours…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 360)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Tuiles

private struct NowTiles: View {
    @EnvironmentObject private var monitor: Monitor
    let state: DeviceState
    @State private var showingLimits = false

    var body: some View {
        // Quatre tuiles sur une ligne quand la place le permet, sinon 2 × 2 —
        // jamais 3 + 1.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                solarTile.frame(minWidth: 200)
                batteryTile.frame(minWidth: 200)
                homeTile.frame(minWidth: 200)
                gridTile.frame(minWidth: 200)
            }
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow { solarTile; batteryTile }
                GridRow { homeTile; gridTile }
            }
        }
        .sheet(isPresented: $showingLimits) {
            AdjustLimitsSheet()
                .environmentObject(monitor)
        }
    }

    private var solarTile: some View {
        NowTile(title: "Solaire", systemImage: "sun.max.fill", tint: EnergyPalette.solar,
                value: Format.watts(state.solarInputPower),
                caption: String(localized: "\(Format.kilowattHours(monitor.energyTodayWh)) aujourd'hui"))
    }

    private var batteryTile: some View {
        let soc = state.electricLevel ?? 0
        return NowTile(title: "Batterie", systemImage: state.batteryFlow > 5 ? "battery.100percent.bolt" : "battery.75percent",
                       tint: EnergyPalette.battery,
                       value: state.electricLevel.map { "\(Int($0)) %" } ?? "—",
                       caption: batteryCaption) {
            VStack(spacing: 3) {
                ReserveRing(soc: soc, reserve: state.socMin)
                    .frame(width: 56, height: 56)
                // Raccourci vers la feuille de l'écran Appareils ; en Cloud elle
                // reste ouverte, en lecture seule.
                Button {
                    showingLimits = true
                } label: {
                    Label("Ajuster les limites…", systemImage: "slider.horizontal.3")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(Text("Réserve, charge maximale, injection, mode AC et limites de puissance"))
            }
        }
        .accessibilityAction(named: Text("Ajuster les limites…")) { showingLimits = true }
    }

    private var batteryCaption: String {
        var parts: [String] = []
        if state.batteryFlow > 5 {
            parts.append(String(localized: "Charge \(Format.watts(state.batteryFlow))"))
        } else if state.batteryFlow < -5 {
            parts.append(String(localized: "Décharge \(Format.watts(-state.batteryFlow))"))
            if let minutes = state.remainOutMinutes {
                parts.append(String(localized: "autonomie \(Format.duration(minutes: minutes))"))
            }
        } else {
            parts.append(String(localized: "Au repos"))
        }
        if let reserve = state.socMin {
            parts.append(String(localized: "réserve \(Int(reserve)) %"))
        }
        return parts.joined(separator: " · ")
    }

    private var homeTile: some View {
        let total = monitor.ctReport.map {
            EnergyMath.homeTotal(ctTotal: $0.totalPower, gridIn: state.gridInputPower,
                                 outputHome: state.outputHomePower)
        }
        return NowTile(title: "Maison", systemImage: "house.fill", tint: EnergyPalette.home,
                       value: Format.watts(total ?? state.outputHomePower),
                       caption: total != nil
                           ? String(localized: "Mesurée avec le Smart CT")
                           : String(localized: "via SolarFlow seulement"))
    }

    @ViewBuilder
    private var gridTile: some View {
        if let ct = monitor.ctReport {
            let importing = ct.totalPower >= 0
            NowTile(title: "Réseau", systemImage: "bolt.horizontal.fill", tint: EnergyPalette.grid,
                    value: (importing ? "↓ " : "↑ ") + Format.watts(abs(ct.totalPower)),
                    caption: [importing ? String(localized: "Soutirage") : String(localized: "Injection"),
                              String(localized: "\(Format.kilowattHours(monitor.mergedTodayCurves.gridToHomeWh)) aujourd'hui")]
                        .joined(separator: " · "))
        } else {
            NowTile(title: "Réseau", systemImage: "bolt.horizontal.fill", tint: EnergyPalette.grid,
                    value: "—",
                    caption: monitor.ctConfigured
                        ? String(localized: "Smart CT injoignable")
                        : String(localized: "Non mesuré sans Smart CT"))
        }
    }
}

/// Tuile : titre et glyphe teintés, valeur en grand, légende ; accessoire
/// optionnel à droite (anneau de la batterie).
private struct NowTile<Accessory: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let tint: Color
    let value: String
    let caption: String
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .symbolRenderingMode(.hierarchical)
                    .labelStyle(TintedIconLabelStyle(tint: tint))
                Text(value)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            accessory()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: "\(value), \(caption)"))
    }
}

extension NowTile where Accessory == EmptyView {
    init(title: LocalizedStringKey, systemImage: String, tint: Color, value: String, caption: String) {
        self.init(title: title, systemImage: systemImage, tint: tint, value: value, caption: caption) { EmptyView() }
    }
}

private struct TintedIconLabelStyle: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

/// Anneau de charge sur une échelle fixe 0–100 %, avec un repère à la réserve
/// (plancher de décharge) quand elle est connue.
private struct ReserveRing: View {
    let soc: Double
    let reserve: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 7)
            Circle()
                .trim(from: 0, to: min(max(soc, 0), 100) / 100)
                .stroke(EnergyPalette.soc(soc), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let reserve, reserve > 0, reserve < 100 {
                // Repère radial à travers l'anneau, à l'angle de la réserve.
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 2, height: 11)
                    .offset(y: -24)
                    .rotationEffect(.degrees(reserve / 100 * 360))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: soc)
        .accessibilityHidden(true)
    }
}

// MARK: - Aujourd'hui

/// Courbe du jour : production solaire (aire), consommation maison (trait),
/// prévision solaire en pointillés quand la position, les champs de panneaux
/// et la météo sont connus ; repère « maintenant ».
private struct TodayCard: View {
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var projections: ProjectionService

    private struct Point: Identifiable {
        let id: String
        let series: String
        let date: Date
        let kw: Double
    }

    var body: some View {
        let curves = monitor.mergedTodayCurves
        let midnight = Monitor.date(fromDayKey: curves.day) ?? Calendar.current.startOfDay(for: .now)
        let nextMidnight = Calendar.current.date(byAdding: .day, value: 1, to: midnight)
            ?? midnight.addingTimeInterval(24 * 3600)
        let solar = Self.points(curves.solar.means, series: "solar", from: midnight)
        let home = Self.points(curves.home.means, series: "home", from: midnight)
        // Même prévision que Mesures et Soleil, calée sur les jours mesurés.
        let forecast = (projections.snapshot?.today.solar ?? []).map {
            Point(id: "f\($0.date.timeIntervalSince1970)", series: "forecast", date: $0.date, kw: $0.value)
        }
        NowCard(title: "Aujourd'hui", systemImage: "chart.xyaxis.line") {
            if solar.isEmpty && home.isEmpty {
                Text("La courbe du jour se remplit au fil des mesures.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                selfSufficiency(DayTotals(curves: curves).selfSufficiency)
                chart(solar: solar, home: home, forecast: forecast, domain: midnight...nextMidnight)
                HStack(spacing: 16) {
                    legend("Solaire", color: EnergyPalette.solar, dashed: false)
                    legend("Maison", color: EnergyPalette.home, dashed: false)
                    if !forecast.isEmpty {
                        legend("Prévu", color: EnergyPalette.solar, dashed: true)
                    }
                }
            }
        }
    }

    /// Autosuffisance depuis minuit, même calcul que Mesures ; absente sans Smart CT.
    @ViewBuilder
    private func selfSufficiency(_ ratio: Double?) -> some View {
        if ratio != nil || monitor.ctConfigured {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Autosuffisance").font(.callout).foregroundStyle(.secondary)
                Text(verbatim: Format.percent(ratio))
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Group {
                    if ratio != nil {
                        Text("de la consommation sans le réseau")
                    } else {
                        Text("Pas assez de mesures du Smart CT.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func chart(solar: [Point], home: [Point], forecast: [Point], domain: ClosedRange<Date>) -> some View {
        Chart {
            ForEach(solar) { point in
                AreaMark(x: .value("Heure", point.date), y: .value("kW", point.kw),
                         series: .value("Série", point.series))
                    .foregroundStyle(EnergyPalette.solar.opacity(0.22))
                LineMark(x: .value("Heure", point.date), y: .value("kW", point.kw),
                         series: .value("Série", point.series))
                    .foregroundStyle(EnergyPalette.solar)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            ForEach(forecast) { point in
                LineMark(x: .value("Heure", point.date), y: .value("kW", point.kw),
                         series: .value("Série", point.series))
                    .foregroundStyle(EnergyPalette.solar)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            ForEach(home) { point in
                LineMark(x: .value("Heure", point.date), y: .value("kW", point.kw),
                         series: .value("Série", point.series))
                    .foregroundStyle(EnergyPalette.home)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .interpolationMethod(.stepCenter)
            }
            RuleMark(x: .value("Maintenant", Date.now))
                .foregroundStyle(Color.primary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartXScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(verbatim: "\(number.formatted(.number.precision(.fractionLength(0...1)))) kW")
                    }
                }
            }
        }
        .frame(height: 180)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: String(localized: "Aujourd'hui"), xTitle: String(localized: "Heure"), unit: "kW",
            series: [
                .init(name: String(localized: "Solaire"), points: solar.map { ($0.date.formatted(date: .omitted, time: .shortened), $0.kw) }),
                .init(name: String(localized: "Maison"), points: home.map { ($0.date.formatted(date: .omitted, time: .shortened), $0.kw) }),
                .init(name: String(localized: "Prévu"), points: forecast.map { ($0.date.formatted(date: .omitted, time: .shortened), $0.kw) }),
            ].filter { !$0.points.isEmpty }))
    }

    private func legend(_ label: LocalizedStringKey, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Capsule()
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [3, 3] : []))
                .frame(width: 18, height: 2)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private static func points(_ means: [Double?], series: String, from midnight: Date) -> [Point] {
        means.enumerated().compactMap { index, value in
            guard let value else { return nil }
            let date = midnight.addingTimeInterval(Double(index * DayCurves.bucketMinutes * 60))
            return Point(id: "\(series)\(index)", series: series, date: date, kw: max(0, value) / 1000)
        }
    }
}

// MARK: - Carte

/// Carte de contenu opaque (pas de verre dans la couche de contenu).
struct NowCard<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
