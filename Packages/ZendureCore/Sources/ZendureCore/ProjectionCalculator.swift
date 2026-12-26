import Foundation

/// Valeurs de l'appareil que lit le calcul des projections.
public struct BatteryReading: Equatable {
    /// % — niveau moyen.
    public var electricLevel: Double?
    /// % — plancher de décharge (`minSoc`).
    public var socMin: Double?
    /// % — plafond de charge (`socSet`).
    public var socMax: Double?
    /// W — plafond de sortie.
    public var outputLimit: Double?
    /// W — plafond de charge AC (charge depuis le réseau).
    public var inputLimit: Double?
    /// Capacité totale des packs (Wh), nil si un modèle est inconnu.
    public var batteryCapacityWh: Double?

    public init(electricLevel: Double? = nil, socMin: Double? = nil, socMax: Double? = nil,
                outputLimit: Double? = nil, inputLimit: Double? = nil, batteryCapacityWh: Double? = nil) {
        self.electricLevel = electricLevel
        self.socMin = socMin
        self.socMax = socMax
        self.outputLimit = outputLimit
        self.inputLimit = inputLimit
        self.batteryCapacityWh = batteryCapacityWh
    }

    /// Lecture du collecteur (`/now`), avec la même règle que l'agrégat du Mac
    /// (`DeviceState.combine`) : un seul appareil garde ses réglages ; plusieurs
    /// donnent le niveau moyen pondéré (`soc` du collecteur), la capacité de
    /// tous les packs, la réserve et le plafond moyens (`sharedLimit`), mais
    /// aucune limite de sortie : celle d'un appareil ne vaut pas pour
    /// l'ensemble. Nil sans appareil.
    public init?(collector now: CollectorNow) {
        guard let first = now.devices.first else { return nil }
        let capacity = BatteryPack.totalCapacityWh(packTypes: now.devices.flatMap(\.packTypes))
        if now.devices.count == 1 {
            self.init(electricLevel: now.soc, socMin: first.socMin, socMax: first.socMax,
                      outputLimit: first.outputLimit, batteryCapacityWh: capacity)
        } else {
            func shared(_ value: (CollectorNow.Device) -> Double?) -> Double? {
                Self.sharedLimit(now.devices.map { (value($0), $0.packs) })
            }
            self.init(electricLevel: now.soc, socMin: shared(\.socMin), socMax: shared(\.socMax),
                      batteryCapacityWh: capacity)
        }
    }

    /// Réserve (ou plafond) de plusieurs batteries vues comme une seule :
    /// moyenne pondérée par les packs, comme le niveau. Nil dès que l'une ne la
    /// donne pas.
    public static func sharedLimit(_ devices: [(percent: Double?, packs: Int)]) -> Double? {
        let known = devices.compactMap { device in
            device.percent.map { (percent: $0, weight: Double(max(device.packs, 1))) }
        }
        guard !known.isEmpty, known.count == devices.count else { return nil }
        return known.reduce(0) { $0 + $1.percent * $1.weight } / known.reduce(0) { $0 + $1.weight }
    }
}

/// Entrées brutes du calcul des projections.
public struct ProjectionSource {
    public var now: Date
    public var calendar: Calendar
    public var latitude: Double
    public var longitude: Double
    public var arrays: [PanelArray]
    /// Nébulosité heure par heure (vide sans météo).
    public var hourlyCloud: [SolarForecast.CloudCover]
    public var weatherError: String?
    /// Jours mesurés qui précèdent aujourd'hui (profil de consommation, calibration).
    public var recentDays: [DayCurves]
    public var todayCurves: DayCurves
    public var battery: BatteryReading?
    /// Ombre des bâtiments sur chaque champ placé dans la scène Soleil.
    public var shading: [UUID: Shading.Profile]
    /// Dernier calage appris avec ces mêmes champs, pour les semaines
    /// sans ciel dégagé.
    public var previousGain: Double?
    /// Le même, pour le modèle au rayonnement.
    public var previousIrradianceGain: Double?

    public init(now: Date, calendar: Calendar = .current, latitude: Double, longitude: Double,
                arrays: [PanelArray], hourlyCloud: [SolarForecast.CloudCover] = [], weatherError: String?,
                recentDays: [DayCurves], todayCurves: DayCurves, battery: BatteryReading?,
                shading: [UUID: Shading.Profile] = [:], previousGain: Double? = nil,
                previousIrradianceGain: Double? = nil) {
        self.now = now
        self.calendar = calendar
        self.latitude = latitude
        self.longitude = longitude
        self.arrays = arrays
        self.hourlyCloud = hourlyCloud
        self.weatherError = weatherError
        self.recentDays = recentDays
        self.todayCurves = todayCurves
        self.battery = battery
        self.shading = shading
        self.previousGain = previousGain
        self.previousIrradianceGain = previousIrradianceGain
    }

    /// Calage appris sur les mesures ; nil sans assez de ciel dégagé.
    public var learntGain: Double? {
        guard latitude != 0 || longitude != 0 else { return nil }
        return SolarGain.estimate(days: recentDays + [todayCurves], arrays: arrays,
                                  latitude: latitude, longitude: longitude,
                                  cloudCover: hourlyCloud, shading: shading,
                                  fullLevel: (battery?.socMax ?? 100) - 3,
                                  calendar: calendar)
    }

    /// Le même calage pour le modèle au rayonnement ; nil sans rayonnement connu.
    public var learntIrradianceGain: Double? {
        guard latitude != 0 || longitude != 0 else { return nil }
        return SolarGain.irradianceEstimate(days: recentDays + [todayCurves], arrays: arrays,
                                            latitude: latitude, longitude: longitude,
                                            cloudCover: hourlyCloud, shading: shading,
                                            fullLevel: (battery?.socMax ?? 100) - 3,
                                            calendar: calendar)
    }
}

/// Calcul pur des projections (batterie, énergie) : mêmes entrées, mêmes chiffres
/// sur le Mac et l'iPhone.
public enum ProjectionCalculator {
    /// Horizons calculés, en heures.
    public static let horizons = [24, 48]

    /// Résultat d'un calcul.
    public struct Result {
        /// Entrées de Projections, par horizon (24 et 48 h).
        public let inputs: [Int: ProjectionInputs]
        /// Prévision d'aujourd'hui pour les cartes de Mesures.
        public let today: TodayForecast
        /// Calage et ombrage appliqués à toute la prévision solaire.
        public let correction: SolarCorrection
        /// Calage appris à ce calcul ; nil quand `correction` reprend l'ancien ou 1.
        public let learntGain: Double?
        /// Le même, pour le modèle au rayonnement.
        public let learntIrradianceGain: Double?
    }

    /// Tout le calcul, sans appareil ni préférences.
    public static func result(_ source: ProjectionSource) -> Result {
        let loadProfile = EnergyForecast.loadProfile(source.recentDays,
                                                     floor: source.battery?.socMin ?? CurrentBattery.assumedFloor)
        let learnt = EnergyForecast.calibrate(source.recentDays + [source.todayCurves])
        let learntGain = source.learntGain
        let learntIrradianceGain = source.learntIrradianceGain
        let correction = SolarCorrection(gain: learntGain ?? source.previousGain ?? 1,
                                         irradianceGain: learntIrradianceGain ?? source.previousIrradianceGain,
                                         shading: source.shading)
        var inputs: [Int: ProjectionInputs] = [:]
        for hours in horizons {
            inputs[hours] = Self.inputs(source, hours: hours, loadProfile: loadProfile, learnt: learnt,
                                         correction: correction)
        }
        let calibration = learnt ?? source.battery?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:))
        return Result(inputs: inputs,
                      today: TodayForecast.make(source, loadProfile: loadProfile, calibration: calibration,
                                                correction: correction),
                      correction: correction, learntGain: learntGain, learntIrradianceGain: learntIrradianceGain)
    }

    /// Entrées de Projections pour un horizon : courbes solaires par ciel au
    /// quart d'heure depuis `now`, profil, calibration, valeurs de la batterie.
    public static func inputs(_ source: ProjectionSource, hours: Int, loadProfile: [Double?],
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
                case .forecast: source.hourlyCloud
                case .clear: constant(0)
                case .overcast: constant(100)
                }
                solar[sky] = SolarForecast.curve(calendar: source.calendar, arrays: source.arrays,
                                                 latitude: source.latitude, longitude: source.longitude,
                                                 from: start, hours: Double(hours), cloudCover: cover,
                                                 correction: correction)
            }
        }
        // Deux modèles, deux calages : un ciel clair ne produit jamais moins que
        // la prévision, même avant que le sien soit appris.
        if let clear = solar[.clear], let forecast = solar[.forecast] {
            solar[.clear] = clear.enumerated().map { index, point in
                .init(date: point.date, watts: max(point.watts, index < forecast.count ? forecast[index].watts : 0))
            }
        }
        let state = source.battery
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
