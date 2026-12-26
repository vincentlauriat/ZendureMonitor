import SwiftUI
import ZendureCore

/// « Maintenant » : une colonne quand l'iPhone Duo est fermé (ou sur un iPhone),
/// deux panneaux quand il est ouvert — les chiffres d'un côté du pli, la
/// courbe du jour de l'autre. Mise en page par la largeur, jamais par la posture
/// (recommandation Apple) ; le pli ne sert qu'à placer la séparation.
struct NowScreen: View {
    @Environment(NowModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    let projections: ProjectionsModel
    @Binding var showingSettings: Bool
    @State private var cursor = SceneCursor()
    /// Dernier pli publié, avec la taille de vue pour laquelle il vaut.
    @State private var lastFold: (size: CGSize, frame: CGRect)?

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                content(in: proxy)
            }
            .onGeometryChange(for: FoldSample.self) { FoldSample(size: $0.size, frame: foldFrame(in: $0)) } action: { sample in
                if let frame = sample.frame { lastFold = (sample.size, frame) }
            }
            // Position, nuages et prévision du décor viennent des projections.
            .task(id: scenePhase == .active && model.measuresWholeHome ? model.sourceID : nil) {
                guard scenePhase == .active, model.measuresWholeHome else { return }
                await projections.run(source: model, every: 600)
            }
            .onChange(of: projections.canResume(model)) { _, resumes in
                if resumes { projections.batteryChanged(source: model) }
            }
            .onChange(of: model.sourceID) { cursor.reset() }
            // Un autre jour : l'heure choisie hier ne désigne plus rien.
            .onChange(of: DayKey.string(from: Date())) { cursor.reset() }
            .onChange(of: scenePhase) {
                if let date = cursor.date, !Calendar.current.isDateInToday(date) { cursor.reset() }
            }
            .navigationTitle("Maintenant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Réglages", systemImage: "gearshape") { showingSettings = true }
                }
            }
        }
    }

    @ViewBuilder
    private func content(in proxy: GeometryProxy) -> some View {
        if proxy.size.width >= 600 {
            // Le système ne publie pas toujours le pli (premier passage, écran à plat) :
            // garder le dernier connu évite que la séparation saute.
            // Écran à plat ou premier passage : bande de 40 pt au centre de la
            // fenêtre (marges de sécurité comprises), là où se trouve la charnière.
            let insets = proxy.safeAreaInsets
            let center = (insets.leading + proxy.size.width + insets.trailing) / 2 - insets.leading
            let remembered = lastFold.flatMap { $0.size == proxy.size ? $0.frame : nil }
            let fold = foldFrame(in: proxy) ?? remembered
                ?? CGRect(x: center - 20, y: 0, width: 40, height: proxy.size.height)
            let leading = fold.minX
            let gap = fold.width + 24
            let trailing = max(0, proxy.size.width - fold.maxX - 12)
            HStack(alignment: .top, spacing: gap) {
                Group {
                    if typeSize.stacks {
                        ScrollView { figures(scene: nil).padding(.leading) }
                    } else {
                        VStack(spacing: 10) {
                            StatusPill(status: model.status, updatedAt: model.updatedAt)
                            scene
                        }
                        .padding([.leading, .bottom])
                    }
                }
                .frame(width: max(0, leading - 12))
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !typeSize.stacks { details }
                        DayChart(curves: model.curves, height: max(200, proxy.size.height - 250), wholeHome: model.measuresWholeHome,
                                 notes: chartNotes, cursor: typeSize.stacks ? nil : cursor)
                        DeviceList(now: model.now)
                    }
                    .padding(.trailing)
                }
                .frame(width: trailing)
            }
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    figures(scene: typeSize.stacks ? nil : AnyView(scene.frame(height: 250)))
                    DayChart(curves: model.curves, height: 180, wholeHome: model.measuresWholeHome, notes: chartNotes,
                             cursor: typeSize.stacks ? nil : cursor)
                }
                .padding(.horizontal)
            }
        }
    }

    private var chartNotes: [String] {
        guard let today = model.today else { return [] }
        return [today.hidden.isDisjoint(with: [.solar, .supplied]) ? nil : DayCards.hiddenCurve,
                MeasuresScreen.silence(today.silentDevices)].compactMap { $0 }
    }

    /// Maintenant, ou la tranche mesurée que montre le doigt sur la courbe.
    private var scene: some View {
        let wholeHome = model.measuresWholeHome
        return SceneCard(cursor: cursor, moment: { date in
            if let date, Calendar.current.isDateInToday(date) {
                let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
                return model.today.flatMap { SceneMoment.measured($0, minute: minute, wholeHome: wholeHome) }
                    ?? SceneMoment(date: date, kind: .measured)
            }
            return model.now.map { SceneMoment(live: $0, wholeHome: wholeHome) }
        }, latitude: projections.settings?.latitude, longitude: projections.settings?.longitude,
                  clouds: { projections.clouds(at: $0, sky: .forecast) }, wholeHome: wholeHome, isStale: isStale,
                  decorNow: model.isDemo ? Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) : nil,
                  replay: model.curves == nil ? nil : Calendar.current.startOfDay(for: Date())...Date())
    }

    /// La dernière mesure ne vaut plus « maintenant ».
    private var isStale: Bool {
        switch model.status {
        case .notConfigured: false
        // Au retour dans l'app, l'état n'a pas encore changé : l'âge le dit.
        case .live, .loading: !model.isDemo && (model.now.map { Date().timeIntervalSince1970 - Double($0.ts) > 120 } ?? false)
        case .stale, .unauthorized, .unreachable, .accountError: true
        }
    }

    /// Ce que la scène ne dit pas : à côté d'elle quand le Duo est ouvert.
    private var details: some View {
        SceneTiles(now: model.now, selfSufficiency: model.selfSufficiency, lacksMeterSamples: model.lacksMeterSamples,
                   wholeHome: model.measuresWholeHome, silentDevices: model.live?.silentDevices ?? 0)
    }

    private func figures(scene: AnyView?) -> some View {
        NowFigures(now: model.now, status: model.status, updatedAt: model.updatedAt,
                   selfSufficiency: model.selfSufficiency, lacksMeterSamples: model.lacksMeterSamples,
                   wholeHome: model.measuresWholeHome, silentDevices: model.live?.silentDevices ?? 0, scene: scene)
    }
}

/// Relevé, batterie et tuiles de « Maintenant », sans défilement (rendu hors
/// écran dans les tests).
struct NowFigures: View {
    let now: CollectorNow?
    let status: NowModel.Status
    let updatedAt: Date?
    let selfSufficiency: Double?
    var lacksMeterSamples = false
    /// Faux sans consommation totale ni réseau (compte Zendure).
    var wholeHome = true
    var silentDevices = 0
    /// La scène remplace l'anneau et les tuiles qu'elle répète.
    var scene: AnyView?

    var body: some View {
        VStack(spacing: 14) {
            StatusPill(status: status, updatedAt: updatedAt)
            if let scene {
                scene
                SceneTiles(now: now, selfSufficiency: selfSufficiency, lacksMeterSamples: lacksMeterSamples,
                           wholeHome: wholeHome, silentDevices: silentDevices)
            } else {
                tiles
            }
        }
    }

    @ViewBuilder
    private var tiles: some View {
        Group {
            BatteryHero(now: now)
            if let note = MeasuresScreen.silence(silentDevices) {
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            TileGrid {
                Tile(title: "Solaire", value: now.map { Format.watts($0.solar) },
                     spoken: now.map { Spoken.power($0.solar) },
                     symbol: "sun.max.fill", color: Palette.solar)
                Tile(title: wholeHome ? "Maison" : "Fourni", value: now.map { Format.watts($0.home) },
                     spoken: now.map { Spoken.power($0.home) },
                     symbol: "house.fill", color: Palette.home,
                     caption: wholeHome ? nil : "par la batterie et le solaire")
                if wholeHome {
                Tile(title: gridTitle, value: gridValue(Format.watts), spoken: gridValue(Spoken.power),
                     symbol: "bolt.horizontal.fill", color: Palette.grid)
                Tile(title: "Autosuffisance", value: selfSufficiency.map { Format.percent($0) },
                     symbol: "leaf.fill", color: .green,
                     caption: lacksMeterSamples ? Tile.lacksMeterSamples : "depuis minuit")
                } else if let gridIn = now?.gridIn, gridIn > 0 {
                    Tile(title: "Charge secteur", value: Format.watts(gridIn), spoken: Spoken.power(gridIn),
                         symbol: "bolt.horizontal.fill", color: Palette.grid)
                }
            }
            if !wholeHome {
                Text(HomeWording.missingMeter).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var gridTitle: LocalizedStringKey {
        guard let now else { return "Réseau" }
        if let export = now.exportToGrid, export > 1 { return "Vers le réseau" }
        return now.gridToHome == nil ? "Réseau" : "Du réseau"
    }

    private func gridValue(_ format: (Double) -> String) -> String? {
        guard let now else { return nil }
        if let export = now.exportToGrid, export > 1 { return format(export) }
        return now.gridToHome.map(format) ?? String(localized: "non mesuré")
    }
}

/// Sous la scène : sens de la batterie, autosuffisance, et ce qui manque.
struct SceneTiles: View {
    let now: CollectorNow?
    let selfSufficiency: Double?
    var lacksMeterSamples = false
    var wholeHome = true
    var silentDevices = 0

    var body: some View {
        VStack(spacing: 12) {
            TileGrid {
                Tile(title: "Batterie", value: now.map { BatteryHero.flow($0, power: Format.watts) },
                     spoken: now.map { BatteryHero.flow($0, power: Spoken.power) },
                     symbol: "battery.100percent", color: Palette.battery,
                     caption: now.map { $0.packs > 0 ? "en ce moment · \(Spoken.packs($0.packs))" : "en ce moment" })
                if wholeHome {
                    Tile(title: "Autosuffisance", value: selfSufficiency.map { Format.percent($0) },
                         symbol: "leaf.fill", color: .green,
                         caption: lacksMeterSamples ? Tile.lacksMeterSamples : "depuis minuit")
                } else if let gridIn = now?.gridIn, gridIn > 0 {
                    Tile(title: "Charge secteur", value: Format.watts(gridIn), spoken: Spoken.power(gridIn),
                         symbol: "bolt.horizontal.fill", color: Palette.grid)
                }
            }
            if let note = MeasuresScreen.silence(silentDevices) {
                Label(note, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !wholeHome {
                Text(HomeWording.missingMeter).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Pli observé et taille de vue correspondante (pour `onGeometryChange`).
struct FoldSample: Equatable {
    var size: CGSize
    var frame: CGRect?
}

/// État du relevé, lu au texte et au glyphe, jamais à la seule couleur.
struct StatusPill: View {
    let status: NowModel.Status
    let updatedAt: Date?

    var body: some View {
        Label {
            // Texte neutre : l'orange et le vert sur leur propre teinte se lisent mal.
            Text(text).foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.footnote)
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        // Capsule sur une ligne ; coins fixes quand le texte agrandi en prend plusieurs.
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.spokenText ?? text)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var text: String {
        switch status {
        case .notConfigured: return String(localized: "Aucune source de mesures")
        case .loading: return String(localized: "Connexion…")
        case .live:
            return updatedAt.map { String(localized: "En direct · \($0.formatted(date: .omitted, time: .standard))") }
                ?? String(localized: "En direct")
        case .stale(let seconds): return String(localized: "Dernière mesure il y a \(seconds / 60) min")
        case .unauthorized: return String(localized: "Jeton refusé par le collecteur")
        case .unreachable(let reason): return String(localized: "Injoignable — \(reason)")
        case .accountError(let reason): return reason
        }
    }

    private var symbol: String {
        switch status {
        case .live: "dot.radiowaves.left.and.right"
        case .loading: "hourglass"
        case .notConfigured: "gearshape"
        case .stale: "clock.badge.exclamationmark"
        case .unauthorized: "lock.trianglebadge.exclamationmark"
        case .unreachable: "wifi.exclamationmark"
        case .accountError: "person.crop.circle.badge.exclamationmark"
        }
    }

    private var color: Color {
        switch status {
        case .live: .green
        case .loading, .notConfigured: .secondary
        case .stale, .unauthorized, .unreachable, .accountError: .orange
        }
    }
}

extension NowModel.Status {
    /// Texte dit par VoiceOver quand il diffère du texte affiché (« min » épelé,
    /// heure qui change toutes les cinq secondes).
    var spokenText: String? {
        switch self {
        case .live: String(localized: "En direct")
        case .stale(let seconds): String(localized: "Dernière mesure il y a \(Spoken.minutes(seconds / 60))")
        case .unauthorized: String(localized: "Jeton refusé par le collecteur")
        case .unreachable(let reason): String(localized: "Collecteur injoignable. \(reason)")
        case .notConfigured, .loading, .accountError: nil
        }
    }
}

/// Changements du relevé à annoncer par VoiceOver : une seule fois par panne, si
/// elle dure au moins `delay`, et une fois au retour si la panne a été annoncée.
/// Le relevé repasse par `.loading` à chaque essai et l'âge d'une mesure ancienne
/// change sans cesse : ni l'un ni l'autre n'est annoncé ni ne relance l'attente.
struct StatusAnnouncer {
    /// Un relevé manqué (toutes les 5 s) ne suffit pas à annoncer une panne.
    static let delay = Duration.seconds(12)

    private enum Kind { case live, stale, unauthorized, unreachable, account }
    private var announced = Kind.live
    private var pending: (kind: Kind, text: String?)?

    /// Panne en attente d'annonce : appeler `outageAnnouncement()` après `delay`.
    var isWaiting: Bool { pending != nil }

    /// Enregistre l'état ; renvoie l'annonce du retour, s'il y en a une.
    mutating func update(_ status: NowModel.Status) -> String? {
        let kind: Kind
        switch status {
        case .notConfigured, .loading: return nil
        case .live: kind = .live
        case .stale: kind = .stale
        case .unauthorized: kind = .unauthorized
        case .unreachable: kind = .unreachable
        case .accountError(let reason):
            guard announced != .account else {
                pending = nil
                return nil
            }
            pending = (.account, reason)
            return nil
        }
        guard kind != announced else {
            pending = nil
            return nil
        }
        guard kind == .live else {
            pending = (kind, status.spokenText)
            return nil
        }
        pending = nil
        announced = .live
        return String(localized: "Mesures de nouveau en direct")
    }

    /// La panne a duré : son annonce, avec le dernier état connu.
    mutating func outageAnnouncement() -> String? {
        guard let outage = pending else { return nil }
        pending = nil
        announced = outage.kind
        return outage.text
    }
}

extension DynamicTypeSize {
    /// Texte assez grand pour empiler ce qui tient d'ordinaire côte à côte.
    var stacks: Bool { self >= .xxxLarge }
}

/// Niveau de la batterie et sens du flux, le chiffre le plus regardé.
struct BatteryHero: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// L'anneau suit la taille du texte qu'il contient.
    @ScaledMetric(relativeTo: .title2) private var ringSize = 104.0
    let now: CollectorNow?

    var body: some View {
        let layout = typeSize.stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                                     : AnyLayout(HStackLayout(spacing: 18))
        layout {
            ZStack {
                Circle().stroke(Palette.battery.opacity(0.2), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: (now?.soc ?? 0) / 100)
                    .stroke(Palette.battery, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(now?.soc.map { "\(Int($0.rounded())) %" } ?? "—")
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(14)
            }
            .frame(width: min(ringSize, 190), height: min(ringSize, 190))

            VStack(alignment: .leading, spacing: 4) {
                Text("Batterie").font(.headline)
                Text(flowText).font(.title3.monospacedDigit()).foregroundStyle(.secondary)
                if let packs = now?.packs, packs > 0 {
                    Text(verbatim: Spoken.packs(packs)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Batterie")
        .accessibilityValue(Self.spokenValue(now))
    }

    private var flowText: String { now.map { Self.flow($0, power: Format.watts) } ?? "—" }

    static func flow(_ now: CollectorNow, power: (Double) -> String) -> String {
        if now.battery > 5 { return String(localized: "Décharge \(power(now.battery))") }
        if now.battery < -5 { return String(localized: "Charge \(power(-now.battery))") }
        return String(localized: "Au repos")
    }

    /// « 62 %, Décharge 450 watts, 4 packs ».
    static func spokenValue(_ now: CollectorNow?) -> String {
        guard let now else { return Spoken.level(nil) }
        var parts = [Spoken.level(now.soc), flow(now, power: Spoken.power)]
        if now.packs > 0 { parts.append(Spoken.packs(now.packs)) }
        return parts.joined(separator: ", ")
    }
}

struct Tile: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: LocalizedStringKey
    let value: String?
    /// Valeur dite par VoiceOver, unités en toutes lettres (sinon `value`).
    var spoken: String?
    let symbol: String
    let color: Color
    var caption: LocalizedStringKey?

    /// Pourquoi l'autosuffisance manque : le Smart CT doit avoir répondu au
    /// moins la moitié du temps mesuré.
    static let lacksMeterSamples: LocalizedStringKey = "Pas assez de mesures du Smart CT"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Titre neutre : les teintes des rôles se lisent mal en petit texte.
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            .font(.subheadline)
            .lineLimit(typeSize.stacks ? 2 : 1)
            .minimumScaleFactor(0.8)
            Text(value ?? "—")
                .font(.title2.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let caption {
                Text(caption).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption.map { Text("\(Text(title)), \(Text($0))") } ?? Text(title))
        .accessibilityValue(spoken ?? value ?? String(localized: "pas encore mesuré"))
    }
}

/// Deux tuiles de front, de même hauteur ; une seule quand le texte est très agrandi.
struct TileGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content

    var body: some View {
        let columns = typeSize.stacks ? 1 : 2
        Group(subviews: content) { tiles in
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(Array(stride(from: 0, to: tiles.count, by: columns)), id: \.self) { start in
                    GridRow {
                        ForEach(tiles[start..<min(start + columns, tiles.count)]) { $0 }
                    }
                }
            }
            // Sans hauteur proposée, chaque rangée prend celle de sa plus haute tuile.
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Détail par SolarFlow (écran ouvert seulement).
struct DeviceList: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let now: CollectorNow?

    var body: some View {
        if let devices = now?.devices, devices.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Appareils").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(Array(devices.enumerated()), id: \.offset) { index, device in
                    let name = Text("SolarFlow \(index + 1)")
                    // Chiffres neutres, comme les tuiles : la teinte reste sur l'icône.
                    let solar = value(Format.watts(device.solar), symbol: "sun.max.fill", color: Palette.solar)
                    let level = value(device.soc.map { "\(Int($0.rounded())) %" } ?? "—",
                                      symbol: "battery.100percent", color: Palette.battery)
                    Group {
                        if typeSize.stacks {
                            VStack(alignment: .leading, spacing: 2) {
                                name
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 16) { solar; level }
                                    VStack(alignment: .leading, spacing: 2) { solar; level }
                                }
                            }
                        } else {
                            HStack {
                                name
                                Spacer()
                                solar
                                level.frame(minWidth: 76, alignment: .trailing)
                            }
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("SolarFlow \(index + 1)")
                    .accessibilityValue("Solaire \(Spoken.power(device.solar)), batterie : \(Spoken.level(device.soc))")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private func value(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).lineLimit(1)
        }
    }
}
