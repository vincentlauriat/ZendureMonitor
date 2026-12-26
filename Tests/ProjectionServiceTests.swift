import XCTest
import ZendureCore

/// Le calcul pur de `ProjectionService` doit donner les mêmes chiffres que les
/// deux chemins qu'il remplace (`ProjectionsView.refreshInputs` et
/// `TodayForecast.make` d'avant) : ils sont recopiés ici comme oracle.
@MainActor
final class ProjectionServiceTests: XCTestCase {
    private var paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private let lat = 43.7
    private let lon = 7.25
    private let arrays = [PanelArray(peakWatts: 1800, azimuth: 180, tilt: 30)]

    private func date(_ hour: Int, _ minute: Int = 0, day: Int = 21) -> Date {
        paris.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    /// Une journée type : charge solaire en milieu de journée, décharge le soir,
    /// maison à 300 W — de quoi calibrer la batterie et tirer un profil.
    private func measuredDay(_ key: String, home: Double = 300) -> DayCurves {
        var curves = DayCurves(day: key)
        let origin = Date(timeIntervalSince1970: 1_800_000_000)
        var level = 30.0
        for bucket in 0..<DayCurves.bucketCount {
            let hour = bucket / 12
            var battery = 0.0
            if (8..<14).contains(hour) {
                battery = -600
                level += 1
            } else if (18..<22).contains(hour) {
                battery = 400
                level -= 1
            }
            curves.ingest(.init(solar: (8..<16).contains(hour) ? 900 : 0, home: home, battery: battery,
                                soc: level, gridToHome: hour < 6 ? 40 : nil),
                          at: origin.addingTimeInterval(Double(bucket * 300)),
                          minuteOfDay: bucket * 5, maxDt: 600)
        }
        return curves
    }

    private func weather(from start: Date, hours: Int) -> WeatherService.Weather {
        let clouds = (0..<hours).map {
            SolarForecast.CloudCover(hourStart: start.addingTimeInterval(Double($0) * 3600),
                                     percent: Double(($0 * 17) % 100))
        }
        return WeatherService.Weather(temperature: 20, cloudCover: 40, weatherCode: 2,
                                      sunshineForecastSec: nil, hourlyCloud: clouds, fetchedAt: date(10))
    }

    private func source(now: Date, state: DeviceState?, recent: [DayCurves]? = nil,
                        weather: WeatherService.Weather? = nil,
                        arrays: [PanelArray]? = nil) -> ProjectionService.Source {
        ProjectionService.Source(
            now: now, calendar: paris, latitude: lat, longitude: lon, arrays: arrays ?? self.arrays,
            hourlyCloud: (weather ?? self.weather(from: date(0), hours: 72)).hourlyCloud, weatherError: nil,
            recentDays: recent ?? (1...7).map { measuredDay("2026-06-\(String(format: "%02d", 20 - $0))") },
            todayCurves: measuredDay("2026-06-21"), battery: state.map { BatteryReading($0) })
    }

    private func device(level: Double? = 62, floor: Double? = 15, ceiling: Double? = nil,
                        limit: Double? = 800) -> DeviceState {
        var state = DeviceState()
        state.electricLevel = level
        state.socMin = floor
        state.socMax = ceiling
        state.outputLimit = limit
        return state
    }

    /// Le calage solaire, ajouté depuis : appris sur les mêmes jours.
    private func correction(_ s: ProjectionService.Source) -> SolarCorrection {
        SolarCorrection(gain: SolarGain.estimate(
            days: s.recentDays + [s.todayCurves], arrays: s.arrays, latitude: s.latitude, longitude: s.longitude,
            cloudCover: s.hourlyCloud, fullLevel: (s.battery?.socMax ?? 100) - 3, calendar: paris) ?? 1)
    }

    /// Le plafond de charge AC de l'appareil arrive jusqu'au scénario ; 0 ou
    /// absent veut dire inconnu, et l'option heures creuses ne simule rien.
    func testInputLimitReachesGridChargingScenario() throws {
        let tariff = Tariff(peakPrice: 0.27, offPeakPrice: 0.20,
                            offPeakRanges: [.init(start: (22, 0), end: (6, 0))])
        var settings = ScenarioSettings()
        settings.gridCharging = true
        for (limit, expected) in [(800.0, 800.0), (0, nil), (nil, nil)] as [(Double?, Double?)] {
            var state = device(level: 20)
            state.inputLimit = limit
            let inputs = ProjectionService.snapshot(source(now: date(20), state: state)).inputs[24]!
            XCTAssertEqual(inputs.current?.inputLimit, expected)
            let pair = try XCTUnwrap(Outcome.pair(inputs: inputs, settings: settings, tariff: tariff))
            XCTAssertEqual(pair.scenario.balance.gridToBatteryWh > 0, expected != nil)
            XCTAssertEqual(pair.reference.balance.gridToBatteryWh, 0)
        }
    }

    // MARK: - Oracles : l'ancien code des vues

    /// `ProjectionsView.refreshInputs` d'avant le service.
    private func oldInputs(_ s: ProjectionService.Source, hours: Int) -> ProjectionInputs {
        let start = Date(timeIntervalSince1970: (s.now.timeIntervalSince1970 / 900).rounded(.down) * 900)
        let hasSite = s.latitude != 0 || s.longitude != 0
        var solar: [ScenarioSettings.Sky: [SolarForecast.Point]] = [:]
        if hasSite, !s.arrays.isEmpty {
            let firstHour = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
            func constant(_ percent: Double) -> [SolarForecast.CloudCover] {
                (0...hours).map { .init(hourStart: firstHour.addingTimeInterval(Double($0) * 3600), percent: percent) }
            }
            for sky in ScenarioSettings.Sky.allCases {
                let cover: [SolarForecast.CloudCover] = switch sky {
                case .forecast: s.hourlyCloud
                case .clear: constant(0)
                case .overcast: constant(100)
                }
                solar[sky] = SolarForecast.curve(calendar: paris, arrays: s.arrays, latitude: s.latitude,
                                                 longitude: s.longitude, from: start, hours: Double(hours),
                                                 cloudCover: cover, correction: correction(s))
            }
        }
        let loadProfile = EnergyForecast.loadProfile(s.recentDays)
        let learnt = EnergyForecast.calibrate(s.recentDays + [s.todayCurves])
        let state = s.battery
        var current: CurrentBattery?
        if let level = state?.electricLevel {
            current = .init(level: level, knownFloor: state?.socMin, knownCeiling: state?.socMax,
                            outputLimit: state?.outputLimit.flatMap { $0 > 0 ? $0 : nil })
        }
        return ProjectionInputs(
            start: start, horizonHours: hours, hasSite: hasSite, hasPanelArrays: !s.arrays.isEmpty,
            weatherError: s.weatherError, solar: solar, loadProfile: loadProfile,
            loadShape: EnergyForecast.loadShape(loadProfile),
            hasConsumption: loadProfile.contains { $0 != nil },
            calibration: learnt ?? state?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:)),
            calibrated: learnt != nil, current: current)
    }

    /// `TodayForecast.make` d'avant le service (monitor remplacé par ses deux lectures).
    private func oldToday(_ s: ProjectionService.Source) -> TodayForecast {
        let now = s.now, calendar = paris
        let midnight = calendar.startOfDay(for: now)
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: midnight)!
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 900).rounded(.down) * 900)
        let hasSite = s.latitude != 0 || s.longitude != 0
        let cloud = s.hourlyCloud
        func curve(from: Date, to: Date) -> [SolarForecast.Point] {
            guard hasSite, to > from else { return [] }
            return SolarForecast.curve(calendar: calendar, arrays: s.arrays, latitude: s.latitude,
                                       longitude: s.longitude, from: from,
                                       hours: to.timeIntervalSince(from) / 3600, cloudCover: cloud,
                                       correction: correction(s))
        }
        let past = curve(from: midnight, to: start)
        let upcoming = curve(from: start, to: nextMidnight)
        let tomorrow = curve(from: nextMidnight, to: nextMidnight.addingTimeInterval(24 * 3600))
        let status: TodayForecast.Status = if !hasSite {
            .noSite
        } else if s.arrays.isEmpty {
            .noPanelArrays
        } else if past.isEmpty && upcoming.isEmpty {
            s.weatherError.map(TodayForecast.Status.weatherError) ?? .loadingWeather
        } else {
            .ready
        }
        var steps: [EnergyForecast.Step] = []
        var startLevel: Double?
        if let state = s.battery, let level = state.electricLevel, !upcoming.isEmpty {
            let profile = EnergyForecast.loadProfile(s.recentDays)
            let calibration = EnergyForecast.calibrate(s.recentDays + [s.todayCurves])
                ?? state.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:))
            if let calibration, profile.contains(where: { $0 != nil }) {
                let current = CurrentBattery(
                    level: level, knownFloor: state.socMin, knownCeiling: state.socMax,
                    outputLimit: state.outputLimit.flatMap { $0 > 0 ? $0 : nil })
                let battery = EnergyForecast.Battery(level: level, floor: current.floor,
                                                     ceiling: max(current.ceiling, current.floor),
                                                     outputLimit: current.outputLimit)
                steps = EnergyForecast.simulate(battery: battery, calibration: calibration, solar: upcoming) {
                    EnergyForecast.value(of: profile, at: $0, calendar: calendar)
                }
                startLevel = level
            }
        }
        let quarter: TimeInterval = 900
        return TodayForecast(
            status: status, now: now,
            solar: (past + upcoming).map { ChartPoint(date: $0.date, value: $0.watts / 1000) },
            upcomingSolarWh: SolarForecast.energyWh(upcoming),
            tomorrowSolarWh: tomorrow.isEmpty ? nil : SolarForecast.energyWh(tomorrow),
            battery: steps.map { ChartPoint(date: $0.date, value: -$0.batteryWatts / 1000) },
            level: steps.isEmpty ? [] : [ChartPoint(date: start, value: startLevel ?? 0)]
                + steps.map { ChartPoint(date: $0.date.addingTimeInterval(quarter), value: $0.level) },
            home: steps.map { ChartPoint(date: $0.date, value: $0.homeWatts / 1000) },
            grid: steps.map { ChartPoint(date: $0.date, value: $0.gridWatts) })
    }

    // MARK: - Comparaisons

    private func assertSame(_ new: ProjectionInputs, _ old: ProjectionInputs,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(new.start, old.start, file: file, line: line)
        XCTAssertEqual(new.horizonHours, old.horizonHours, file: file, line: line)
        XCTAssertEqual(new.hasSite, old.hasSite, file: file, line: line)
        XCTAssertEqual(new.hasPanelArrays, old.hasPanelArrays, file: file, line: line)
        XCTAssertEqual(new.weatherError, old.weatherError, file: file, line: line)
        XCTAssertEqual(new.solar, old.solar, file: file, line: line)
        XCTAssertEqual(new.loadProfile, old.loadProfile, file: file, line: line)
        XCTAssertEqual(new.loadShape?.dailyWh, old.loadShape?.dailyWh, file: file, line: line)
        XCTAssertEqual(new.hasConsumption, old.hasConsumption, file: file, line: line)
        XCTAssertEqual(new.calibration, old.calibration, file: file, line: line)
        XCTAssertEqual(new.calibrated, old.calibrated, file: file, line: line)
        XCTAssertEqual(new.current, old.current, file: file, line: line)
    }

    private func assertSame(_ new: TodayForecast, _ old: TodayForecast,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(new.status, old.status, file: file, line: line)
        XCTAssertEqual(new.now, old.now, file: file, line: line)
        XCTAssertEqual(new.solar, old.solar, file: file, line: line)
        XCTAssertEqual(new.upcomingSolarWh, old.upcomingSolarWh, file: file, line: line)
        XCTAssertEqual(new.tomorrowSolarWh, old.tomorrowSolarWh, file: file, line: line)
        XCTAssertEqual(new.battery, old.battery, file: file, line: line)
        XCTAssertEqual(new.level, old.level, file: file, line: line)
        XCTAssertEqual(new.home, old.home, file: file, line: line)
        XCTAssertEqual(new.grid, old.grid, file: file, line: line)
    }

    // MARK: - Tests

    func testInputsAndTodayMatchPreviousCodePaths() {
        let s = source(now: date(10, 7), state: device())
        let snapshot = ProjectionService.snapshot(s)
        XCTAssertNotNil(EnergyForecast.calibrate(s.recentDays + [s.todayCurves]),
                        "le jeu d'essai doit calibrer la batterie")
        for hours in ProjectionService.horizons {
            assertSame(snapshot.inputs[hours]!, oldInputs(s, hours: hours))
        }
        let today = oldToday(s)
        XCTAssertTrue(today.hasSimulation)
        assertSame(snapshot.today, today)
    }

    func testMatchesWithAssumedFloorAndNoOutputLimit() {
        let s = source(now: date(15, 52), state: device(level: 41, floor: nil, ceiling: nil, limit: 0))
        let snapshot = ProjectionService.snapshot(s)
        assertSame(snapshot.inputs[24]!, oldInputs(s, hours: 24))
        assertSame(snapshot.today, oldToday(s))
        XCTAssertEqual(snapshot.inputs[24]?.current?.floor, CurrentBattery.assumedFloor)
        XCTAssertNil(snapshot.inputs[24]?.current?.outputLimit)
    }

    func testMatchesWithoutWeatherOrDevice() {
        let noWeather = ProjectionService.Source(
            now: date(10, 7), calendar: paris, latitude: lat, longitude: lon, arrays: arrays,
            hourlyCloud: [], weatherError: "offline", recentDays: [], todayCurves: DayCurves(day: "2026-06-21"),
            battery: nil)
        let snapshot = ProjectionService.snapshot(noWeather)
        assertSame(snapshot.inputs[24]!, oldInputs(noWeather, hours: 24))
        assertSame(snapshot.today, oldToday(noWeather))
        XCTAssertEqual(snapshot.today.status, .weatherError("offline"))
    }

    /// Sans prévision météo, « Prévision » est simulée par ciel clair (et
    /// l'écran le dit) ; les autres ciels ne changent pas.
    func testMissingForecastFallsBackToClearSky() throws {
        let empty = WeatherService.Weather(temperature: 20, cloudCover: 40, weatherCode: 2,
                                           sunshineForecastSec: nil, hourlyCloud: [], fetchedAt: date(10))
        let snapshot = ProjectionService.snapshot(source(now: date(9), state: device(), weather: empty))
        let inputs = try XCTUnwrap(snapshot.inputs[24])
        XCTAssertTrue(inputs.forecastMissing)
        var settings = ScenarioSettings()
        XCTAssertEqual(settings.effectiveSky(inputs), .clear)
        let fallback = try XCTUnwrap(Outcome.pair(inputs: inputs, settings: settings))
        settings.sky = .clear
        let clear = try XCTUnwrap(Outcome.pair(inputs: inputs, settings: settings))
        XCTAssertEqual(fallback.scenario.balance.solarWh, clear.scenario.balance.solarWh)
        XCTAssertGreaterThan(fallback.scenario.balance.solarWh, 0)
        settings.sky = .overcast
        XCTAssertEqual(settings.effectiveSky(inputs), .overcast)
        // La référence reste la situation actuelle par ciel clair : un ciel
        // couvert s'en distingue, les écarts affichés ne sont pas nuls.
        let overcast = try XCTUnwrap(Outcome.pair(inputs: inputs, settings: settings))
        XCTAssertEqual(overcast.reference.balance.solarWh, clear.scenario.balance.solarWh)
        XCTAssertLessThan(overcast.scenario.balance.solarWh, overcast.reference.balance.solarWh)
        XCTAssertGreaterThan(ProjectionsView.sunniestStart(inputs: inputs, hours: 2), 0)

        let withWeather = try XCTUnwrap(ProjectionService.snapshot(source(now: date(9), state: device())).inputs[24])
        XCTAssertFalse(withWeather.forecastMissing)
        XCTAssertEqual(ScenarioSettings().effectiveSky(withWeather), .forecast)
    }

    func testMatchesWithoutSiteOrPanelArrays() {
        var noSite = source(now: date(10, 7), state: device())
        noSite.latitude = 0
        noSite.longitude = 0
        assertSame(ProjectionService.snapshot(noSite).today, oldToday(noSite))
        XCTAssertEqual(ProjectionService.snapshot(noSite).today.status, .noSite)

        let noArrays = source(now: date(10, 7), state: device(), arrays: [])
        let snapshot = ProjectionService.snapshot(noArrays)
        assertSame(snapshot.inputs[48]!, oldInputs(noArrays, hours: 48))
        assertSame(snapshot.today, oldToday(noArrays))
        XCTAssertEqual(snapshot.today.status, .noPanelArrays)
    }

    // MARK: - Déclencheurs

    private var transport = MonitorBehaviourTests.FakeTransport()

    /// Monitor sans boucles, collecteur factice et préférences jetables.
    private func makeService(throttle: TimeInterval = 60, tick: Duration = .seconds(60),
                             requestDelay: Duration? = nil) -> (ProjectionService, Monitor, UserDefaults) {
        let suite = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set("collector:1", forKey: "historyServer")
        transport = MonitorBehaviourTests.FakeTransport()
        transport.set("http://collector:1/days", json: "[\"2026-06-01\"]")
        let monitor = Monitor(defaults: defaults,
                              transport: requestDelay.map { DelayedTransport(base: transport, delay: $0) } ?? transport,
                              sleep: { _ in },
                              notifier: MonitorBehaviourTests.FakeNotifier(),
                              widgets: MonitorBehaviourTests.FakeWidgets(),
                              credentials: MonitorBehaviourTests.FakeCredentials(),
                              startLoops: false)
        return (ProjectionService(monitor: monitor, defaults: defaults, energyThrottle: throttle, tick: tick),
                monitor, defaults)
    }

    /// Collecteur lent : chaque requête met `delay` à répondre.
    private struct DelayedTransport: HTTPTransport {
        let base: MonitorBehaviourTests.FakeTransport
        let delay: Duration
        func data(from url: URL) async throws -> (Data, URLResponse) {
            try await Task.sleep(for: delay)
            return try await base.data(from: url)
        }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            try await Task.sleep(for: delay)
            return try await base.data(for: request)
        }
    }

    private func settle(_ seconds: Double = 0.3) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Aujourd'hui comprend les heures mesurées par le collecteur pendant
    /// que le Mac dormait, comme sur l'iPhone.
    func testTodayIncludesCollectorMeasurements() async throws {
        let (service, monitor, _) = makeService()
        let day = monitor.todayCurves.day
        var remote = DayCurves(day: day)
        remote.ingest(.init(solar: 500, home: 400, battery: 0, gridToHome: 100),
                      at: Date(), minuteOfDay: 60, maxDt: 60)
        transport.set("http://collector:1/curves?day=\(day)",
                      json: String(decoding: try JSONEncoder().encode(remote), as: UTF8.self))
        await monitor.loadServerCurves(day: day, force: true)
        XCTAssertTrue(monitor.todayCurves.solar.isEmpty, "rien mesuré par ce Mac")
        let today = service.currentSource().todayCurves
        XCTAssertEqual(today.solar.means[12], 500)
        XCTAssertEqual(today.solar.means, monitor.mergedTodayCurves.solar.means)
    }

    /// Avec deux SolarFlow, l'agrégat n'a pas de limite de charge : les
    /// projections additionnent celles des appareils, sauf si l'une manque.
    func testInputLimitAddsUpSeveralDevices() {
        let (service, monitor, _) = makeService()
        func reading(_ id: String, _ limit: Double?) -> DeviceReading {
            var state = device()
            state.inputLimit = limit
            return DeviceReading(id: id, name: id, state: state)
        }
        for (limits, expected) in [([800, 1200], 2000), ([800, nil], nil), ([800, 0], nil), ([800], 800)]
            as [([Double?], Double?)] {
            let devices = limits.enumerated().map { reading("SN\($0.offset)", $0.element) }
            monitor.devices = devices
            monitor.state = DeviceState.combine(devices.compactMap(\.state))
            XCTAssertEqual(service.currentSource().battery?.inputLimit, expected)
        }
    }

    func testNoSnapshotBeforeRecentDaysAreLoaded() async {
        let (service, _, _) = makeService()
        service.refresh()
        XCTAssertNil(service.snapshot, "sans les jours récents, la projection croirait à l'absence de consommation")
        service.start()
        service.refresh()
        XCTAssertNil(service.snapshot, "le chargement n'a pas encore rendu la main")
        await settle()
        XCTAssertNotNil(service.snapshot)
    }

    func testUnrelatedDefaultsWriteDoesNotRefresh() async {
        let (service, _, defaults) = makeService()
        service.start()
        await settle()
        let generation = service.snapshot?.generation
        XCTAssertNotNil(generation)
        defaults.set("x", forKey: "somethingElse")
        await settle()
        XCTAssertEqual(service.snapshot?.generation, generation)
    }

    func testRapidEnergyRevisionsRefreshAtMostOncePerWindow() async {
        let (service, monitor, _) = makeService(throttle: 2)
        service.start()
        await settle(0.3)
        let before = service.snapshot?.generation ?? 0
        for _ in 0..<5 { await monitor.loadServerCurves(day: "2026-06-01", force: true) }
        await settle(0.2)
        let inWindow = (service.snapshot?.generation ?? 0) - before
        XCTAssertLessThanOrEqual(inWindow, 1, "cinq révisions dans la fenêtre : un recalcul au plus")
        await settle(2.5)
        let afterWindow = (service.snapshot?.generation ?? 0) - before
        XCTAssertGreaterThanOrEqual(afterWindow, 1, "la fenêtre refermée, un recalcul a bien lieu")
        XCTAssertLessThanOrEqual(afterWindow, 2, "puis au plus un recalcul de fin de fenêtre")
    }

    /// Collecteur lent : la boucle tourne et le collecteur annonce ses jours
    /// pendant le chargement ; rien ne doit l'interrompre, le premier
    /// chargement aboutit et publie.
    func testFirstLoadCompletesDespiteTicksAndCollectorAnnouncements() async {
        let (service, _, _) = makeService(tick: .milliseconds(30), requestDelay: .milliseconds(40))
        service.start()
        var waited = 0.0
        while service.snapshot == nil, waited < 8 {
            await settle(0.1)
            waited += 0.1
        }
        XCTAssertNotNil(service.snapshot, "le premier chargement doit aboutir malgré les ticks et l'annonce de /days")
    }

    func testSeveralDevicesShareTheirReserve() {
        let limits = ProjectionService.sharedLimits([device(floor: 20, ceiling: 100), device(floor: 20, ceiling: 90)])
        XCTAssertEqual(limits.floor, 20)
        XCTAssertEqual(limits.ceiling, 95)
        XCTAssertNil(ProjectionService.sharedLimits([device(floor: 20), device(floor: nil)]).floor)
    }
}
