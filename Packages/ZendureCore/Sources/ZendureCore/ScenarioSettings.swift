import Foundation

// MARK: - Hypothèses

/// Réglages du scénario. Les réglages de batterie à nil suivent la valeur
/// actuelle de l'appareil.
public struct ScenarioSettings: Equatable {
    public enum Sky: String, CaseIterable, Hashable {
        case clear, forecast, overcast
    }

    public enum Appliance: String, CaseIterable, Hashable {
        case none, washer, oven, dishwasher, car, custom

        /// Les appareils proposés en icônes.
        public static let icons: [Appliance] = [.washer, .dishwasher, .oven, .car]

        public var preset: (watts: Double, hours: Double)? {
            switch self {
            case .none, .custom: nil
            case .washer: (2000, 2)
            case .oven: (2500, 1)
            case .dishwasher: (1800, 1.5)
            case .car: (3700, 4)
            }
        }
    }

    /// Valeur du curseur de limite de sortie qui veut dire « sans limite ».
    public static let unlimitedOutput = 2400.0

    public var horizonHours = 24
    public var sky = Sky.forecast
    public var solarPercent = 100.0
    /// Consommation visée (kWh par jour), nil = celle mesurée.
    public var targetDailyKWh: Double?
    /// Talon visé (W), nil = celui mesuré.
    public var baseloadWatts: Double?
    public var appliance = Appliance.none
    public var applianceWatts = 2000.0
    public var applianceHours = 2.0
    public var applianceStartHours = 2.0
    public var level: Double?
    public var floor: Double?
    public var ceiling: Double?
    public var outputLimit: Double?

    public init() {}

    /// Réglages neutres (situation actuelle) au même horizon.
    public var neutral: ScenarioSettings {
        var neutral = ScenarioSettings()
        neutral.horizonHours = horizonHours
        return neutral
    }

    /// Le scénario diffère de la situation actuelle (l'horizon n'est pas une hypothèse).
    public var isModified: Bool { self != neutral }

    public mutating func reset() { self = neutral }

    public func scenario(start: Date) -> EnergyForecast.Scenario {
        EnergyForecast.Scenario(
            solarFactor: solarPercent / 100, targetDailyWh: targetDailyKWh.map { $0 * 1000 },
            baseloadWatts: baseloadWatts,
            extraLoads: appliance == .none ? [] : [
                .init(watts: applianceWatts, start: start.addingTimeInterval(applianceStartHours * 3600),
                      duration: applianceHours * 3600),
            ])
    }

    public func battery(current: CurrentBattery) -> EnergyForecast.Battery {
        let limit: Double? = if let outputLimit {
            outputLimit >= Self.unlimitedOutput ? nil : outputLimit
        } else {
            current.outputLimit
        }
        let floor = floor ?? current.floor
        return EnergyForecast.Battery(level: level ?? current.level, floor: floor,
                                      ceiling: max(ceiling ?? current.ceiling, floor), outputLimit: limit)
    }
}

// MARK: - Résultat

/// Une projection calculée : flux au quart d'heure, bilan et repères de stockage.
public struct Outcome {
    public struct Storage {
        public let summary: EnergyForecast.Storage
        public let floor: Double
        public let ceiling: Double
        /// Niveau projeté (%).
        public let levels: [ChartPoint]
        /// La simulation s'arrête avant la fin de l'horizon.
        public let truncated: Bool
    }

    /// Le scénario et la situation actuelle, calculés sur les mêmes entrées.
    public struct Pair {
        public let scenario: Outcome
        public let reference: Outcome
    }

    public let steps: [EnergyForecast.Step]
    public let balance: EnergyForecast.Balance
    public let storage: Storage

    public static func pair(inputs: ProjectionInputs, settings: ScenarioSettings) -> Pair? {
        guard let current = inputs.current, let calibration = inputs.calibration, inputs.hasConsumption,
              let solar = inputs.solar[settings.effectiveSky(inputs)], !solar.isEmpty
        else { return nil }
        let calendar = Calendar.current
        let profile = inputs.loadProfile
        let base: (Date) -> Double? = { EnergyForecast.value(of: profile, at: $0, calendar: calendar) }
        let hypotheses = settings.scenario(start: inputs.start)
        let scenario = make(solar: hypotheses.solar(solar), load: hypotheses.load(base, shape: inputs.loadShape),
                            battery: settings.battery(current: current),
                            calibration: calibration, inputs: inputs)
        // Référence : réglages actuels, prévision météo ou, sans elle, ciel
        // clair comme le scénario neutre. Sans aucune courbe, le scénario sert
        // de référence.
        let neutralSolar = inputs.solar[settings.neutral.effectiveSky(inputs)] ?? []
        let reference = neutralSolar.isEmpty
            ? scenario
            : make(solar: neutralSolar, load: base, battery: settings.neutral.battery(current: current),
                   calibration: calibration, inputs: inputs)
        return Pair(scenario: scenario, reference: reference)
    }

    private static func make(solar: [SolarForecast.Point], load: @escaping (Date) -> Double?,
                             battery: EnergyForecast.Battery, calibration: EnergyForecast.Calibration,
                             inputs: ProjectionInputs) -> Outcome {
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration, solar: solar, load: load)
        let summary = EnergyForecast.storage(steps: steps, battery: battery, calibration: calibration,
                                             start: inputs.start, load: load)
        let levels = [ChartPoint(date: inputs.start, value: battery.level)]
            + steps.map { ChartPoint(date: $0.date.addingTimeInterval(900), value: $0.level) }
        return Outcome(steps: steps, balance: EnergyForecast.balance(steps),
                       storage: Storage(summary: summary, floor: battery.floor, ceiling: battery.ceiling,
                                        levels: levels, truncated: summary.simulatedUntil < inputs.end))
    }
}

extension ProjectionInputs {
    /// Site et champs connus, mais pas (encore) de prévision météo.
    public var forecastMissing: Bool {
        hasSite && hasPanelArrays && (solar[.forecast]?.isEmpty ?? true)
    }
}

extension ScenarioSettings {
    /// Ciel réellement simulé : sans prévision météo, « Prévision » est
    /// simulée par ciel clair (l'écran doit le dire), plutôt que rien.
    public func effectiveSky(_ inputs: ProjectionInputs) -> Sky {
        sky == .forecast && inputs.forecastMissing ? .clear : sky
    }
}
