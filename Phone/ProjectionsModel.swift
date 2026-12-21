import Foundation
import Observation
import ZendureCore

/// Projections calculées sur l'iPhone avec les mêmes entrées que le Mac
/// (`ProjectionService`) : installation publiée par le Mac sur le collecteur
/// (`/settings`), 7 jours de courbes avant aujourd'hui plus celles du jour,
/// météo Open-Meteo à la position publiée, batterie lue dans `/now`.
///
/// Recalcul : quand niveau, réserve, plafond ou limite de sortie changent
/// (`batteryChanged`), sinon au plus une fois par minute (`run`). Changer
/// d'horizon ou de ciel ne refait que la simulation. Tout résultat d'un
/// collecteur remplacé entre-temps est jeté.
@MainActor
@Observable
final class ProjectionsModel {
    enum Status: Equatable {
        case idle
        case notConfigured
        case loading
        /// Le collecteur ne connaît pas `/settings`.
        case collectorTooOld
        /// Le Mac n'a pas encore publié l'installation.
        case noSettings
        case failed(String)
        case ready
    }

    /// Ciels proposés, dans l'ordre affiché.
    static let skies: [ScenarioSettings.Sky] = [.forecast, .clear, .overcast]
    /// Repli quand la prévision météo manque : le ciel le plus favorable,
    /// annoncé comme tel à l'écran.
    static let fallbackSky = ScenarioSettings.Sky.clear

    var horizonHours = 24 { didSet { if horizonHours != oldValue { updatePair() } } }
    var sky = ScenarioSettings.Sky.forecast { didSet { if sky != oldValue { updatePair() } } }

    private(set) var status: Status = .idle
    private(set) var settings: InstallationSettings?
    private(set) var result: ProjectionCalculator.Result?
    private(set) var pair: Outcome.Pair?
    private(set) var weatherError: String?
    private(set) var computedAt: Date?

    /// Open-Meteo, remplaçable dans les tests.
    var fetchWeather: @Sendable (Double, Double) async throws -> OpenMeteo.Weather = { latitude, longitude in
        try await OpenMeteo.fetch(latitude: latitude, longitude: longitude)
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

    static let recentDayCount = 7
    static let settingsInterval: TimeInterval = 600
    static let recentDaysInterval: TimeInterval = 3600
    static let weatherInterval: TimeInterval = 1800

    /// Entrées de l'horizon choisi.
    var inputs: ProjectionInputs? { result?.inputs[horizonHours] }

    /// La prévision météo manque (chargement ou erreur) : le ciel « Prévision » n'a pas de courbe.
    var forecastMissing: Bool { inputs.map { $0.solar[.forecast]?.isEmpty != false } ?? false }

    /// Ciel réellement calculé : « Prévision » sans météo passe au repli.
    var effectiveSky: ScenarioSettings.Sky {
        sky == .forecast && forecastMissing ? Self.fallbackSky : sky
    }

    /// Boucle d'une minute, tant que l'écran est affiché.
    func run(source: NowModel) async {
        while !Task.isCancelled {
            await update(source: source)
            try? await Task.sleep(for: .seconds(60))
        }
    }

    /// Le niveau ou les réglages de la batterie ont changé : recalcul sans réseau.
    func batteryChanged(source: NowModel) {
        guard source.server.trimmingCharacters(in: .whitespacesAndNewlines) == server, settings != nil else { return }
        recompute(source: source)
    }

    /// Recharge ce qui a vieilli (installation, jours récents, météo) puis recalcule.
    func update(source: NowModel, now: Date = Date()) async {
        let address = source.server.trimmingCharacters(in: .whitespacesAndNewlines)
        if address != server { reset(for: address) }
        guard !address.isEmpty else {
            status = .notConfigured
            return
        }
        if source.isDemo {
            settings = DemoData.settings()
            recentDays = DemoData.recentDays(count: Self.recentDayCount, now: now)
            weather = DemoData.weather(now: now)
            weatherError = nil
            recompute(source: source, now: now)
            return
        }
        guard let client = source.client else {
            status = .notConfigured
            return
        }
        if result == nil { status = .loading }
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
            let today = DayKey.string(from: now)
            let daysKey = "\(address)|\(today)"
            if recentDaysKey != daysKey || now.timeIntervalSince(recentDaysLoadedAt) >= Self.recentDaysInterval {
                let days = try await loadRecentDays(client: client, before: now)
                guard isCurrent() else { return }
                recentDays = days
                recentDaysKey = daysKey
                recentDaysLoadedAt = now
            }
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
    /// (comme `Monitor.loadRecentCurves`) ; un jour inconnu du collecteur est sauté.
    private func loadRecentDays(client: CollectorClient, before now: Date) async throws -> [DayCurves] {
        let calendar = Calendar.current
        var days: [DayCurves] = []
        for offset in 1...Self.recentDayCount {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { break }
            do {
                days.append(try await client.curves(day: DayKey.string(from: date)))
            } catch CollectorClient.Failure.http(404) {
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
        let todayCurves = source.curves.flatMap { $0.day == today ? $0 : nil } ?? DayCurves(day: today)
        let battery = source.now.flatMap { BatteryReading(collector: $0) }
        let input = ProjectionSource(
            now: now, latitude: settings.latitude, longitude: settings.longitude, arrays: settings.arrays,
            hourlyCloud: weather?.hourlyCloud ?? [], weatherError: weatherError, recentDays: recentDays,
            todayCurves: todayCurves, battery: battery, shading: settings.correction.shading,
            previousGain: settings.solarGain)
        result = ProjectionCalculator.result(input)
        computedAt = now
        status = .ready
        updatePair()
    }

    private func updatePair() {
        var scenario = ScenarioSettings()
        scenario.horizonHours = horizonHours
        scenario.sky = effectiveSky
        pair = inputs.flatMap { Outcome.pair(inputs: $0, settings: scenario) }
    }

    private func clearResult() {
        result = nil
        pair = nil
        computedAt = nil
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
        status = .idle
    }
}
