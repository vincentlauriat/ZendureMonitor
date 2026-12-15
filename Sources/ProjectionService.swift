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
/// chaque minute, à chaque météo reçue, à chaque révision des courbes
/// d'énergie, quand niveau / réserve / plafond / limite de sortie changent,
/// quand la position change, et les jours récents sont rechargés au
/// changement de jour. Le calcul lui-même est une fonction pure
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
    }

    /// Résultat d'un calcul.
    struct Snapshot {
        /// Numéro du calcul : les vues s'y accrochent pour se mettre à jour.
        let generation: Int
        let now: Date
        /// Entrées de Projections, par horizon (24 et 48 h).
        let inputs: [Int: ProjectionsView.Inputs]
        /// Situation actuelle (météo prévue, réglages neutres), par horizon.
        let baselines: [Int: Outcome]
        /// Prévision d'aujourd'hui pour les cartes de Mesures.
        let today: TodayForecast
    }

    /// Horizons calculés, en heures.
    static let horizons = [24, 48]
    /// Jours de mesure pris pour le profil de consommation et la calibration.
    static let recentDayCount = 7

    @Published private(set) var snapshot: Snapshot?

    private let monitor: Monitor
    private let weather = WeatherService()
    private var recentDays: [DayCurves] = []
    private var generation = 0
    private var cancellables: Set<AnyCancellable> = []
    private var loop: Task<Void, Never>?
    private var pendingRefresh: Task<Void, Never>?
    private var recentDaysTask: Task<Void, Never>?
    private var location: (lat: Double, lon: Double) = (0, 0)

    init(monitor: Monitor) {
        self.monitor = monitor
    }

    /// Lance les déclencheurs et la boucle d'une minute — à appeler une fois, au lancement.
    func start() {
        guard loop == nil else { return }
        location = Self.storedLocation()
        weather.refresh(latitude: location.lat, longitude: location.lon)

        // Les `@Published` émettent avant l'écriture : le recalcul est reporté
        // d'un tour (et regroupé) pour lire les nouvelles valeurs.
        monitor.$state
            .map { state in
                "\(state?.electricLevel ?? -1)|\(state?.socMin ?? -1)|\(state?.socMax ?? -1)|\(state?.outputLimit ?? -1)"
            }
            .removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        monitor.$energyRevision.dropFirst()
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        monitor.$todayCurves.map(\.day).removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.reloadRecentDays() }
            .store(in: &cancellables)
        weather.$weather.dropFirst()
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        weather.$lastError.dropFirst()
            .sink { [weak self] _ in self?.requestRefresh() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in self?.locationMayHaveChanged() }
            .store(in: &cancellables)

        loop = Task { [weak self] in
            await self?.loadRecentDays()
            self?.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { return }
                // Cache de 30 min dans WeatherService : sans effet entre deux météos.
                self.weather.refresh(latitude: self.location.lat, longitude: self.location.lon)
                self.refresh()
            }
        }
    }

    /// Recalcule maintenant (ouverture d'une vue qui veut des chiffres à l'instant).
    func refresh(now: Date = .now) {
        generation += 1
        let source = Source(now: now, latitude: location.lat, longitude: location.lon,
                            arrays: PanelArrayStore.load(), weather: weather.weather,
                            weatherError: weather.lastError, recentDays: recentDays,
                            todayCurves: monitor.todayCurves, state: monitor.state)
        snapshot = Self.snapshot(source, generation: generation)
    }

    private func requestRefresh() {
        guard pendingRefresh == nil else { return }
        pendingRefresh = Task { [weak self] in
            self?.pendingRefresh = nil
            self?.refresh()
        }
    }

    private func reloadRecentDays() {
        recentDaysTask?.cancel()
        recentDaysTask = Task { [weak self] in
            await self?.loadRecentDays()
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func loadRecentDays() async {
        let days = await monitor.loadRecentCurves(before: monitor.todayCurves.day, count: Self.recentDayCount)
        guard !Task.isCancelled else { return }
        recentDays = days
    }

    private func locationMayHaveChanged() {
        let stored = Self.storedLocation()
        guard stored != location else { return }
        location = stored
        weather.refresh(latitude: stored.lat, longitude: stored.lon)
        requestRefresh()
    }

    private static func storedLocation() -> (lat: Double, lon: Double) {
        (UserDefaults.standard.double(forKey: "sunLatitude"), UserDefaults.standard.double(forKey: "sunLongitude"))
    }

    // MARK: - Calcul pur

    /// Tout le calcul, sans `Monitor` ni préférences : mêmes entrées, mêmes chiffres.
    static func snapshot(_ source: Source, generation: Int = 0) -> Snapshot {
        let loadProfile = EnergyForecast.loadProfile(source.recentDays)
        let learnt = EnergyForecast.calibrate(source.recentDays + [source.todayCurves])
        var inputs: [Int: ProjectionsView.Inputs] = [:]
        var baselines: [Int: Outcome] = [:]
        for hours in horizons {
            let built = Self.inputs(source, hours: hours, loadProfile: loadProfile, learnt: learnt)
            inputs[hours] = built
            var neutral = ScenarioSettings()
            neutral.horizonHours = hours
            baselines[hours] = Outcome.pair(inputs: built, settings: neutral)?.reference
        }
        let calibration = learnt ?? source.state?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:))
        return Snapshot(generation: generation, now: source.now, inputs: inputs, baselines: baselines,
                        today: TodayForecast.make(source, loadProfile: loadProfile, calibration: calibration))
    }

    /// Entrées de Projections pour un horizon : courbes solaires par ciel au
    /// quart d'heure depuis `now`, profil, calibration, valeurs de la batterie.
    static func inputs(_ source: Source, hours: Int, loadProfile: [Double?],
                       learnt: EnergyForecast.Calibration?) -> ProjectionsView.Inputs {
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
                                                 from: start, hours: Double(hours), cloudCover: cover)
            }
        }
        let state = source.state
        var current: ProjectionsView.CurrentBattery?
        if let level = state?.electricLevel {
            current = ProjectionsView.CurrentBattery(
                level: level, knownFloor: state?.socMin, knownCeiling: state?.socMax,
                outputLimit: state?.outputLimit.flatMap { $0 > 0 ? $0 : nil })
        }
        return ProjectionsView.Inputs(
            start: start, horizonHours: hours, hasSite: hasSite, hasPanelArrays: !source.arrays.isEmpty,
            weatherError: source.weatherError, solar: solar, loadProfile: loadProfile,
            loadShape: EnergyForecast.loadShape(loadProfile),
            hasConsumption: loadProfile.contains { $0 != nil },
            calibration: learnt ?? state?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:)),
            calibrated: learnt != nil, current: current)
    }
}
