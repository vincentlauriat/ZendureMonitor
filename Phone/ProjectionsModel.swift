import Foundation
import Observation
import ZendureCore

/// Projections calculées sur l'iPhone avec les mêmes entrées que le Mac
/// (`ProjectionService`) : installation publiée par le Mac sur le collecteur
/// (`/settings`), 7 jours de courbes avant aujourd'hui plus celles du jour,
/// météo Open-Meteo à la position publiée, batterie lue dans `/now`.
///
/// Recalcul : quand niveau, réserve, plafond ou limite de sortie changent
/// (`batteryChanged`, au plus toutes les 15 s), sinon au plus une fois par
/// minute (`run`). Changer d'horizon ou de ciel ne refait que la simulation.
/// Tout résultat d'un collecteur remplacé entre-temps est jeté, et une
/// batterie qui n'est plus relevée met la projection en pause.
@MainActor
@Observable
final class ProjectionsModel {
    enum Status: Equatable {
        case idle
        case notConfigured
        /// Le compte Zendure ne dit ni la position, ni les panneaux, ni la consommation.
        case needsCollector
        case loading
        /// Le collecteur ne connaît pas `/settings`.
        case collectorTooOld
        /// Le Mac n'a pas encore publié l'installation.
        case noSettings
        /// Le collecteur ne répond plus : la dernière mesure (heure) ne vaut
        /// plus pour une projection qui part de maintenant.
        case paused(lastMeasure: Date?)
        case failed(String)
        case ready
    }

    /// Ciels proposés, dans l'ordre affiché.
    static let skies: [ScenarioSettings.Sky] = [.forecast, .clear, .overcast]

    var horizonHours = 24 { didSet { if horizonHours != oldValue { updatePair() } } }
    var sky = ScenarioSettings.Sky.forecast { didSet { if sky != oldValue { updatePair() } } }

    private(set) var status: Status = .idle
    private(set) var settings: InstallationSettings?
    private(set) var result: ProjectionCalculator.Result?
    private(set) var pair: Outcome.Pair?
    private(set) var weatherError: String?

    /// Open-Meteo, remplaçable dans les tests. Délai court : la première
    /// projection s'affiche sans elle, la prévision la complète ensuite.
    var fetchWeather: @Sendable (Double, Double) async throws -> OpenMeteo.Weather = { latitude, longitude in
        try await OpenMeteo.fetch(latitude: latitude, longitude: longitude, timeout: 15)
    }

    /// Collecteur auquel appartient l'état ci-dessous.
    private var server = ""
    private var settingsFetchedAt = Date.distantPast
    private var recentDays: [DayCurves] = []
    /// Jour (et collecteur) pour lequel `recentDays` a été chargé, et quand.
    private var recentDaysKey: String?
    private var recentDaysLoadedAt = Date.distantPast
    private var weather: OpenMeteo.Weather?
    private var weatherFor: (lat: Double, lon: Double)?
    private var lastBatteryRecompute = Date.distantPast
    private var pendingBattery: Task<Void, Never>?
    private var pendingReload: Task<Void, Never>?

    static let recentDayCount = 7
    static let settingsInterval: TimeInterval = 600
    static let recentDaysInterval: TimeInterval = 3600
    static let weatherInterval: TimeInterval = 1800
    /// Délai minimal entre deux recalculs dus à la batterie (le dernier état gagne).
    static let batteryThrottle: TimeInterval = 15
    /// Au-delà, la dernière mesure ne représente plus la batterie maintenant.
    static let maxBatteryAge: TimeInterval = 120

    /// Entrées de l'horizon choisi.
    var inputs: ProjectionInputs? { result?.inputs[horizonHours] }

    /// La prévision météo manque (chargement ou erreur) alors qu'une
    /// installation est connue : le ciel « Prévision » n'a pas de courbe.
    var forecastMissing: Bool { inputs?.forecastMissing ?? false }

    /// Ciel réellement calculé : « Prévision » sans météo passe au ciel
    /// clair, la même règle que sur le Mac (ZendureCore).
    var effectiveSky: ScenarioSettings.Sky {
        guard let inputs else { return sky }
        var settings = ScenarioSettings()
        settings.sky = sky
        return settings.effectiveSky(inputs)
    }

    /// Batterie d'un relevé en direct et récent ; nil sinon.
    static func liveBattery(_ source: NowModel, at date: Date = Date()) -> BatteryReading? {
        guard source.status == .live, let updatedAt = source.updatedAt,
              date.timeIntervalSince(updatedAt) < maxBatteryAge,
              let now = source.now, Double(now.age) < maxBatteryAge else { return nil }
        return BatteryReading(collector: now)
    }

    /// En pause alors que le relevé est revenu : recalculer sans attendre la
    /// boucle d'une minute (retour au premier plan, niveau inchangé).
    func canResume(_ source: NowModel) -> Bool {
        guard case .paused = status else { return false }
        return Self.liveBattery(source) != nil
    }

    /// Boucle d'une minute, tant que l'écran est affiché ; plus lente là où la
    /// projection ne sert qu'au décor.
    func run(source: NowModel, every seconds: Double = 60) async {
        while !Task.isCancelled {
            await update(source: source)
            // Rien de calculé encore : nouvel essai dans la minute.
            try? await Task.sleep(for: .seconds(result == nil ? min(seconds, 60) : seconds))
        }
    }

    /// L'adresse du collecteur a changé : rien de l'ancien ne reste affiché,
    /// même sur un onglet masqué.
    func sourceChanged(_ source: NowModel) {
        if source.sourceID != server { reset(for: source.sourceID) }
    }

    /// Le niveau ou les réglages de la batterie ont changé : recalcul sans
    /// réseau, au plus toutes les `batteryThrottle` secondes.
    func batteryChanged(source: NowModel) {
        guard source.sourceID == server, settings != nil else { return }
        let wait = Self.batteryThrottle - Date().timeIntervalSince(lastBatteryRecompute)
        guard wait > 0 else {
            lastBatteryRecompute = Date()
            recompute(source: source)
            return
        }
        guard pendingBattery == nil else { return }
        pendingBattery = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.pendingBattery = nil
            self.batteryChanged(source: source)
        }
    }

    /// Recharge ce qui a vieilli (installation, jours récents, météo) puis recalcule.
    func update(source: NowModel, now: Date = Date()) async {
        sourceChanged(source)
        let address = server
        guard !address.isEmpty else {
            status = .notConfigured
            return
        }
        guard source.measuresWholeHome else {
            status = .needsCollector
            return
        }
        let daysKey = "\(address)|\(DayKey.string(from: now))"
        if source.isDemo {
            settings = DemoData.settings()
            recentDays = DemoData.recentDays(count: Self.recentDayCount, now: now)
            recentDaysKey = daysKey
            weather = DemoData.weather(now: now)
            weatherError = nil
            recompute(source: source, now: now)
            return
        }
        guard let client = source.client else {
            status = .notConfigured
            return
        }
        if result == nil {
            // Une pause en cours reste affichée pendant le rechargement.
            if case .paused = status {} else { status = .loading }
        }
        // Une réponse d'un collecteur remplacé, ou d'une tâche annulée, ne touche à rien.
        func isCurrent() -> Bool { !Task.isCancelled && address == server }
        do {
            if settings == nil || now.timeIntervalSince(settingsFetchedAt) >= Self.settingsInterval {
                let fetched = try await client.settings()
                guard isCurrent() else { return }
                guard let fetched else {
                    let health = try await client.health()
                    guard isCurrent() else { return }
                    clearResult()
                    settings = nil
                    status = health.supportsSettings ? .noSettings : .collectorTooOld
                    return
                }
                settings = fetched
                settingsFetchedAt = now
            }
            if recentDaysKey != daysKey || now.timeIntervalSince(recentDaysLoadedAt) >= Self.recentDaysInterval {
                let days = try await loadRecentDays(client: client, before: now)
                guard isCurrent() else { return }
                recentDays = days
                recentDaysKey = daysKey
                recentDaysLoadedAt = now
            }
            // Première projection sans attendre la météo (repli annoncé), complétée à son arrivée.
            if result == nil { recompute(source: source, now: now) }
            if let settings { await refreshWeather(latitude: settings.latitude, longitude: settings.longitude, now: now) }
            guard isCurrent() else { return }
            recompute(source: source, now: now)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard isCurrent() else { return }
            // Un résultat déjà calculé reste affiché ; l'erreur ne vaut que sans lui.
            if result == nil { status = .failed(error.localizedDescription) }
        }
    }

    /// Courbes des jours qui précèdent aujourd'hui, le plus récent d'abord
    /// (comme `Monitor.loadRecentCurves`). Un jour absent, en erreur ou
    /// incomplet est sauté ; seuls un jeton refusé et l'annulation arrêtent tout.
    private func loadRecentDays(client: CollectorClient, before now: Date) async throws -> [DayCurves] {
        let calendar = Calendar.current
        var days: [DayCurves] = []
        for offset in 1...Self.recentDayCount {
            try Task.checkCancellation()
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { break }
            let key = DayKey.string(from: date)
            do {
                let curves = try await client.curves(day: key)
                if curves.day == key, curves.isValid { days.append(curves) }
            } catch CollectorClient.Failure.unauthorized {
                throw CollectorClient.Failure.unauthorized
            } catch let error as URLError where error.code == .cancelled {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        return days
    }

    /// Cache de 30 min, invalidé quand la position change (comme `WeatherService`).
    /// En cas d'erreur, la dernière météo reçue reste valable.
    private func refreshWeather(latitude: Double, longitude: Double, now: Date) async {
        guard latitude != 0 || longitude != 0 else { return }
        if let weather, let weatherFor, weatherFor == (latitude, longitude),
           now.timeIntervalSince(weather.fetchedAt) < Self.weatherInterval { return }
        let address = server
        do {
            let fetched = try await fetchWeather(latitude, longitude)
            guard address == server else { return }
            weather = fetched
            weatherFor = (latitude, longitude)
            weatherError = nil
        } catch {
            guard address == server, !Task.isCancelled else { return }
            if let weatherFor, weatherFor != (latitude, longitude) { weather = nil }
            weatherError = error.localizedDescription
        }
    }

    /// Calcul complet, comme `ProjectionService.refresh` sur le Mac : calage
    /// recalculé ici quand les mesures le permettent, sinon celui du Mac.
    func recompute(source: NowModel, now: Date = Date()) {
        guard let settings else { return }
        let today = DayKey.string(from: now)
        // Passé minuit, les jours récents sont ceux de la veille : les recharger d'abord.
        guard recentDaysKey == "\(server)|\(today)" else {
            reload(source: source)
            return
        }
        // Une mesure ancienne ne vaut pas pour une projection qui part de maintenant.
        if source.now != nil, Self.liveBattery(source, at: now) == nil {
            clearResult()
            status = .paused(lastMeasure: source.now.map { Date(timeIntervalSince1970: TimeInterval($0.ts)) })
            return
        }
        let todayCurves = source.curves.flatMap { $0.day == today ? $0 : nil } ?? DayCurves(day: today)
        let input = ProjectionSource(
            now: now, latitude: settings.latitude, longitude: settings.longitude, arrays: settings.arrays,
            hourlyCloud: weather?.hourlyCloud ?? [], weatherError: weatherError, recentDays: recentDays,
            todayCurves: todayCurves, battery: Self.liveBattery(source, at: now),
            shading: settings.correction.shading,
            // Comme le calage gardé par le Mac : seulement dans les bornes plausibles.
            previousGain: SolarGain.bounds.contains(settings.solarGain) ? settings.solarGain : nil,
            previousIrradianceGain: settings.irradianceGain.flatMap { SolarGain.bounds.contains($0) ? $0 : nil })
        result = ProjectionCalculator.result(input)
        status = .ready
        updatePair()
    }

    /// Nébulosité du décor (0…1) : ce que la prévision retire au ciel clair, sur
    /// les deux heures autour de `date` ; la nuit, un voile léger.
    func clouds(at date: Date, sky: ScenarioSettings.Sky) -> Double {
        switch sky {
        case .clear: return 0
        case .overcast: return 1
        case .forecast:
            guard let solar = result?.inputs[48]?.solar, let forecast = solar[.forecast], let clear = solar[.clear] else { return 0 }
            var expected = 0.0, possible = 0.0
            for (forecast, clear) in zip(forecast, clear) where abs(forecast.date.timeIntervalSince(date)) <= 7200 {
                expected += forecast.watts
                possible += clear.watts
            }
            return possible > 200 ? min(max((1 - expected / possible) / 0.75, 0), 1) : 0.2
        }
    }

    private func reload(source: NowModel) {
        guard pendingReload == nil else { return }
        pendingReload = Task { [weak self] in
            await self?.update(source: source)
            self?.pendingReload = nil
        }
    }

    private func updatePair() {
        var scenario = ScenarioSettings()
        scenario.horizonHours = horizonHours
        scenario.sky = sky
        pair = inputs.flatMap { Outcome.pair(inputs: $0, settings: scenario) }
    }

    private func clearResult() {
        result = nil
        pair = nil
    }

    private func reset(for address: String) {
        server = address
        clearResult()
        settings = nil
        settingsFetchedAt = .distantPast
        recentDays = []
        recentDaysKey = nil
        recentDaysLoadedAt = .distantPast
        weather = nil
        weatherFor = nil
        weatherError = nil
        pendingBattery?.cancel()
        pendingBattery = nil
        pendingReload?.cancel()
        pendingReload = nil
        lastBatteryRecompute = .distantPast
        status = .idle
    }
}
