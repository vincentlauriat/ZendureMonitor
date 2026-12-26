import Combine
import SwiftUI
import ZendureCore

/// Section « Soleil » : la maison, les panneaux et la course du soleil en 3D.
/// La frise du bas est la journée elle-même : avant maintenant, la scène
/// rejoue les mesures ; après, elle joue la projection. Tout ce qui est
/// affiché — billes, puce, inspecteur — parle du même instant.
struct SunRoadView: View {
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var projections: ProjectionService
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var navigation = MainNavigation.shared
    @AppStorage("sunLatitude") private var latitude: Double = 0
    @AppStorage("sunLongitude") private var longitude: Double = 0
    @AppStorage(PanelArrayStore.key) private var arraysJSON: String = ""
    @AppStorage("sunPeakWatts") private var legacyPeakWatts: Double = 0
    /// Instant choisi ; nil = maintenant, la scène suit alors l'horloge.
    @State private var selected: Date?
    /// Instant qui a fixé la fenêtre de la frise (ouvert depuis Mesures) ; la
    /// glisser ne la recentre pas sous le pointeur.
    @State private var anchor: Date?
    @State private var playing = false
    @State private var timeline: SunTimeline?
    /// Jours mesurés de la fenêtre affichée, hors aujourd'hui (il change sans cesse).
    @State private var pastDays: [DayCurves] = []
    @State private var todayCurves: DayCurves?
    /// Mode « mur » : les puces s'effacent, seule la scène reste.
    @State private var hudHidden = false
    /// Inspecteur (cartes héritées de la fenêtre Soleil), masquable ; la clé
    /// garde son nom d'avant l'inspecteur pour conserver le choix.
    @AppStorage("sunroadShowSidebar") private var showSidebar = true
    /// Centre exact désigné par clic sur un bâtiment — prioritaire sur la
    /// position des réglages quand défini (Phase E).
    @AppStorage("sunroadHouseLat") private var houseLat: Double = 0
    @AppStorage("sunroadHouseLon") private var houseLon: Double = 0
    @State private var picking = SunRoadPicking.none

    private var houseDefined: Bool { houseLat != 0 || houseLon != 0 }
    /// Coordonnées effectives : la maison désignée, sinon les réglages.
    private var effLat: Double { houseDefined ? houseLat : latitude }
    private var effLon: Double { houseDefined ? houseLon : longitude }

    /// L'heure courante, rafraîchie chaque minute (le soleil bouge d'~0,25°/min).
    @State private var now = Date()

    /// Le quartier (Overpass/OSM) — cache disque d'abord, réseau sinon.
    enum NeighborhoodState: Equatable {
        case idle, loading
        case loaded
        case failed(String)
    }
    @State private var district: SunRoadNeighborhood = .empty
    @State private var neighborhood: NeighborhoodState = .idle

    /// Couches visibles de la scène (menu Calques, persistées).
    @AppStorage("sunroadShowBuildings") private var showBuildings = true
    @AppStorage("sunroadShowRoads") private var showRoads = true
    @AppStorage("sunroadShowArc") private var showArc = true
    @AppStorage("sunroadShowPanels") private var showPanels = true
    @AppStorage("sunroadShowCompass") private var showCompass = true
    @AppStorage("sunroadShowEnergy") private var showEnergy = true
    @AppStorage("sunroadShowGroundCurves") private var showCurves = false

    private var visibility: SunRoadVisibility {
        SunRoadVisibility(buildings: showBuildings, roads: showRoads,
                          arc: showArc, panels: showPanels, compass: showCompass,
                          energy: showEnergy, curves: showCurves)
    }

    /// L'instant affiché : celui de la frise, sinon l'horloge.
    private var sceneDate: Date { selected ?? now }

    private var window: ClosedRange<Date> { SunTimeline.window(now: now, selected: anchor) }

    /// Ce que l'installation faisait, fait ou fera à l'instant affiché.
    private var moment: SunMoment {
        guard selected != nil else { return liveMoment }
        return timeline?.moment(at: sceneDate) ?? SunMoment(date: sceneDate, source: .missing)
    }

    private var liveMoment: SunMoment {
        guard let state = monitor.state else { return SunMoment(date: now, source: .missing) }
        let ct = monitor.ctReport?.totalPower
        return SunMoment(
            date: now, source: .live, solar: state.solarInputPower,
            home: ct.map { EnergyMath.homeTotal(ctTotal: $0, gridIn: state.gridInputPower,
                                                outputHome: state.outputHomePower) } ?? state.outputHomePower,
            battery: -state.batteryFlow, level: state.electricLevel,
            grid: ct.map { EnergyMath.gridToHome(ctTotal: $0, gridIn: state.gridInputPower) + state.gridInputPower }
                ?? state.gridInputPower)
    }

    /// Nébulosité (%) à l'instant affiché ; nil quand la météo ne la connaît pas.
    private var cloudPercent: Double? {
        guard let weather = projections.weather.weather else { return nil }
        return selected == nil ? weather.cloudCover : SolarForecast.cover(at: sceneDate, in: weather.hourlyCloud)
    }

    /// Ciel prévu à l'instant affiché. En direct et sans rayonnement connu, la
    /// nébulosité relevée à l'instant l'emporte sur celle de l'heure.
    private var sky: SolarForecast.CloudCover? {
        guard let weather = projections.weather.weather else { return nil }
        let hour = SolarForecast.sky(at: sceneDate, in: weather.hourlyCloud)
        guard selected == nil, hour?.irradiance == nil else { return hour }
        return .init(hourStart: sceneDate, percent: weather.cloudCover)
    }

    private var correction: SolarCorrection { projections.snapshot?.correction ?? .none }

    private var configured: Bool { latitude != 0 || longitude != 0 }
    private var arrays: [PanelArray] { PanelArrayStore.decode(arraysJSON) }

    var body: some View {
        Group {
            if configured {
                scene
            } else {
                notConfigured
            }
        }
        .frame(minWidth: 700, minHeight: 500)
        // Une tâche et non un Timer stocké : la vue est recréée à chaque relevé,
        // ce qui relancerait un minuteur de 60 s avant qu'il ne sonne.
        .task {
            while !Task.isCancelled {
                now = Date()
                let wait = 60 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                try? await Task.sleep(for: .seconds(wait + 0.1))
            }
        }
        .onAppear(perform: applyPendingDate)
        .onChange(of: navigation.sunDate) { applyPendingDate() }
    }

    /// Instant demandé depuis Mesures ou Projections.
    private func applyPendingDate() {
        guard let date = navigation.sunDate else { return }
        anchor = date
        select(date)
        navigation.sunDate = nil
    }

    /// La scène pleine page (elle passe sous la barre d'outils), la puce et la
    /// frise en verre par-dessus, le détail dans l'inspecteur. Le verre reste
    /// dans la couche des commandes : la scène n'en a pas.
    private var scene: some View {
        let moment = self.moment
        let cloud = cloudPercent
        return ZStack(alignment: .topLeading) {
            SunRoadSceneView(latitude: effLat, longitude: effLon,
                             date: sceneDate, arrays: arrays, neighborhood: district,
                             visibility: visibility,
                             flows: SunRoadFlows(moment: moment),
                             dayCurves: showCurves ? groundCurves : nil,
                             solarWatts: moment.solar, homeWatts: moment.home,
                             correction: correction,
                             cloudCover: (cloud ?? 0) / 100,
                             picking: picking,
                             onPickBuilding: { defineHouse($0) },
                             onPickPlace: { placePanels($0, east: $1, north: $2, height: $3) })
                .ignoresSafeArea(edges: [.top, .bottom])
                .accessibilityElement()
                .accessibilityLabel(Text("La maison et la course du soleil en 3D"))
            // Mode « mur » : la puce s'efface (la frise reste) ; le bouton de
            // la barre d'outils la rappelle.
            if !hudHidden {
                hud(moment, cloud: cloud)
            }
        }
        .overlay(alignment: .bottom) { stripBar }
        .toolbar { sceneToolbar }
        .inspector(isPresented: $showSidebar) {
            SunRoadSidebar(moment: moment, cloud: cloud, sky: sky, correction: correction,
                           learntGain: projections.snapshot?.learntGain != nil || correction.gain != 1
                               || correction.irradianceGain != nil,
                           weather: projections.weather, latitude: effLat, longitude: effLon,
                           isLive: selected == nil, picking: $picking)
                .inspectorColumnWidth(min: 280, ideal: 320, max: 440)
        }
        .task(id: "\(effLat),\(effLon)") {
            await loadNeighborhood(force: false)
        }
        .task(id: "\(monitor.todayCurves.day)|" + SunTimeline.dayKeys(in: window, now: now).joined()) { await loadPastDays() }
        .task(id: "\(now.timeIntervalSince1970)|\(projections.snapshot?.generation ?? 0)") { await refreshToday() }
        .task(id: playing) { await play() }
        .onExitCommand { picking = .none }
        // Ici et non dans l'inspecteur : la scène doit montrer les panneaux
        // même quand l'inspecteur est fermé.
        .onAppear { materializeLegacyArray() }
    }

    private var groundCurves: SunRoadSceneView.DayGroundCurves? {
        timeline?.curves(on: sceneDate).map {
            .init(day: DayKey.string(from: sceneDate), solar: $0.solar, home: $0.home)
        }
    }

    // MARK: - Temps

    private func loadPastDays() async {
        let today = monitor.todayCurves.day
        var days: [DayCurves] = []
        for key in SunTimeline.dayKeys(in: window, now: now) where key != today {
            await monitor.loadServerCurves(day: key)
            if let curves = await monitor.loadDayCurves(for: key) { days.append(curves) }
        }
        guard !Task.isCancelled else { return }
        pastDays = days
        rebuildTimeline()
    }

    private func refreshToday() async {
        let curves = await monitor.loadDayCurves(for: monitor.todayCurves.day)
        guard !Task.isCancelled else { return }
        todayCurves = curves
        rebuildTimeline()
    }

    /// Hors de `body` : une fois par minute, par projection ou par changement de fenêtre.
    private func rebuildTimeline() {
        let inputs = projections.snapshot?.inputs[48]
        // La frise montre la prévision : sans météo, pas de simulation par
        // ciel clair (Projections la signale, la frise ne le pourrait pas).
        let steps = inputs.flatMap { inputs in
            inputs.forecastMissing ? nil : Outcome.pair(inputs: inputs, settings: ScenarioSettings())?.reference.steps
        } ?? []
        timeline = SunTimeline(now: now, window: window, days: pastDays + (todayCurves.map { [$0] } ?? []),
                               steps: steps, solarForecast: inputs?.solar[.forecast] ?? [])
    }

    private func select(_ date: Date) {
        playing = false
        // Revenir tout près de maintenant, c'est revenir au direct.
        selected = abs(date.timeIntervalSince(now)) < 450 ? nil : date
        // En direct, la frise suit maintenant : un vieil ancrage la ferait sauter.
        if selected == nil { anchor = nil }
    }

    /// Rejoue le temps : une journée en un quart de minute environ.
    private func play() async {
        guard playing else { return }
        let end = window.upperBound
        if selected == nil {
            // Depuis le direct : la journée en cours, depuis son lever.
            selected = SunCalc.compute(at: now, latitude: effLat, longitude: effLon).sunrise
                ?? Calendar.current.startOfDay(for: now)
        }
        while !Task.isCancelled, let current = selected {
            let next = current.addingTimeInterval(300)
            guard next < end else { break }
            selected = next
            try? await Task.sleep(for: .milliseconds(50))
        }
        if !Task.isCancelled { playing = false }
    }

    /// Nuits de la fenêtre, du coucher au lever suivant.
    private var nights: [ClosedRange<Date>] {
        let window = self.window
        let calendar = Calendar.current
        var result: [ClosedRange<Date>] = []
        var day = calendar.startOfDay(for: window.lowerBound)
        var dusk = window.lowerBound
        while day < window.upperBound {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            let sun = SunCalc.compute(at: day.addingTimeInterval(12 * 3600), latitude: effLat, longitude: effLon)
            if let sunrise = sun.sunrise, let sunset = sun.sunset {
                let dawn = min(sunrise, window.upperBound)
                if dawn > dusk { result.append(dusk...dawn) }
                dusk = max(sunset, window.lowerBound)
            }
            day = next
        }
        if dusk < window.upperBound, dusk > window.lowerBound { result.append(dusk...window.upperBound) }
        return result
    }

    /// L'ancien réglage « puissance crête » seul devient un champ plein sud
    /// 30° tant qu'aucun champ n'a été décrit (comme dans l'ancienne fenêtre).
    private func materializeLegacyArray() {
        guard PanelArrayStore.decode(arraysJSON).isEmpty, legacyPeakWatts > 0 else { return }
        arraysJSON = PanelArrayStore.encode([PanelArray(peakWatts: legacyPeakWatts,
                                                        azimuth: 180, tilt: 30)])
    }

    // MARK: - Barre d'outils

    @ToolbarContentBuilder
    private var sceneToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            layersMenu
            houseMenu
            Button {
                hudHidden.toggle()
            } label: {
                if hudHidden {
                    Label("Réafficher le bandeau d'informations", systemImage: "eye")
                } else {
                    Label("Masquer le bandeau d'informations sur la scène", systemImage: "eye.slash")
                }
            }
            .help(hudHidden ? Text("Réafficher le bandeau d'informations")
                            : Text("Masquer le bandeau d'informations sur la scène"))
            Button {
                showSidebar.toggle()
            } label: {
                if showSidebar {
                    Label("Masquer le panneau latéral", systemImage: "sidebar.trailing")
                } else {
                    Label("Afficher le panneau latéral", systemImage: "sidebar.trailing")
                }
            }
            .help(showSidebar ? Text("Masquer le panneau latéral") : Text("Afficher le panneau latéral"))
        }
    }

    /// Les couches affichables de la scène (coches) et le rechargement du
    /// quartier OSM (les bâtiments ne bougent pas : le cache disque suffit
    /// en temps normal).
    private var layersMenu: some View {
        Menu {
            Toggle("Bâtiments", isOn: $showBuildings)
            Toggle("Routes", isOn: $showRoads)
            Toggle("Arc du soleil", isOn: $showArc)
            Toggle("Panneaux", isOn: $showPanels)
            Toggle("Boussole", isOn: $showCompass)
            Toggle("Énergie", isOn: $showEnergy)
            Toggle("Courbes au sol", isOn: $showCurves)
                .disabled(!showEnergy)
            Divider()
            Button("Recharger le quartier depuis OpenStreetMap") {
                Task { await loadNeighborhood(force: true) }
            }
            .disabled(neighborhood == .loading)
        } label: {
            Label("Calques", systemImage: "square.3.layers.3d")
        }
        .help(Text("Calques affichés dans la scène"))
    }

    /// Désigner la maison (clic sur un bâtiment), annuler, ou revenir à la
    /// position des réglages.
    private var houseMenu: some View {
        Menu {
            if picking == .house {
                Button("Annuler la désignation") { picking = .none }
            } else {
                Button("Définir ma maison (clic sur un bâtiment)") { picking = .house }
            }
            if houseDefined {
                Button("Revenir à la position des réglages") {
                    houseLat = 0
                    houseLon = 0
                    projections.siteChanged()
                }
            }
        } label: {
            if houseDefined {
                Label("Centre : la maison désignée dans la scène", systemImage: "house.fill")
            } else {
                Label("Définir ma maison — le centre exact de la scène", systemImage: "house")
            }
        }
        .help(houseDefined ? Text("Centre : la maison désignée dans la scène")
                           : Text("Définir ma maison — le centre exact de la scène"))
    }

    // MARK: - Verre sur la scène

    /// `.regular` plutôt que `.clear` : la scène (ciel, soleil) change sans
    /// cesse, le texte doit rester lisible sans voile ajouté.
    private var hudGlass: Glass { .regular }

    /// Une seule puce : quand, et ce qui se passe. Les états du quartier et les
    /// consignes de désignation n'apparaissent que le temps utile.
    private func hud(_ moment: SunMoment, cloud: Double?) -> some View {
        GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                momentChip(moment, cloud: cloud)
                if picking != .none { pickingChip }
                neighborhoodChip
            }
        }
        .padding(16)
    }

    private func momentChip(_ moment: SunMoment, cloud: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(sceneDate, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                    .font(.headline)
                    .monospacedDigit()
                Text(Self.sourceLabel(moment.source))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            if moment.source == .missing {
                Text("Aucune mesure enregistrée à cet instant.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 14) {
                    value(moment.solar, "sun.max.fill", EnergyPalette.solar, "Production solaire")
                    value(moment.home, "house.fill", EnergyPalette.home, "Maison")
                    if let level = moment.level {
                        reading("\(Int(level.rounded())) %", "battery.75percent", EnergyPalette.battery, "Batterie")
                    }
                    if let grid = moment.grid, grid >= 20 {
                        value(grid, "bolt.horizontal.fill", EnergyPalette.grid, "Soutirage du réseau")
                    }
                    if let cloud {
                        reading("\(Int(cloud.rounded())) %", "cloud.fill", .secondary, "Couverture nuageuse")
                    }
                }
                .font(.callout.monospacedDigit())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(hudGlass, in: .rect(cornerRadius: 16))
    }

    static func sourceLabel(_ source: SunMoment.Source) -> LocalizedStringKey {
        switch source {
        case .live: "en direct"
        case .measured: "mesuré"
        case .forecast: "prévu"
        case .missing: "pas de mesure"
        }
    }

    @ViewBuilder
    private func value(_ watts: Double?, _ symbol: String, _ tint: Color, _ name: LocalizedStringKey) -> some View {
        if let watts { reading(Format.watts(watts), symbol, tint, name) }
    }

    private func reading(_ text: String, _ symbol: String, _ tint: Color, _ name: LocalizedStringKey) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(verbatim: text)
        }
        .help(Text(name))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(verbatim: text))
    }

    private var pickingChip: some View {
        chip {
            HStack(spacing: 10) {
                if picking == .house {
                    Label("Cliquez sur votre maison : elle devient le centre exact de la scène.", systemImage: "scope")
                } else {
                    Label("Cliquez là où sont posés les panneaux, sur un toit ou au sol.", systemImage: "scope")
                }
                Button("Annuler") { picking = .none }
                    .controlSize(.small)
            }
            .font(.callout)
        }
    }

    private func chip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(hudGlass, in: .capsule)
    }

    /// État du quartier OSM. Chargé : le décompte ; en échec : le message et
    /// un bouton pour réessayer (le rechargement forcé est aussi dans Calques).
    @ViewBuilder
    private var neighborhoodChip: some View {
        switch neighborhood {
        case .idle:
            EmptyView()
        case .loading:
            chip {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text("Chargement du quartier (OpenStreetMap)…")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        case .loaded:
            EmptyView()
        case .failed(let message):
            chip {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text("Quartier indisponible : \(message)")
                        .lineLimit(1)
                    Button("Réessayer") {
                        Task { await loadNeighborhood(force: true) }
                    }
                    .controlSize(.small)
                    .help(Text("Recharger le quartier depuis OpenStreetMap"))
                }
                .font(.caption)
            }
        }
    }

    /// La frise et ses commandes : rejouer, revenir à maintenant.
    private var stripBar: some View {
        HStack(spacing: 12) {
            Button {
                playing.toggle()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .help(playing ? Text("Mettre en pause") : Text("Rejouer la journée"))
            .accessibilityLabel(playing ? Text("Mettre en pause") : Text("Rejouer la journée"))

            if let timeline {
                SunStrip(timeline: timeline, nights: nights, date: sceneDate, onSelect: select)
                    .frame(height: 68)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 68)
            }

            Button("Maintenant") {
                playing = false
                selected = nil
                anchor = nil
            }
            .buttonStyle(.glass)
            .disabled(selected == nil)
            .keyboardShortcut("0", modifiers: [.command, .option])
            .help(Text("Revenir à l'heure actuelle"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(hudGlass, in: .rect(cornerRadius: 20))
        .frame(maxWidth: 1000)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    /// Clic sur un bâtiment en mode désignation : son centroïde devient le
    /// centre exact — projection, détection de la maison et éphémérides se
    /// recalent dessus (le quartier se recharge autour, cache compris).
    private func defineHouse(_ index: Int) {
        guard district.buildings.indices.contains(index) else { return }
        let centroid = GeoProjection.centroid(of: district.buildings[index])
        houseLat = centroid.lat
        houseLon = centroid.lon
        picking = .none
        projections.siteChanged()
    }

    /// Emplacement désigné pour un champ : l'ombre des voisins devient calculable.
    private func placePanels(_ id: UUID, east: Double, north: Double, height: Double) {
        var list = arrays
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        let place = GeoProjection.coordinate(east: east, north: north, originLat: effLat, originLon: effLon)
        list[index].placement = .init(latitude: place.lat, longitude: place.lon, height: height)
        arraysJSON = PanelArrayStore.encode(list)
        picking = .none
        projections.siteChanged()
    }

    private func loadNeighborhood(force: Bool) async {
        guard configured else { return }
        neighborhood = .loading
        let known = SunSite.cachedDistrict(in: .standard)
        do {
            let result = try await OverpassService.neighborhood(latitude: effLat,
                                                                longitude: effLon,
                                                                force: force)
            district = result
            neighborhood = .loaded
            if result != known { projections.siteChanged() }
        } catch {
            // Fetch échoué (Overpass throttle souvent) : retomber sur le
            // cache voisin — typiquement celui des réglages quand la maison
            // vient d'être désignée (nouvelle clé, données identiques : les
            // coordonnées OSM sont absolues, seule la projection change).
            if let fallback = SunRoadCache.load(latitude: latitude, longitude: longitude)
                ?? SunRoadCache.load(latitude: effLat, longitude: effLon) {
                district = fallback
                neighborhood = .loaded
            } else {
                neighborhood = .failed(error.localizedDescription)
            }
        }
    }

    private var notConfigured: some View {
        VStack(spacing: 14) {
            Image(systemName: "cube.transparent")
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(.secondary)
            Text("Où se trouve votre maison ?")
                .font(.headline)
            Text("Renseignez la latitude et la longitude dans Réglages → Installation — la scène utilise cette localisation et les champs de panneaux qui y sont décrits. Vous pourrez ensuite cliquer sur votre maison dans la scène pour affiner le centre exact.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Button("Ouvrir les Réglages") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .padding(40)
    }
}
