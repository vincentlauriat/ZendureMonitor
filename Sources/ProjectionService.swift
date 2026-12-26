import Combine
import Foundation
import ZendureCore

/// Projection de la « situation actuelle » (batterie, énergie), calculée une
/// seule fois hors des vues et tenue à jour tant que l'app tourne — fenêtres
/// fermées comprises. Rubrique Projections, cartes de prévision de Mesures,
/// et plus tard conseils, widget ou fiabilité des prévisions la consomment.
///
/// Elle possède l'unique `WeatherService` de l'installation (position
/// `sunLatitude`/`sunLongitude`) et les 7 derniers jours mesurés. Recalcul :
/// chaque minute, à chaque météo reçue, au plus une fois par minute pour les
/// révisions des courbes d'énergie (elles changent à chaque relevé), quand
/// niveau / réserve / plafond / limite de sortie changent, quand la position
/// change. Les jours récents sont rechargés au lancement, au changement de
/// jour, quand le collecteur annonce de nouveaux jours et toutes les heures ;
/// rien n'est publié avant le premier chargement. Le calcul lui-même est une fonction pure
/// (`snapshot(_:generation:)`), testable sans `Monitor` ni `UserDefaults`.
@MainActor
final class ProjectionService: ObservableObject {
    /// Entrées brutes du calcul (voir `ProjectionSource`, dans ZendureCore).
    typealias Source = ProjectionSource

    /// Résultat d'un calcul.
    struct Snapshot {
        /// Numéro du calcul : les vues s'y accrochent pour se mettre à jour.
        let generation: Int
        let now: Date
        /// Entrées de Projections, par horizon (24 et 48 h).
        let inputs: [Int: ProjectionInputs]
        /// Prévision d'aujourd'hui pour les cartes de Mesures.
        let today: TodayForecast
        /// Calage et ombrage appliqués à toute la prévision solaire.
        let correction: SolarCorrection
        /// Calage appris à ce calcul ; nil quand `correction` reprend l'ancien ou 1.
        let learntGain: Double?
        /// Le même, pour le modèle au rayonnement.
        let learntIrradianceGain: Double?
    }

    /// Horizons calculés, en heures.
    static let horizons = ProjectionCalculator.horizons
    /// Jours de mesure pris pour le profil de consommation et la calibration.
    static let recentDayCount = 7

    @Published private(set) var snapshot: Snapshot?

    private let monitor: Monitor
    private let defaults: UserDefaults
    private let energyThrottle: TimeInterval
    private let tick: Duration
    private let recentDaysInterval: TimeInterval
    /// Météo de l'installation, partagée avec la section Soleil.
    let weather = WeatherService()
    private var recentDays: [DayCurves] = []
    /// Faux tant que le premier chargement des jours récents n'est pas fini :
    /// un calcul sans eux ferait croire à l'absence de consommation mesurée.
    private var recentDaysLoaded = false
    private var recentDaysLoadedAt = Date.distantPast
    /// Un chargement des jours récents est en cours : ni la boucle horaire ni
    /// une annonce du collecteur (que ce chargement provoque lui-même en lisant
    /// `/days`) ne l'interrompent ; l'annonce est rejouée une fois terminé.
    private var isLoadingRecentDays = false
    private var recentDaysDirty = false
    private var generation = 0
    private var cancellables: Set<AnyCancellable> = []
    private var loop: Task<Void, Never>?
    private var pendingRefresh: Task<Void, Never>?
    private var recentDaysTask: Task<Void, Never>?
    private var location: (lat: Double, lon: Double) = (0, 0)
    /// Profils d'ombrage, recalculés seulement quand un champ ou le quartier change.
    private var shading: (arrays: [PanelArray], profiles: [UUID: Shading.Profile])?

    private static let gainKey = "solarGain"
    private struct StoredGain: Codable, Equatable {
        var gain: Double?
        var irradianceGain: Double?
        var signature: String
    }

    /// `energyThrottle` : délai minimal entre deux recalculs dus aux courbes d'énergie ;
    /// `tick` : période de la boucle ; `recentDaysInterval` : période du rechargement des jours récents.
    init(monitor: Monitor, defaults: UserDefaults = .standard, energyThrottle: TimeInterval = 60,
         tick: Duration = .seconds(60), recentDaysInterval: TimeInterval = 3600) {
        self.monitor = monitor
        self.defaults = defaults
        self.energyThrottle = energyThrottle
        self.tick = tick
        self.recentDaysInterval = recentDaysInterval
    }

    /// Lance les déclencheurs et la boucle d'une minute — à appeler une fois, au lancement.
    func start() {
        guard loop == nil else { return }
        location = storedLocation()
        weather.refresh(latitude: location.lat, longitude: location.lon)

        // Les `@Published` émettent avant l'écriture : le recalcul est reporté
        // d'un tour (et regroupé) pour lire les nouvelles valeurs.
        monitor.$state.combineLatest(monitor.$devices)
            .map { state, devices in
                let (floor, ceiling) = Self.sharedLimits(devices.compactMap(\.state))
                return "\(state?.electricLevel ?? -1)|\(state?.socMin ?? floor ?? -1)|\(state?.socMax ?? ceiling ?? -1)|\(state?.outputLimit ?? -1)|\(DeviceState.totalInputLimit(devices.compactMap(\.state)) ?? -1)"
            }
            .removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        // La révision change à chaque relevé (~5 s) : au plus un recalcul par fenêtre.
        monitor.$energyRevision.dropFirst()
            .throttle(for: .seconds(energyThrottle), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        // Nouveau jour, ou le collecteur connaît de nouveaux jours.
        monitor.$todayCurves.map(\.day).removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.reloadRecentDays() }
            .store(in: &cancellables)
        monitor.$serverCurveDays.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.collectorDaysChanged() }
            .store(in: &cancellables)
        weather.$weather.dropFirst()
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        weather.$lastError.dropFirst()
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.locationMayHaveChanged() }
            .store(in: &cancellables)

        reloadRecentDays()
        loop = Task { [weak self, tick] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tick)
                guard !Task.isCancelled, let self else { return }
                if self.recentDaysLoaded, !self.isLoadingRecentDays,
                   Date.now.timeIntervalSince(self.recentDaysLoadedAt) >= self.recentDaysInterval {
                    self.reloadRecentDays()
                }
                // Cache de 30 min dans WeatherService : sans effet entre deux météos.
                self.weather.refresh(latitude: self.location.lat, longitude: self.location.lon)
                self.refresh()
            }
        }
    }

    /// Recalcule maintenant (ouverture d'une vue qui veut des chiffres à l'instant).
    func refresh(now: Date = .now) {
        guard recentDaysLoaded else { return }
        generation += 1
        let source = currentSource(now: now)
        let arrays = source.arrays
        let result = Self.snapshot(source, generation: generation)
        store(gain: result.learntGain, irradianceGain: result.learntIrradianceGain, for: arrays)
        snapshot = result
        publishSettings(arrays: arrays, correction: result.correction, now: now)
    }

    /// L'app iPhone lit l'installation sur le collecteur : position, champs et
    /// correction solaire de ce calcul. Rien n'est publié sans position ni champ.
    private func publishSettings(arrays: [PanelArray], correction: SolarCorrection, now: Date) {
        guard location.lat != 0 || location.lon != 0, !arrays.isEmpty else { return }
        let settings = InstallationSettings(latitude: location.lat, longitude: location.lon, arrays: arrays,
                                            correction: correction, updatedAt: now)
        Task { [monitor] in await monitor.pushInstallationSettings(settings) }
    }

    /// Entrées du calcul à cet instant. Aujourd'hui comprend les mesures du
    /// collecteur 24/7 (heures où le Mac dormait), comme les jours précédents
    /// et comme l'app iPhone, qui lit le même collecteur.
    func currentSource(now: Date = .now) -> Source {
        let arrays = PanelArrayStore.load(from: defaults)
        var battery = monitor.state.map { BatteryReading($0) }
        // L'agrégat de plusieurs appareils ne porte aucun réglage : la limite de
        // charge s'additionne, la réserve et le plafond se moyennent ici.
        if monitor.devices.count > 1 {
            let states = monitor.devices.compactMap(\.state)
            battery?.inputLimit = DeviceState.totalInputLimit(states)
            let limits = Self.sharedLimits(states)
            battery?.socMin = limits.floor
            battery?.socMax = limits.ceiling
        }
        let stored = storedGain(for: arrays)
        return Source(now: now, latitude: location.lat, longitude: location.lon,
                      arrays: arrays, hourlyCloud: weather.weather?.hourlyCloud ?? [],
                      weatherError: weather.lastError, recentDays: recentDays,
                      todayCurves: monitor.mergedTodayCurves, battery: battery,
                      shading: shadingProfiles(for: arrays), previousGain: stored?.gain,
                      previousIrradianceGain: stored?.irradianceGain)
    }

    /// Réserve et plafond de l'installation (`BatteryReading.sharedLimit`).
    nonisolated static func sharedLimits(_ states: [DeviceState]) -> (floor: Double?, ceiling: Double?) {
        (BatteryReading.sharedLimit(states.map { ($0.socMin, $0.packs.count) }),
         BatteryReading.sharedLimit(states.map { ($0.socMax, $0.packs.count) }))
    }

    /// Le quartier vient d'être (re)chargé, ou la maison désignée : l'ombre est à refaire.
    func siteChanged() {
        shading = nil
        requestRefresh()
    }

    private func shadingProfiles(for arrays: [PanelArray]) -> [UUID: Shading.Profile] {
        if let shading, shading.arrays == arrays { return shading.profiles }
        let placed = arrays.contains { $0.placement != nil }
        let profiles = placed
            ? SunSite.shading(arrays: arrays, district: SunSite.cachedDistrict(in: defaults)) : [:]
        shading = (arrays, profiles)
        return profiles
    }

    /// Le calage ne vaut que pour les champs avec lesquels il a été appris.
    private static func signature(_ arrays: [PanelArray]) -> String {
        arrays.map { array in
            let place = array.placement.map { "\($0.latitude),\($0.longitude),\($0.height)" } ?? ""
            return "\(array.peakWatts)/\(array.azimuth)/\(array.tilt)/\(place)"
        }.joined(separator: "|")
    }

    private func storedGain(for arrays: [PanelArray]) -> StoredGain? {
        guard let data = defaults.data(forKey: Self.gainKey),
              var stored = try? JSONDecoder().decode(StoredGain.self, from: data),
              stored.signature == Self.signature(arrays) else { return nil }
        stored.gain = stored.gain.flatMap { SolarGain.bounds.contains($0) ? $0 : nil }
        stored.irradianceGain = stored.irradianceGain.flatMap { SolarGain.bounds.contains($0) ? $0 : nil }
        return stored
    }

    /// Un calage qui n'a pas pu être appris cette fois garde sa dernière valeur.
    private func store(gain: Double?, irradianceGain: Double?, for arrays: [PanelArray]) {
        guard gain != nil || irradianceGain != nil else { return }
        let previous = storedGain(for: arrays)
        let stored = StoredGain(gain: gain ?? previous?.gain, irradianceGain: irradianceGain ?? previous?.irradianceGain,
                                signature: Self.signature(arrays))
        guard previous != stored, let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.gainKey)
    }

    private func requestRefresh() {
        guard pendingRefresh == nil else { return }
        pendingRefresh = Task { [weak self] in
            self?.pendingRefresh = nil
            self?.refresh()
        }
    }

    private func collectorDaysChanged() {
        if isLoadingRecentDays { recentDaysDirty = true } else { reloadRecentDays() }
    }

    /// Seul chemin de chargement des jours récents (le premier compris) : un
    /// changement de jour plus récent annule le chargement précédent, dont le
    /// résultat est jeté.
    private func reloadRecentDays() {
        recentDaysTask?.cancel()
        isLoadingRecentDays = true
        recentDaysDirty = false
        recentDaysTask = Task { [weak self] in
            guard let self else { return }
            let days = await self.monitor.loadRecentCurves(before: self.monitor.todayCurves.day,
                                                           count: Self.recentDayCount)
            guard !Task.isCancelled else { return }
            self.recentDays = days
            self.recentDaysLoaded = true
            self.recentDaysLoadedAt = .now
            self.isLoadingRecentDays = false
            self.refresh()
            if self.recentDaysDirty { self.reloadRecentDays() }
        }
    }

    private func locationMayHaveChanged() {
        let stored = storedLocation()
        guard stored != location else { return }
        location = stored
        shading = nil
        weather.refresh(latitude: stored.lat, longitude: stored.lon)
        requestRefresh()
    }

    private func storedLocation() -> (lat: Double, lon: Double) {
        (defaults.double(forKey: "sunLatitude"), defaults.double(forKey: "sunLongitude"))
    }

    // MARK: - Calcul pur

    /// Tout le calcul (`ProjectionCalculator`), sans `Monitor` ni préférences : mêmes entrées, mêmes chiffres.
    static func snapshot(_ source: Source, generation: Int = 0) -> Snapshot {
        let result = ProjectionCalculator.result(source)
        return Snapshot(generation: generation, now: source.now, inputs: result.inputs, today: result.today,
                        correction: result.correction, learntGain: result.learntGain,
                        learntIrradianceGain: result.learntIrradianceGain)
    }
}

extension BatteryReading {
    /// Les valeurs de l'appareil que lit le calcul des projections.
    init(_ state: DeviceState) {
        self.init(electricLevel: state.electricLevel, socMin: state.socMin, socMax: state.socMax,
                  outputLimit: state.outputLimit, inputLimit: state.inputLimit,
                  batteryCapacityWh: state.batteryCapacityWh)
    }
}
