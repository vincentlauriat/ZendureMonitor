import Combine
import SwiftUI
import ZendureCore

/// Section « Soleil » : la maison, les panneaux et la course du soleil en
/// vraie 3D (SunRoad), pleine page ; les cartes (prévision, soleil, champs de
/// panneaux) vivent dans l'inspecteur système. Reprend la localisation et les
/// champs de panneaux configurés dans les Réglages.
struct SunRoadView: View {
    @EnvironmentObject private var monitor: Monitor
    @Environment(\.openSettings) private var openSettings
    @AppStorage("sunLatitude") private var latitude: Double = 0
    @AppStorage("sunLongitude") private var longitude: Double = 0
    @AppStorage(PanelArrayStore.key) private var arraysJSON: String = ""
    @AppStorage("sunPeakWatts") private var legacyPeakWatts: Double = 0
    /// Météo locale (Open-Meteo) : les nuages voilent la scène.
    @StateObject private var weather = WeatherService()
    /// Timeline ±48 h : 0 = maintenant (la scène suit alors l'horloge).
    @State private var scrubHours: Double = 0
    /// Mode « mur » : les puces s'effacent, seule la scène reste.
    @State private var hudHidden = false
    /// Inspecteur (cartes héritées de la fenêtre Soleil), masquable ; la clé
    /// garde son nom d'avant l'inspecteur pour conserver le choix.
    @AppStorage("sunroadShowSidebar") private var showSidebar = true
    /// Centre exact désigné par clic sur un bâtiment — prioritaire sur la
    /// position des réglages quand défini (Phase E).
    @AppStorage("sunroadHouseLat") private var houseLat: Double = 0
    @AppStorage("sunroadHouseLon") private var houseLon: Double = 0
    @State private var pickingHouse = false

    private var houseDefined: Bool { houseLat != 0 || houseLon != 0 }
    /// Coordonnées effectives : la maison désignée, sinon les réglages.
    private var effLat: Double { houseDefined ? houseLat : latitude }
    private var effLon: Double { houseDefined ? houseLon : longitude }

    /// L'heure courante, rafraîchie chaque minute (le soleil bouge d'~0,25°/min).
    @State private var now = Date()
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    /// Le quartier (Overpass/OSM) — cache disque d'abord, réseau sinon.
    enum NeighborhoodState: Equatable {
        case idle, loading
        case loaded(buildings: Int, roads: Int)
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

    private var visibility: SunRoadVisibility {
        SunRoadVisibility(buildings: showBuildings, roads: showRoads,
                          arc: showArc, panels: showPanels, compass: showCompass,
                          energy: showEnergy)
    }

    /// L'instant affiché par la scène — l'horloge, décalée par la timeline.
    private var sceneDate: Date {
        scrubHours == 0 ? now : now.addingTimeInterval(scrubHours * 3600)
    }

    private var configured: Bool { latitude != 0 || longitude != 0 }
    private var arrays: [PanelArray] { PanelArrayStore.decode(arraysJSON) }

    /// Conso maison instantanée pour le badge de la scène : CT + injection
    /// quand le compteur répond, injection SolarFlow seule sinon (même
    /// convention que le schéma de flux et la courbe du jour).
    private var homeWatts: Double {
        guard let state = monitor.state else { return 0 }
        guard let ct = monitor.ctReport else { return state.outputHomePower }
        return EnergyMath.homeTotal(ctTotal: ct.totalPower, gridIn: state.gridInputPower,
                                    outputHome: state.outputHomePower)
    }

    var body: some View {
        Group {
            if configured {
                scene
            } else {
                notConfigured
            }
        }
        .frame(minWidth: 700, minHeight: 500)
        .onReceive(clock) { now = $0 }
    }

    /// La scène pleine page (elle passe sous la barre d'outils), les puces
    /// et la timeline en verre par-dessus, les cartes dans l'inspecteur.
    /// Le verre reste dans la couche des commandes : la scène n'en a pas.
    private var scene: some View {
        ZStack(alignment: .topLeading) {
            SunRoadSceneView(latitude: effLat, longitude: effLon,
                             date: sceneDate, arrays: arrays, neighborhood: district,
                             visibility: visibility,
                             flows: SunRoadFlows(state: monitor.state),
                             todayCurve: monitor.todayCurve,
                             curvePeak: max(monitor.peakTodayW, 1),
                             homeCurve: monitor.todayHomeCurve,
                             homePeak: monitor.homePeakTodayW,
                             homeWatts: homeWatts,
                             showRibbon: Calendar.current.isDate(sceneDate, inSameDayAs: now),
                             cloudCover: (weather.weather?.cloudCover ?? 0) / 100,
                             pickingHouse: pickingHouse,
                             onPickBuilding: { defineHouse($0) })
                .ignoresSafeArea()
            // Mode « mur » : les puces s'effacent (la timeline reste) ; le
            // bouton de la barre d'outils les rappelle.
            if !hudHidden {
                hud
            }
        }
        .overlay(alignment: .bottom) {
            timelineBar
        }
        .toolbar { sceneToolbar }
        .inspector(isPresented: $showSidebar) {
            SunRoadSidebar(weather: weather, latitude: effLat,
                           longitude: effLon, date: sceneDate)
                .inspectorColumnWidth(min: 280, ideal: 332, max: 440)
        }
        .task(id: "\(effLat),\(effLon)") {
            weather.refresh(latitude: effLat, longitude: effLon)
            await loadNeighborhood(force: false)
        }
        // Ici et non dans l'inspecteur : la scène doit montrer les panneaux
        // même quand l'inspecteur est fermé.
        .onAppear { materializeLegacyArray() }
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
            if pickingHouse {
                Button("Annuler la désignation") { pickingHouse = false }
            } else {
                Button("Définir ma maison (clic sur un bâtiment)") { pickingHouse = true }
            }
            if houseDefined {
                Button("Revenir à la position des réglages") {
                    houseLat = 0
                    houseLon = 0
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

    // MARK: - Puces en verre sur la scène

    /// Verre système des commandes flottantes. `.regular` plutôt que `.clear` :
    /// la scène (ciel, soleil) est claire et changeante, le texte doit rester
    /// lisible sans voile ajouté.
    private var hudGlass: Glass { .regular }

    private var hud: some View {
        let sun = SunCalc.compute(at: sceneDate, latitude: effLat, longitude: effLon)
        return GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                chip {
                    Text(sceneDate, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                        .font(.headline)
                }
                if pickingHouse {
                    chip {
                        Label("Cliquez sur votre maison dans la scène — son emprise devient le centre exact.",
                              systemImage: "scope")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
                chip {
                    HStack(spacing: 14) {
                        Label(String(format: "%.1f°", sun.elevation), systemImage: "arrow.up.to.line")
                            .help("Élévation du soleil")
                        Label(String(format: "%.0f°", sun.azimuth), systemImage: "safari")
                            .help("Azimut (0° = nord)")
                        if let sunrise = sun.sunrise, let sunset = sun.sunset {
                            Label {
                                Text("\(sunrise, format: .dateTime.hour().minute()) – \(sunset, format: .dateTime.hour().minute())")
                            } icon: {
                                Image(systemName: "sunrise")
                            }
                            .help("Lever et coucher")
                        }
                    }
                    .font(.callout.monospacedDigit())
                }
                energyChip
                neighborhoodChip
                chip {
                    Text("Glisser pour orbiter · molette pour zoomer")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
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
        case .loaded(let buildings, let roads):
            chip {
                Label("\(buildings) bâtiment(s) · \(roads) route(s)", systemImage: "building.2")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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

    /// Les watts en direct qui animent les billes — et la météo qui voile la
    /// scène. Absent tant que le SolarFlow n'a pas répondu.
    @ViewBuilder
    private var energyChip: some View {
        if let state = monitor.state {
            chip {
                HStack(spacing: 14) {
                    Label(Format.watts(state.solarInputPower), systemImage: "sun.max.fill")
                        .help("Production solaire en direct")
                    Label(Format.watts(state.outputHomePower), systemImage: "house")
                        .help("Vers la maison")
                    if let soc = state.electricLevel {
                        Label("\(Int(soc)) %", systemImage: "battery.100percent")
                            .help("Batterie")
                    }
                    if let w = weather.weather {
                        Label("\(Int(w.cloudCover)) %", systemImage: "cloud")
                            .help("Couverture nuageuse (voile la lumière de la scène)")
                    }
                }
                .font(.caption.monospacedDigit())
            }
        }
    }

    /// Timeline ±48 h : le soleil, les ombres et le ciel suivent le curseur.
    private var timelineBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "clock")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(sceneDate, format: .dateTime.weekday(.abbreviated).day().hour().minute())
                    .font(.caption.monospacedDigit().weight(scrubHours == 0 ? .regular : .semibold))
                if scrubHours != 0 {
                    Button("Maintenant") { scrubHours = 0 }
                        .controlSize(.small)
                        .keyboardShortcut("0", modifiers: [.command, .option])
                        .help(Text("Revenir à l'heure actuelle"))
                }
            }
            Slider(value: $scrubHours, in: -48...48, step: 0.25) {
                EmptyView()
            } minimumValueLabel: {
                Text("-48 h").font(.caption2).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text("+48 h").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 520)
            .accessibilityLabel(Text("Moment affiché dans la scène"))
            .accessibilityValue(Text(sceneDate, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute()))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(hudGlass, in: .rect(cornerRadius: 16))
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
        pickingHouse = false
    }

    private func loadNeighborhood(force: Bool) async {
        guard configured else { return }
        neighborhood = .loading
        do {
            let result = try await OverpassService.neighborhood(latitude: effLat,
                                                                longitude: effLon,
                                                                force: force)
            district = result
            neighborhood = .loaded(buildings: result.buildings.count, roads: result.roads.count)
        } catch {
            // Fetch échoué (Overpass throttle souvent) : retomber sur le
            // cache voisin — typiquement celui des réglages quand la maison
            // vient d'être désignée (nouvelle clé, données identiques : les
            // coordonnées OSM sont absolues, seule la projection change).
            if let fallback = SunRoadCache.load(latitude: latitude, longitude: longitude)
                ?? SunRoadCache.load(latitude: effLat, longitude: effLon) {
                district = fallback
                neighborhood = .loaded(buildings: fallback.buildings.count, roads: fallback.roads.count)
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
            Text("SunRoad a besoin de la position de la maison")
                .font(.headline)
            Text("Renseignez la latitude et la longitude dans Réglages → Installation — SunRoad utilise cette localisation et les champs de panneaux qui y sont décrits. Vous pourrez ensuite cliquer sur votre maison dans la scène pour affiner le centre exact.")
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
