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
    /// Entrées brutes du calcul — tout ce que lisaient les vues autrefois.
    struct Source {
        var now: Date
        var calendar: Calendar = .current
        var latitude: Double
        var longitude: Double
        var arrays: [PanelArray]
        var weather: WeatherService.Weather?
        var weatherError: String?
        /// Jours mesurés qui précèdent aujourd'hui (profil de consommation, calibration).
        var recentDays: [DayCurves]
        var todayCurves: DayCurves
        var state: DeviceState?
        /// Ombre des bâtiments sur chaque champ placé dans la scène Soleil.
        var shading: [UUID: Shading.Profile] = [:]
        /// Dernier calage appris avec ces mêmes champs, pour les semaines
        /// sans ciel dégagé.
        var previousGain: Double?

        /// Calage appris sur les mesures ; nil sans assez de ciel dégagé.
        var learntGain: Double? {
            guard latitude != 0 || longitude != 0 else { return nil }
            return SolarGain.estimate(days: recentDays + [todayCurves], arrays: arrays,
                                      latitude: latitude, longitude: longitude,
                                      cloudCover: weather?.hourlyCloud ?? [], shading: shading,
                                      fullLevel: (state?.socMax ?? 100) - 3,
                                      calendar: calendar)
        }
    }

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
    }

    /// Horizons calculés, en heures.
    static let horizons = [24, 48]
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
    private struct StoredGain: Codable {
        var gain: Double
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
        monitor.$state
            .map { state in
                "\(state?.electricLevel ?? -1)|\(state?.socMin ?? -1)|\(state?.socMax ?? -1)|\(state?.outputLimit ?? -1)|\(state?.inputLimit ?? -1)"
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
        let arrays = PanelArrayStore.load(from: defaults)
        let source = Source(now: now, latitude: location.lat, longitude: location.lon,
                            arrays: arrays, weather: weather.weather,
                            weatherError: weather.lastError, recentDays: recentDays,
                            todayCurves: monitor.todayCurves, state: monitor.state,
                            shading: shadingProfiles(for: arrays), previousGain: storedGain(for: arrays))
        let result = Self.snapshot(source, generation: generation)
        if let gain = result.learntGain { store(gain, for: arrays) }
        snapshot = result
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

    private func storedGain(for arrays: [PanelArray]) -> Double? {
        guard let data = defaults.data(forKey: Self.gainKey),
              let stored = try? JSONDecoder().decode(StoredGain.self, from: data),
              stored.signature == Self.signature(arrays), SolarGain.bounds.contains(stored.gain) else { return nil }
        return stored.gain
    }

    private func store(_ gain: Double, for arrays: [PanelArray]) {
        let stored = StoredGain(gain: gain, signature: Self.signature(arrays))
        guard storedGain(for: arrays) != gain, let data = try? JSONEncoder().encode(stored) else { return }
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

    /// Tout le calcul, sans `Monitor` ni préférences : mêmes entrées, mêmes chiffres.
    static func snapshot(_ source: Source, generation: Int = 0) -> Snapshot {
        let loadProfile = EnergyForecast.loadProfile(source.recentDays)
        let learnt = EnergyForecast.calibrate(source.recentDays + [source.todayCurves])
        let learntGain = source.learntGain
        let correction = SolarCorrection(gain: learntGain ?? source.previousGain ?? 1, shading: source.shading)
        var inputs: [Int: ProjectionInputs] = [:]
        for hours in horizons {
            inputs[hours] = Self.inputs(source, hours: hours, loadProfile: loadProfile, learnt: learnt,
                                         correction: correction)
        }
        let calibration = learnt ?? source.state?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:))
        return Snapshot(generation: generation, now: source.now, inputs: inputs,
                        today: TodayForecast.make(source, loadProfile: loadProfile, calibration: calibration,
                                                  correction: correction),
                        correction: correction, learntGain: learntGain)
    }

    /// Entrées de Projections pour un horizon : courbes solaires par ciel au
    /// quart d'heure depuis `now`, profil, calibration, valeurs de la batterie.
    static func inputs(_ source: Source, hours: Int, loadProfile: [Double?],
                       learnt: EnergyForecast.Calibration?,
                       correction: SolarCorrection = .none) -> ProjectionInputs {
        let start = Date(timeIntervalSince1970: (source.now.timeIntervalSince1970 / 900).rounded(.down) * 900)
        let hasSite = source.latitude != 0 || source.longitude != 0
        var solar: [ScenarioSettings.Sky: [SolarForecast.Point]] = [:]
        if hasSite, !source.arrays.isEmpty {
            // Ciels de référence : une nébulosité constante sur tout l'horizon.
            let firstHour = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
            func constant(_ percent: Double) -> [SolarForecast.CloudCover] {
                (0...hours).map { .init(hourStart: firstHour.addingTimeInterval(Double($0) * 3600), percent: percent) }
            }
            for sky in ScenarioSettings.Sky.allCases {
                let cover: [SolarForecast.CloudCover] = switch sky {
                case .forecast: source.weather?.hourlyCloud ?? []
                case .clear: constant(0)
                case .overcast: constant(100)
                }
                solar[sky] = SolarForecast.curve(calendar: source.calendar, arrays: source.arrays,
                                                 latitude: source.latitude, longitude: source.longitude,
                                                 from: start, hours: Double(hours), cloudCover: cover,
                                                 correction: correction)
            }
        }
        let state = source.state
        var current: CurrentBattery?
        if let level = state?.electricLevel {
            current = CurrentBattery(
                level: level, knownFloor: state?.socMin, knownCeiling: state?.socMax,
                outputLimit: state?.outputLimit.flatMap { $0 > 0 ? $0 : nil },
                inputLimit: state?.inputLimit.flatMap { $0 > 0 ? $0 : nil })
        }
        return ProjectionInputs(
            start: start, horizonHours: hours, hasSite: hasSite, hasPanelArrays: !source.arrays.isEmpty,
            weatherError: source.weatherError, solar: solar, loadProfile: loadProfile,
            loadShape: EnergyForecast.loadShape(loadProfile),
            hasConsumption: loadProfile.contains { $0 != nil },
            calibration: learnt ?? state?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:)),
            calibrated: learnt != nil, current: current)
    }
}
