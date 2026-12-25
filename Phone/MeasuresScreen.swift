import SwiftUI
import ZendureCore

/// Mesures : les graphiques du Mac, lus sur le collecteur. Un jour (courbes),
/// une semaine, un mois ou une année (bâtons). Aujourd'hui, la prévision de
/// Projections prolonge les courbes en pointillés ; elle n'est jamais mêlée
/// aux totaux mesurés.
struct MeasuresScreen: View {
    enum Period: String, CaseIterable, Identifiable {
        case day, week, month, year
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .day: "Jour"
            case .week: "Semaine"
            case .month: "Mois"
            case .year: "Année"
            }
        }
        /// Ce que font les flèches, dit par VoiceOver.
        var previous: LocalizedStringKey {
            switch self {
            case .day: "Jour précédent"
            case .week: "Semaine précédente"
            case .month: "Mois précédent"
            case .year: "Année précédente"
            }
        }
        var next: LocalizedStringKey {
            switch self {
            case .day: "Jour suivant"
            case .week: "Semaine suivante"
            case .month: "Mois suivant"
            case .year: "Année suivante"
            }
        }
        /// Période de `PeriodCalendar` ; nil pour un jour.
        var kind: PeriodKind? {
            switch self {
            case .day: nil
            case .week: .week
            case .month: .month
            case .year: .year
            }
        }
    }

    @Environment(NowModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let projections: ProjectionsModel
    @Binding var period: Period
    @Binding var anchor: Date
    /// Données affichées, avec la requête (période, jours, source) qui les a
    /// produites : rien d'une autre période ne s'affiche sous le titre courant.
    @State private var loaded: (key: String, day: MeasuredDay?, totals: MeasuredDays?)?
    @State private var loading = false
    @State private var failure: String?
    @State private var lastFold: (size: CGSize, frame: CGRect)?

    private var range: MeasuresRange { MeasuresRange(period: period, anchor: anchor) }

    private var requestKey: String {
        let days = range.days
        // Avec la date d'aujourd'hui : passé minuit, la veille est rechargée entière.
        return "\(period.rawValue)|\(days.first ?? "")|\(days.last ?? "")|\(range.today)|\(model.sourceID)"
    }

    /// Relance le chargement : autre requête, retour au premier plan, autre jeton.
    private var loadTrigger: String { "\(requestKey)|\(scenePhase == .active)|\(model.tokenRevision)" }

    private var isShown: Bool { loaded?.key == requestKey }

    /// Courbes du jour ; aujourd'hui, celles que le relevé rafraîchit chaque
    /// minute, pour que le mesuré rejoigne la prévision.
    private var day: MeasuredDay? { liveDay ?? (isShown ? loaded?.day : nil) }

    private var liveDay: MeasuredDay? {
        guard range.isToday, !model.isDemo, let live = model.today, live.curves.day == range.today else { return nil }
        return live
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let remembered = lastFold.flatMap { $0.size == proxy.size ? $0.frame : nil }
                MeasuresContent(period: $period, anchor: $anchor, curves: day?.curves, dayTotals: day?.totals,
                                totals: isShown ? loaded?.totals?.days : nil,
                                hidden: (period == .day ? day?.hidden : isShown ? loaded?.totals?.hidden : nil) ?? [],
                                wholeHome: model.measuresWholeHome, silenceNote: silenceNote,
                                isLoaded: isShown || day != nil,
                                // Le relevé a repris : l'échec du premier chargement ne vaut plus.
                                failure: liveDay != nil && model.status == .live ? nil : failure,
                                forecast: forecast, forecastNote: range.isToday ? Self.note(projections) : nil,
                                capacityWh: model.now.flatMap { BatteryReading(collector: $0)?.batteryCapacityWh },
                                size: proxy.size, insets: proxy.safeAreaInsets, fold: foldFrame(in: proxy) ?? remembered)
            }
            .onGeometryChange(for: FoldSample.self) { FoldSample(size: $0.size, frame: foldFrame(in: $0)) } action: { sample in
                if let frame = sample.frame { lastFold = (sample.size, frame) }
            }
            .overlay {
                if loading && !isShown && day == nil { ProgressView().accessibilityLabel("Chargement des mesures") }
            }
            .navigationTitle("Mesures")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: loadTrigger) {
                guard scenePhase == .active else { return }
                await load()
                // Période en cours : le bâton d'aujourd'hui grandit encore.
                while period != .day, range.days.last == range.today,
                      (try? await Task.sleep(for: .seconds(300))) != nil {
                    await load()
                }
            }
            // Resté sur aujourd'hui, l'écran suit le changement de jour.
            .onChange(of: range.today) { previous, _ in
                anchor = MeasuresRange.following(anchor, previousToday: previous, now: Date())
            }
            // La prévision ne sert qu'à aujourd'hui, et seulement à l'écran.
            .task(id: scenePhase == .active && range.isToday ? model.sourceID : nil) {
                guard scenePhase == .active, range.isToday else { return }
                await projections.run(source: model)
            }
            .onChange(of: model.status == .live ? model.now.flatMap { BatteryReading(collector: $0) } : nil) {
                if range.isToday { projections.batteryChanged(source: model) }
            }
            .onChange(of: range.isToday && projections.canResume(model)) { _, resumes in
                if resumes { projections.batteryChanged(source: model) }
            }
            .refreshable { await load() }
        }
    }

    /// Une batterie manque aux sommes affichées.
    private var silenceNote: String? {
        if period == .day { return Self.silence(day?.silentDevices ?? 0) }
        guard isShown, let count = loaded?.totals?.incompleteDays.count, count > 0 else { return nil }
        return count == 1 ? String(localized: "1 jour sans toutes les batteries : son total est incomplet.")
            : String(localized: "\(count) jours sans toutes les batteries : leurs totaux sont incomplets.")
    }

    static func silence(_ count: Int) -> String? {
        switch count {
        case 0: nil
        case 1: String(localized: "1 batterie n'a pas de mesure : elle n'est pas comptée.")
        default: String(localized: "\(count) batteries n'ont pas de mesure : elles ne sont pas comptées.")
        }
    }

    /// Prévision d'aujourd'hui ; jamais celle de la veille passé minuit.
    private var forecast: TodayForecast? {
        guard range.isToday, let today = projections.result?.today,
              DayKey.string(from: today.now) == range.today else { return nil }
        return today
    }

    /// Pourquoi il n'y a pas de prévision solaire ; nil quand elle est là.
    static func note(_ model: ProjectionsModel) -> String? {
        switch model.status {
        case .notConfigured, .needsCollector: return nil
        case .idle, .loading: return String(localized: "Calcul de la prévision…")
        case .collectorTooOld: return String(localized: "Pas de prévision : mets à jour le collecteur.")
        case .noSettings: return String(localized: "Pas de prévision : le Mac n'a pas encore partagé l'installation.")
        case .paused: return String(localized: "Prévision en pause tant que le collecteur ne répond pas.")
        case .failed(let reason): return String(localized: "Prévision indisponible : \(reason)")
        case .ready:
            switch model.result?.today.status {
            case .ready: return nil
            case .weatherError(let reason): return String(localized: "Prévision météo indisponible : \(reason)")
            case .noSite, .noPanelArrays:
                return String(localized: "Pas de prévision : renseigne la position et les panneaux sur le Mac.")
            case .loadingWeather, nil: return String(localized: "Prévision météo en attente.")
            }
        }
    }

    // MARK: - Données

    private func load() async {
        let key = requestKey
        let range = range
        let days = range.days
        failure = nil
        loading = true
        defer { loading = false }
        guard let source = model.source else {
            failure = String(localized: "Choisis d'où viennent tes mesures dans Réglages.")
            return
        }
        do {
            if period == .day {
                let day = try await source.day(range.day)
                guard key == requestKey, !Task.isCancelled else { return }
                loaded = (key, day, nil)
            } else {
                let totals = try await source.totals(from: days.first ?? range.today, to: days.last ?? range.today)
                guard key == requestKey, !Task.isCancelled else { return }
                loaded = (key, nil, totals)
            }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard key == requestKey else { return }
            failure = error.localizedDescription
        }
    }
}

/// Jours couverts par la période affichée.
struct MeasuresRange {
    let period: MeasuresScreen.Period
    let anchor: Date
    var now = Date()

    var today: String { DayKey.string(from: now) }
    var day: String { DayKey.string(from: anchor) }
    var isToday: Bool { period == .day && day == today }

    /// Jours de la période, bornés à aujourd'hui.
    var days: [String] {
        guard let kind = period.kind else { return [day] }
        return PeriodCalendar.dayKeys(kind, containing: anchor).filter { $0 <= today }
    }

    /// Date affichée après un changement de jour : aujourd'hui si on y était.
    static func following(_ anchor: Date, previousToday: String, now: Date) -> Date {
        DayKey.string(from: anchor) == previousToday ? now : anchor
    }

    var canMoveForward: Bool { (days.last ?? today) < today }

    /// Même période décalée, jamais au-delà d'aujourd'hui.
    func shifted(by step: Int) -> Date {
        let date = period.kind.map { PeriodCalendar.shift($0, anchor, by: step) }
            ?? PeriodCalendar.calendar.date(byAdding: .day, value: step, to: anchor) ?? anchor
        return min(date, now)
    }

    var title: String {
        switch period {
        case .day: anchor.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week:
            String(localized: "Semaine du \(PeriodCalendar.interval(.week, containing: anchor).start.formatted(.dateTime.day().month()))")
        case .month: anchor.formatted(.dateTime.month(.wide).year())
        case .year: anchor.formatted(.dateTime.year())
        }
    }
}

/// Contenu de Mesures, sans navigation ni réseau (rendu hors écran dans les
/// tests). Une colonne fermé ; ouvert, deux colonnes de part et d'autre du pli
/// qui défilent ensemble, pour lire la même heure sur toutes les cartes.
struct MeasuresContent: View {
    @Binding var period: MeasuresScreen.Period
    @Binding var anchor: Date
    let curves: DayCurves?
    /// Totaux du jour, quand la source les donne à part de ses courbes.
    var dayTotals: DayTotals?
    /// Nil tant que la période affichée n'est pas chargée.
    let totals: [String: DayTotals]?
    /// Courbes contredites par leur total.
    var hidden: Set<ZendureAppAPI.Quantity> = []
    /// Faux sans consommation totale ni réseau (compte Zendure).
    var wholeHome = true
    var silenceNote: String?
    let isLoaded: Bool
    var failure: String?
    var forecast: TodayForecast?
    var forecastNote: String?
    var capacityWh: Double?
    let size: CGSize
    var insets = EdgeInsets()
    /// Pli de l'iPhone Duo dans la vue, s'il est connu.
    var fold: CGRect?
    /// Faux pour un rendu hors écran, où `ScrollView` ne dessine rien.
    var scrolls = true
    @State var touch = TouchedTime()

    private var range: MeasuresRange { MeasuresRange(period: period, anchor: anchor) }

    var body: some View {
        let cards = cards
        Group {
            if size.width >= 600 {
                // Écran à plat ou premier passage : bande de 40 pt au centre de la fenêtre.
                let center = (insets.leading + size.width + insets.trailing) / 2 - insets.leading
                let fold = fold ?? CGRect(x: center - 20, y: 0, width: 40, height: size.height)
                let split = (cards.count + 1) / 2
                scrolling(
                    HStack(alignment: .top, spacing: fold.width + 24) {
                        VStack(spacing: 16) {
                            header
                            column(cards.prefix(split))
                        }
                        .padding(.leading)
                        .frame(width: max(0, fold.minX - 12))
                        VStack(spacing: 16) { column(cards.dropFirst(split)) }
                            .padding(.trailing)
                            .frame(width: max(0, size.width - fold.maxX - 12))
                    }
                    .padding(.vertical)
                )
            } else {
                scrolling(
                    VStack(spacing: 16) {
                        header
                        column(cards[...])
                    }
                    .padding()
                )
            }
        }
        .onChange(of: range.day) { touch.date = nil }
        .onChange(of: period) { touch.date = nil }
    }

    @ViewBuilder
    private func scrolling(_ content: some View) -> some View {
        if scrolls {
            ScrollView { content }
        } else {
            content.frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func column(_ cards: ArraySlice<AnyView>) -> some View {
        ForEach(cards.indices, id: \.self) { cards[$0] }
    }

    private var summary: PeriodSummary? {
        guard let kind = period.kind, let totals else { return nil }
        return PeriodCalendar.summary(kind, containing: anchor, totals: totals)
    }

    private var cards: [AnyView] {
        if let kind = period.kind {
            guard let totals, let summary else { return [] }
            return PeriodCards(kind: kind, bars: PeriodCalendar.bars(kind, containing: anchor, totals: totals),
                               summary: summary, hidden: hidden, wholeHome: wholeHome).cards
        }
        return DayCards(day: range.day, curves: curves, dayTotals: dayTotals, hidden: hidden, wholeHome: wholeHome,
                        forecast: forecast, forecastNote: forecastNote,
                        capacityWh: capacityWh, touch: touch).cards
    }

    // MARK: - En-tête

    @ViewBuilder
    private var header: some View {
        Picker("Période", selection: $period) {
            ForEach(MeasuresScreen.Period.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        VStack(spacing: 6) {
            navigator
            if let summary, summary.measuredDays > 0 {
                Text(Self.coverage(summary)).font(.caption).foregroundStyle(.secondary)
            } else if period == .day, let note = (dayTotals ?? curves.map { DayTotals(curves: $0) }).flatMap({ Self.partialNote($0.measured()) }) {
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let silenceNote {
            Label(silenceNote, systemImage: "exclamationmark.circle")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let failure {
            Label {
                Text(failure)
            } icon: {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if isLoaded, cards.isEmpty {
            Text(range.isToday ? "Pas encore de mesure aujourd'hui."
                 : period == .day ? "Aucune mesure ce jour-là." : "Aucune mesure sur cette période.")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private var navigator: some View {
        HStack {
            Button("Précédent", systemImage: "chevron.left") { anchor = range.shifted(by: -1) }
                .labelStyle(.iconOnly)
                .accessibilityLabel(period.previous)
            Spacer()
            Text(range.title).font(.headline)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Suivant", systemImage: "chevron.right") { anchor = range.shifted(by: 1) }
                .labelStyle(.iconOnly)
                .accessibilityLabel(period.next)
                .disabled(!range.canMoveForward)
        }
        .buttonStyle(.bordered)
    }

    /// « Mesuré 14 h 00 sur 24 h 00 » ; nil quand la journée est assez mesurée.
    static func partialNote(_ measured: MeasuredShare) -> String? {
        guard measured.isPartial else { return nil }
        return String(localized: "Mesuré \(Format.duration(minutes: measured.measuredMinutes)) sur \(Format.duration(minutes: measured.expectedMinutes)) : les totaux de ce jour sont incomplets.")
    }

    /// « 22 jours mesurés sur 23, dont 2 partiels » (moins de 90 % du temps écoulé).
    static func coverage(_ summary: PeriodSummary) -> String {
        let base = summary.measuredDays == 1
            ? String(localized: "1 jour mesuré sur \(summary.elapsedDays)")
            : String(localized: "\(summary.measuredDays) jours mesurés sur \(summary.elapsedDays)")
        switch summary.partialDays {
        case 0: return base
        case 1: return String(localized: "\(base), dont 1 partiel")
        default: return String(localized: "\(base), dont \(summary.partialDays) partiels")
        }
    }
}
