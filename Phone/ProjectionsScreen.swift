import Charts
import SwiftUI
import ZendureCore

/// Projections : niveau de la batterie sur 24 ou 48 h, verdict et bilan,
/// calculés comme sur le Mac. Une colonne fermé ; ouvert, réglages et verdict
/// d'un côté du pli, courbe de l'autre (même découpage que `NowScreen`).
struct ProjectionsScreen: View {
    @Environment(NowModel.self) private var source
    @Environment(\.scenePhase) private var scenePhase
    let model: ProjectionsModel
    @State private var lastFold: (size: CGSize, frame: CGRect)?

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let remembered = lastFold.flatMap { $0.size == proxy.size ? $0.frame : nil }
                ProjectionsContent(model: model, size: proxy.size, insets: proxy.safeAreaInsets,
                                   fold: foldFrame(in: proxy) ?? remembered)
            }
            .onGeometryChange(for: FoldSample.self) { FoldSample(size: $0.size, frame: foldFrame(in: $0)) } action: { sample in
                if let frame = sample.frame { lastFold = (sample.size, frame) }
            }
            .navigationTitle("Projections")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: scenePhase == .active ? source.sourceID : nil) {
                guard scenePhase == .active else { return }
                await model.run(source: source)
            }
            // Nil hors relevé en direct : le retour du collecteur relance aussi le calcul.
            .onChange(of: source.status == .live ? source.now.flatMap { BatteryReading(collector: $0) } : nil) {
                model.batteryChanged(source: source)
            }
            .onChange(of: model.canResume(source)) { _, resumes in
                if resumes { model.batteryChanged(source: source) }
            }
        }
    }
}

/// Contenu de Projections, sans navigation (rendu hors écran dans les tests).
struct ProjectionsContent: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: ProjectionsModel
    let size: CGSize
    var insets = EdgeInsets()
    /// Pli de l'iPhone Duo dans la vue, s'il est connu.
    var fold: CGRect?
    /// Faux pour un rendu hors écran, où `ScrollView` ne dessine rien.
    var scrolls = true
    /// Imposé par les rendus hors écran.
    var sceneStyle: SceneStyle?
    @State var cursor = SceneCursor()

    var body: some View {
        if size.width >= 600 {
            // Écran à plat ou premier passage : bande de 40 pt au centre de la fenêtre.
            let center = (insets.leading + size.width + insets.trailing) / 2 - insets.leading
            let fold = fold ?? CGRect(x: center - 20, y: 0, width: 40, height: size.height)
            HStack(alignment: .top, spacing: fold.width + 24) {
                Group {
                    if let pair = model.pair, !typeSize.stacks {
                        scene(pair.scenario).padding([.leading, .bottom])
                    } else {
                        scrolling(summary.padding(.leading))
                    }
                }
                .frame(width: max(0, fold.minX - 12))
                scrolling(VStack(spacing: 12) {
                    if model.pair != nil, !typeSize.stacks {
                        // Réglages et verdict passent à droite, avec la courbe : la scène occupe tout le panneau gauche.
                        summary
                        chart(height: max(150, size.height - 400))
                    } else {
                        chart(height: max(240, size.height - 80))
                    }
                }.padding(.trailing))
                .frame(width: max(0, size.width - fold.maxX - 12))
            }
            .modifier(CursorReset(cursor: cursor, model: model))
        } else {
            scrolling(
                VStack(spacing: 16) {
                    if let pair = model.pair, !typeSize.stacks {
                        scene(pair.scenario).frame(height: 250)
                        if let inputs = model.inputs { verdict(pair.scenario, inputs: inputs) }
                        chart(height: 170)
                        summary(verdict: false)
                    } else {
                        summary
                        chart(height: typeSize.stacks ? 320 : 200)
                    }
                }
                .padding(.horizontal)
            )
            .modifier(CursorReset(cursor: cursor, model: model))
        }
    }

    @ViewBuilder
    private func scrolling(_ content: some View) -> some View {
        if scrolls {
            ScrollView { content }
        } else {
            content.frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Scène

    /// L'installation à l'heure choisie sur la courbe ; au départ sans choix.
    private func scene(_ outcome: Outcome) -> some View {
        let start = outcome.storage.levels.first?.date ?? Date()
        return SceneCard(cursor: cursor, moment: { SceneMoment.projected(outcome, at: $0 ?? start) },
                         latitude: model.settings?.latitude, longitude: model.settings?.longitude,
                         clouds: { [model] in model.clouds(at: $0, sky: model.effectiveSky) },
                         replay: start...max(outcome.storage.summary.simulatedUntil, start), forcedStyle: sceneStyle)
    }

    // MARK: - Réglages, verdict, chiffres

    private var summary: some View { summary(verdict: true) }

    /// Sans `verdict` quand il est déjà montré sous la scène.
    private func summary(verdict showsVerdict: Bool) -> some View {
        VStack(spacing: 14) {
            Picker("Horizon", selection: $model.horizonHours) {
                Text("24 h").accessibilityLabel("24 heures").tag(24)
                Text("48 h").accessibilityLabel("48 heures").tag(48)
            }
            .pickerStyle(.segmented)
            Picker("Ciel", selection: $model.sky) {
                ForEach(ProjectionsModel.skies, id: \.self) { sky in
                    Text(Self.label(sky)).tag(sky)
                }
            }
            .pickerStyle(.segmented)
            if let notice = weatherNotice {
                Label(notice, systemImage: "cloud.sun")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let pair = model.pair, let inputs = model.inputs {
                if showsVerdict { verdict(pair.scenario, inputs: inputs) }
                figures(pair.scenario.balance, hours: inputs.horizonHours)
            } else {
                gap
            }
        }
    }

    private func verdict(_ outcome: Outcome, inputs: ProjectionInputs) -> some View {
        Text(verbatim: Self.verdict(storage: outcome.storage, balance: outcome.balance,
                                    horizonHours: inputs.horizonHours, start: inputs.start))
            .font(.title3.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Self.verdict(storage: outcome.storage, balance: outcome.balance,
                                             horizonHours: inputs.horizonHours, start: inputs.start,
                                             energy: Spoken.energy))
            .padding()
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    private func figures(_ balance: EnergyForecast.Balance, hours: Int) -> some View {
        let layout = typeSize.stacks ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Figure(title: "Soleil", wh: balance.solarWh, hours: hours,
                   symbol: "sun.max.fill", color: Palette.solar)
            Figure(title: "Maison", wh: balance.homeWh, hours: hours,
                   symbol: "house.fill", color: Palette.home)
            Figure(title: "Réseau", wh: balance.gridWh, hours: hours,
                   symbol: "bolt.horizontal.fill", color: Palette.grid)
        }
    }

    /// Ce qui manque pour calculer, en clair (comme la carte « Projection » du Mac).
    @ViewBuilder
    private var gap: some View {
        let (symbol, text) = gapMessage
        VStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol).font(.title2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } else {
                ProgressView().accessibilityHidden(true)
            }
            Text(text)
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    /// Symbole (nil pendant un chargement) et texte de l'état sans projection.
    private var gapMessage: (String?, String) {
        switch model.status {
        case .idle, .loading:
            return (nil, String(localized: "Calcul des projections…"))
        case .notConfigured:
            return ("gearshape", String(localized: "Collecteur non configuré : renseigne son adresse dans les réglages."))
        case .needsCollector:
            return ("chart.line.uptrend.xyaxis",
                    String(localized: "Les projections ne sont pas disponibles avec le compte Zendure : elles demandent un collecteur, et la position et les panneaux renseignés sur le Mac."))
        case .collectorTooOld:
            return ("arrow.down.circle", String(localized: "Mets à jour le collecteur pour voir les projections."))
        case .noSettings:
            return ("desktopcomputer",
                    String(localized: "Ouvre Zendure Monitor sur le Mac et renseigne la position et les panneaux (Réglages → Installation) pour les partager avec l'iPhone."))
        case .paused(let lastMeasure):
            if let lastMeasure {
                return ("pause.circle",
                        String(localized: "Dernière mesure à \(Self.hourFormatter.string(from: lastMeasure)) — projection en pause tant que le collecteur ne répond pas."))
            }
            return ("pause.circle", String(localized: "Projection en pause tant que le collecteur ne répond pas."))
        case .failed(let reason):
            return ("wifi.exclamationmark", reason)
        case .ready:
            // Le Mac ne publie jamais d'installation sans position ni panneaux.
            guard let inputs = model.inputs else { return (nil, String(localized: "Calcul des projections…")) }
            if !inputs.hasConsumption {
                return ("house", String(localized: "La projection attend quelques jours de mesures de consommation."))
            }
            if inputs.current == nil {
                return ("battery.0percent", String(localized: "Le niveau de la batterie n'est pas encore connu."))
            }
            return ("battery.75percent",
                    String(localized: "Il faut quelques jours de mesures de la batterie pour calibrer la projection."))
        }
    }

    /// Prévision demandée mais absente : le calcul passe au ciel clair, et le dit.
    private var weatherNotice: String? {
        guard model.status == .ready, model.sky == .forecast, model.forecastMissing else { return nil }
        if let error = model.weatherError {
            return String(localized: "Prévision météo indisponible (\(error)) : projection par ciel clair.")
        }
        return String(localized: "Prévision météo en attente : projection par ciel clair.")
    }

    // MARK: - Courbe

    private func chart(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Niveau de la batterie").font(.headline).accessibilityAddTraits(.isHeader)
            if let pair = model.pair, let inputs = model.inputs {
                ProjectionChart(storage: pair.scenario.storage,
                                // Avec le ciel neutre, la référence est la courbe elle-même.
                                reference: model.sky == .forecast ? [] : pair.reference.storage.levels,
                                domain: inputs.start...inputs.end,
                                axisHours: inputs.horizonHours > 24 ? 12 : 6,
                                cursor: typeSize.stacks ? nil : cursor)
                    .frame(height: height)
                Text("Réserve \(Int(pair.scenario.storage.floor.rounded())) % · plafond \(Int(pair.scenario.storage.ceiling.rounded())) %")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Pas encore de projection.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height / 2)
            }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Textes

    static func label(_ sky: ScenarioSettings.Sky) -> LocalizedStringKey {
        switch sky {
        case .forecast: "Prévision"
        case .clear: "Ciel clair"
        case .overcast: "Couvert"
        }
    }

    /// « La batterie tient jusqu'à 20:10. Le réseau fournira 10,5 kWh. »
    /// (le verdict du Mac, sans le prix).
    static func verdict(storage: Outcome.Storage, balance: EnergyForecast.Balance,
                        horizonHours: Int, start: Date,
                        energy: (Double) -> String = Format.kilowattHours) -> String {
        let summary = storage.summary
        let battery: String = if summary.startsAtReserve {
            String(localized: "La batterie est à sa réserve : la maison vit du soleil et du réseau.")
        } else if let date = summary.reserveReachedAt {
            String(localized: "La batterie tient jusqu'à \(clock(date, from: start)).")
        } else if storage.truncated {
            String(localized: "La batterie tient au moins jusqu'à \(clock(summary.simulatedUntil, from: start)).")
        } else {
            String(localized: "La batterie tient les \(horizonHours) heures.")
        }
        let grid: String = balance.gridWh >= 50
            ? String(localized: "Le réseau fournira \(energy(balance.gridWh)).")
            : String(localized: "Aucun recours au réseau.")
        return "\(battery) \(grid)"
    }

    /// « 20:10 », « 07:30 demain », « 18:00 après-demain ».
    static func clock(_ date: Date, from start: Date) -> String {
        let time = hourFormatter.string(from: date)
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: start) { return time }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                           to: calendar.startOfDay(for: date)).day ?? 1
        return days <= 1 ? String(localized: "\(time) demain") : String(localized: "\(time) après-demain")
    }

    static func time(_ date: Date) -> String { hourFormatter.string(from: date) }

    private static let hourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

/// Une énergie sur l'horizon, en tuile de hauteur fixe : trois côte à côte
/// restent alignées même quand un chiffre doit rétrécir.
private struct Figure: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: LocalizedStringKey
    let wh: Double
    let hours: Int
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            .font(.subheadline)
            .lineLimit(1).minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
            Text(Format.kilowattHours(wh))
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            Text("sur \(hours) h").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: typeSize.stacks ? nil : 76, alignment: .topLeading)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(Spoken.energy(wh)) sur \(hours) heures")
    }
}

/// Niveau projeté (%), réserve et plafond ; en pointillé, la même projection
/// avec la prévision météo quand un autre ciel est choisi.
struct ProjectionChart: View {
    let storage: Outcome.Storage
    let reference: [ChartPoint]
    let domain: ClosedRange<Date>
    let axisHours: Int
    /// Heure suivie avec la scène.
    var cursor: SceneCursor?

    var body: some View {
        Chart {
            RuleMark(y: .value("Réserve", storage.floor))
                .foregroundStyle(.orange)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .annotation(position: .top, alignment: .leading) {
                    Text("Réserve").font(.caption2).foregroundStyle(Color.primary)
                }
            RuleMark(y: .value("Plafond", storage.ceiling))
                .foregroundStyle(.green)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .annotation(position: .bottom, alignment: .leading) {
                    Text("Plafond").font(.caption2).foregroundStyle(Color.primary)
                }
            ForEach(Array(reference.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Heure", point.date), y: .value("%", point.value),
                         series: .value("Série", "reference"))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            ForEach(Array(storage.levels.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Heure", point.date), yStart: .value("%", 0), yEnd: .value("%", point.value))
                    .foregroundStyle(Palette.battery.opacity(0.15))
                LineMark(x: .value("Heure", point.date), y: .value("%", point.value),
                         series: .value("Série", "level"))
                    .foregroundStyle(Palette.battery)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
            }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: domain)
        .chartYAxis {
            AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Int.self) { Text("\(v) %") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: axisHours)) { value in
                AxisGridLine()
                AxisValueLabel { if let date = value.as(Date.self) { Text("\(Calendar.current.component(.hour, from: date)) h") } }
            }
        }
        .modifier(LevelSelection(cursor: cursor, levels: storage.levels))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Niveau projeté de la batterie")
        .accessibilityValue(Self.summary(levels: storage.levels, start: domain.lowerBound))
        .accessibilityChartDescriptor(ChartDescriptor(
            title: String(localized: "Niveau projeté de la batterie"),
            summary: Self.summary(levels: storage.levels, start: domain.lowerBound),
            xTitle: String(localized: "Heure"), unit: "%",
            series: [.init(name: String(localized: "Niveau"), points: points(storage.levels))]
                + (reference.isEmpty ? [] : [.init(name: String(localized: "Avec la prévision météo"),
                                                   points: points(reference))]),
            spokenValue: { Spoken.level($0) }))
    }

    private func points(_ levels: [ChartPoint]) -> [(x: String, y: Double)] {
        levels.map { (ProjectionsContent.clock($0.date, from: domain.lowerBound), $0.value) }
    }

    /// « Au départ 62 %, minimum 10 % à 04:00 demain, maximum 95 % à 14:00
    /// demain, à la fin 40 %. »
    static func summary(levels: [ChartPoint], start: Date) -> String {
        guard let first = levels.first, let last = levels.last,
              let low = levels.min(by: { $0.value < $1.value }),
              let high = levels.max(by: { $0.value < $1.value }) else { return "" }
        func clock(_ point: ChartPoint) -> String { ProjectionsContent.clock(point.date, from: start) }
        return String(localized: "Au départ \(Spoken.level(first.value)), minimum \(Spoken.level(low.value)) à \(clock(low)), maximum \(Spoken.level(high.value)) à \(clock(high)), à la fin \(Spoken.level(last.value)).")
    }
}

/// Un autre horizon ou une projection perdue : la scène repart de maintenant.
private struct CursorReset: ViewModifier {
    let cursor: SceneCursor
    let model: ProjectionsModel

    func body(content: Content) -> some View {
        content
            .onChange(of: model.horizonHours) { cursor.reset() }
            .onChange(of: model.pair == nil) { cursor.reset() }
            // Le temps a passé : l'heure choisie n'est plus dans la projection.
            .onChange(of: model.inputs?.start) { _, start in
                if let start, let date = cursor.date, date < start { cursor.reset() }
            }
    }
}

/// Glisser sur le niveau projeté choisit l'heure que montre la scène.
private struct LevelSelection: ViewModifier {
    let cursor: SceneCursor?
    let levels: [ChartPoint]

    func body(content: Content) -> some View {
        if let cursor {
            content
                .chartXSelection(value: Binding<Date?>(get: { cursor.date }, set: { date in
                    guard let date, let first = levels.first?.date, let last = levels.last?.date else { return }
                    cursor.pick(min(max(date, first), last))
                }))
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let plot = proxy.plotFrame.map({ geometry[$0] }) {
                            SceneCursorLine(cursor: cursor, x: { proxy.position(forX: $0) },
                                            y: { level(at: $0).flatMap { proxy.position(forY: $0) } },
                                            plot: plot, color: Palette.battery)
                        }
                    }
                }
        } else {
            content
        }
    }

    private func level(at date: Date) -> Double? {
        guard let next = levels.firstIndex(where: { $0.date >= date }) else { return nil }
        guard next > 0 else { return levels[0].value }
        let a = levels[next - 1], b = levels[next]
        return a.value + (b.value - a.value) * date.timeIntervalSince(a.date) / b.date.timeIntervalSince(a.date)
    }
}
