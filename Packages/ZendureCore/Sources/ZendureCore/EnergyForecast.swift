import Foundation

/// Prévision des autres flux du jour (consommation, batterie, niveau, réseau),
/// en logique pure, à partir de la prévision solaire (`SolarForecast`) et des
/// jours déjà mesurés (`DayCurves`).
///
/// - Consommation : profil type, moyenne par tranche des derniers jours mesurés.
/// - Batterie, niveau, réseau : bilan pas à pas depuis maintenant — le surplus
///   solaire charge la batterie jusqu'au plafond, le déficit est couvert par la
///   batterie (bornée par la limite de sortie et le plancher), le reste vient du
///   réseau.
///
/// Le niveau ne se convertit pas avec la seule capacité nominale des packs :
/// sur une installation réelle (10,56 kWh, soit 105,6 Wh par point), la
/// puissance batterie rapportée par l'appareil donnait ~100 Wh par point en
/// décharge et ~130 en charge (pertes). Les deux coefficients sont donc appris
/// sur les jours mesurés (`calibrate`), la capacité nominale servant de repli.
public enum EnergyForecast {
    /// Énergie par point de niveau de charge, apprise sur les mesures.
    public struct Calibration: Equatable {
        public var whPerPointCharging: Double
        public var whPerPointDischarging: Double

        public init(whPerPointCharging: Double, whPerPointDischarging: Double) {
            self.whPerPointCharging = whPerPointCharging
            self.whPerPointDischarging = whPerPointDischarging
        }

        /// Repli sans historique exploitable : la capacité nominale, sans pertes.
        public init(capacityWh: Double) {
            self.init(whPerPointCharging: capacityWh / 100, whPerPointDischarging: capacityWh / 100)
        }
    }

    /// État et réglages de la batterie au départ de la simulation.
    public struct Battery: Equatable {
        public var level: Double
        public var floor: Double
        public var ceiling: Double
        /// Plafond de sortie AC de l'onduleur, nil s'il n'est pas connu.
        public var outputLimit: Double?
        /// Puissance de charge maximale, nil si elle n'est pas bornée.
        public var chargeLimit: Double?

        public init(level: Double, floor: Double, ceiling: Double, outputLimit: Double?,
                    chargeLimit: Double? = nil) {
            self.level = level
            self.floor = floor
            self.ceiling = ceiling
            self.outputLimit = outputLimit
            self.chargeLimit = chargeLimit
        }
    }

    /// Un pas de la simulation.
    public struct Step: Equatable {
        public var date: Date
        /// Puissance batterie signée, convention des mesures : décharge > 0.
        public var batteryWatts: Double
        public var level: Double
        /// Soutirage réseau de la maison.
        public var gridWatts: Double
        /// Charge de la maison prévue.
        public var homeWatts: Double = 0
        /// Production solaire prévue.
        public var solarWatts: Double = 0
        /// Part du solaire qui alimente directement la maison.
        public var solarToHomeWatts: Double = 0
        /// Surplus solaire qui ne trouve pas de place (batterie pleine ou
        /// plafond atteint) : injecté ou perdu.
        public var surplusWatts: Double = 0
        /// Charge de la batterie depuis le réseau (heures creuses), comprise
        /// dans `batteryWatts` mais pas dans `gridWatts` (soutirage de la maison).
        public var gridToBatteryWatts: Double = 0

        /// Solaire stocké dans la batterie.
        public var solarToBatteryWatts: Double { max(max(-batteryWatts, 0) - gridToBatteryWatts, 0) }
        /// Tout ce qui est pris au réseau : la maison et la charge de la batterie.
        public var gridImportWatts: Double { gridWatts + gridToBatteryWatts }
        /// Batterie qui alimente la maison.
        public var batteryToHomeWatts: Double { max(batteryWatts, 0) }

        public init(date: Date, batteryWatts: Double, level: Double, gridWatts: Double,
                    homeWatts: Double = 0, solarWatts: Double = 0,
                    solarToHomeWatts: Double = 0, surplusWatts: Double = 0,
                    gridToBatteryWatts: Double = 0) {
            self.date = date
            self.batteryWatts = batteryWatts
            self.level = level
            self.gridWatts = gridWatts
            self.homeWatts = homeWatts
            self.solarWatts = solarWatts
            self.solarToHomeWatts = solarToHomeWatts
            self.surplusWatts = surplusWatts
            self.gridToBatteryWatts = gridToBatteryWatts
        }
    }

    /// Charge depuis le réseau pendant les heures creuses (scénario seulement).
    /// Pendant une plage creuse, la batterie charge depuis le réseau à
    /// `watts` (plafond de charge de l'appareil, charge solaire du pas
    /// comprise) jusqu'au niveau visé,
    /// borné par la réserve et le plafond ; elle ne se décharge pas sous ce
    /// niveau, la maison passe alors au réseau. La plage se lit au début du pas.
    public struct GridCharging: Equatable {
        public var tariff: Tariff
        public var targetLevel: Double
        public var watts: Double

        public init(tariff: Tariff, targetLevel: Double, watts: Double) {
            self.tariff = tariff
            self.targetLevel = targetLevel
            self.watts = watts
        }
    }

    /// Un point daté d'une courbe prévue.
    public struct Point: Equatable {
        public var date: Date
        public var value: Double

        public init(date: Date, value: Double) {
            self.date = date
            self.value = value
        }
    }

    /// Profil type par tranche de 5 min : moyenne des tranches mesurées des
    /// jours fournis. Une tranche couverte par moins de `minDays` jours reste
    /// nil — pas de profil inventé à partir d'une seule journée.
    public static func profile(_ series: [DayCurves.Series], minDays: Int = 2) -> [Double?] {
        average(series.filter(\.isValid).map(\.means), minDays: minDays)
    }

    /// Moyenne par tranche de plusieurs jours. Une tranche couverte par moins
    /// de `minDays` jours prend la moyenne de son heure (les tranches de
    /// l'heure vues par assez de jours) : les nuits où le Mac dormait ne
    /// coupent pas la projection. Nil seulement si l'heure entière manque.
    static func average(_ days: [[Double?]], minDays: Int) -> [Double?] {
        let needed = max(minDays, 1)
        let buckets = (0..<DayCurves.bucketCount).map { bucket -> [Double] in
            days.compactMap { $0[bucket] }
        }
        let perHour = 60 / DayCurves.bucketMinutes
        let hourly = (0..<24).map { hour -> Double? in
            let values = buckets[(hour * perHour)..<((hour + 1) * perHour)]
                .filter { $0.count >= needed }
                .map { $0.reduce(0, +) / Double($0.count) }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        return buckets.enumerated().map { bucket, values in
            values.count >= needed ? values.reduce(0, +) / Double(values.count) : hourly[bucket / perHour]
        }
    }

    /// Profil de la charge de la maison. `DayCurves.home` est déjà la
    /// consommation totale, soutirage réseau compris (`EnergyMath.homeTotal`) :
    /// y ajouter `grid` compterait le réseau deux fois.
    ///
    /// Quand le Smart CT ne répond pas, `home` se réduit à la sortie de la
    /// batterie : à sa réserve (`floor`, %), la maison paraît presque éteinte.
    /// Ces tranches sont écartées, sauf si aucun jour n'en a de meilleures.
    public static func loadProfile(_ days: [DayCurves], minDays: Int = 2,
                                   floor: Double = CurrentBattery.assumedFloor) -> [Double?] {
        let valid = days.filter(\.isValid)
        let all = average(valid.map(\.home.means), minDays: minDays)
        let trusted = average(valid.map { $0.trustedHomeMeans(floor: floor) }, minDays: minDays)
        return zip(trusted, all).map { $0 ?? $1 }
    }

    /// Moyenne du profil sur `[start, start + minutes)`, lue à l'heure murale
    /// de `start` — comme `DayCurves.ingest` range les mesures : les jours de
    /// changement d'heure, 18:00 lit bien la tranche de 18:00. Nil sans aucune
    /// tranche connue.
    public static func value(of profile: [Double?], at start: Date, calendar: Calendar = .current,
                             minutes: Int = 15) -> Double? {
        let time = calendar.dateComponents([.hour, .minute], from: start)
        guard let hour = time.hour, let minute = time.minute else { return nil }
        let first = (hour * 60 + minute) / DayCurves.bucketMinutes
        let count = max(1, minutes / DayCurves.bucketMinutes)
        guard first >= 0, first < profile.count else { return nil }
        let values = profile[first..<min(first + count, profile.count)].compactMap { $0 }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// Coefficients Wh par point de niveau, appris sur les tranches où la
    /// batterie charge (ou décharge) franchement et dont le niveau suivant est
    /// connu. Nil quand l'historique couvre moins de `minPoints` points dans
    /// un sens ou dans l'autre.
    public static func calibrate(_ days: [DayCurves], thresholdWatts: Double = 50,
                                 minPoints: Double = 10) -> Calibration? {
        var chargeWh = 0.0, chargePoints = 0.0, dischargeWh = 0.0, dischargePoints = 0.0
        let hours = Double(DayCurves.bucketMinutes) / 60
        for day in days where day.isValid {
            let levels = day.soc.means
            let power = day.battery.means
            for bucket in 0..<(DayCurves.bucketCount - 1) {
                guard let now = levels[bucket], let next = levels[bucket + 1],
                      let watts = power[bucket] else { continue }
                let delta = next - now
                if watts > thresholdWatts {
                    dischargeWh += watts * hours
                    dischargePoints -= delta
                } else if watts < -thresholdWatts, now < 99 {
                    // Au plafond, la charge (équilibrage) n'ajoute plus de points.
                    chargeWh += -watts * hours
                    chargePoints += delta
                }
            }
        }
        guard chargePoints >= minPoints, dischargePoints >= minPoints,
              chargeWh > 0, dischargeWh > 0 else { return nil }
        return Calibration(whPerPointCharging: chargeWh / chargePoints,
                           whPerPointDischarging: dischargeWh / dischargePoints)
    }

    /// Bilan pas à pas aux dates de `solar` (prévision au quart d'heure),
    /// avec la charge de la maison prévue par `load` (W). La simulation
    /// s'arrête au premier pas sans charge connue. `gridCharging` ajoute la
    /// charge depuis le réseau en heures creuses (nil = jamais).
    public static func simulate(battery: Battery, calibration: Calibration,
                                solar: [SolarForecast.Point],
                                load: (Date) -> Double?,
                                gridCharging: GridCharging? = nil,
                                calendar: Calendar = .current) -> [Step] {
        guard solar.count > 1,
              calibration.whPerPointCharging > 0, calibration.whPerPointDischarging > 0 else { return [] }
        let stepHours = solar[1].date.timeIntervalSince(solar[0].date) / 3600
        guard stepHours > 0 else { return [] }
        var level = min(max(battery.level, 0), 100)
        var steps: [Step] = []
        for point in solar {
            guard let home = load(point.date) else { break }
            // Une limite nulle est celle d'un mode piloté (Smart CT) lue à un
            // instant : elle ne vaut pas pour tout l'horizon.
            let limit = battery.outputLimit.flatMap { $0 > 0 ? $0 : nil } ?? .infinity
            let output = min(home, limit)
            let sun = max(point.watts, 0)
            var batteryWatts = 0.0
            var delivered: Double
            var fromSun: Double
            var surplus = 0.0
            // Niveau visé pendant une plage creuse : la batterie y charge
            // depuis le réseau et ne descend pas en dessous.
            var hold: Double?
            if let gridCharging, gridCharging.watts > 0,
               gridCharging.tariff.isOffPeak(at: point.date, calendar: calendar) {
                hold = min(max(gridCharging.targetLevel, battery.floor), battery.ceiling)
            }
            var fromGrid = 0.0
            var solarCharge = 0.0
            if sun >= output {
                // Surplus : charge jusqu'au plafond, le reste n'est pas stocké.
                let room = max(battery.ceiling - level, 0) * calibration.whPerPointCharging / stepHours
                let charge = min(sun - output, room, battery.chargeLimit ?? .infinity)
                batteryWatts = -charge
                solarCharge = charge
                level += charge * stepHours / calibration.whPerPointCharging
                delivered = output
                fromSun = output
                surplus = sun - output - charge
            } else {
                let available = max(level - max(battery.floor, hold ?? battery.floor), 0)
                    * calibration.whPerPointDischarging / stepHours
                let discharge = min(output - sun, available)
                batteryWatts = discharge
                level -= discharge * stepHours / calibration.whPerPointDischarging
                delivered = sun + discharge
                fromSun = sun
            }
            if let hold, let gridCharging, level < hold {
                let room = (hold - level) * calibration.whPerPointCharging / stepHours
                // Le plafond de charge vaut pour la charge totale : le soleil
                // qui charge déjà en prend sa part.
                fromGrid = min(max(gridCharging.watts - solarCharge, 0), room)
                batteryWatts -= fromGrid
                level += fromGrid * stepHours / calibration.whPerPointCharging
            }
            steps.append(Step(date: point.date, batteryWatts: batteryWatts,
                              level: level, gridWatts: max(home - delivered, 0),
                              homeWatts: home, solarWatts: sun,
                              solarToHomeWatts: fromSun, surplusWatts: max(surplus, 0),
                              gridToBatteryWatts: fromGrid))
        }
        return steps
    }
}

// MARK: - Repères de stockage

extension EnergyForecast {
    /// Ce que la simulation dit du stockage, en dates et en durées : le lien
    /// entre ce qui est produit ou consommé et ce qui est stocké.
    public struct Storage: Equatable {
        /// Fin de l'autonomie : la batterie atteint son plancher, la maison
        /// passe au réseau. Nil si elle tient sur tout l'horizon.
        public var reserveReachedAt: Date?
        /// La batterie est déjà à son plancher au départ.
        public var startsAtReserve: Bool
        /// Heure où la batterie atteint son plafond de charge. Nil si aucune
        /// recharge complète n'est prévue sur l'horizon.
        public var fullAt: Date?
        /// La batterie est déjà à son plafond au départ.
        public var startsFull: Bool
        /// Énergie utilisable au-dessus du plancher, maintenant.
        public var usableWh: Double
        /// Durée que cette énergie couvre à la consommation type, sans soleil.
        /// Nil si la consommation n'est pas connue assez loin.
        public var usableDuration: TimeInterval?
        /// Énergie prise au réseau sur l'horizon.
        public var gridWh: Double
        /// Plages de soutirage réseau prévues.
        public var gridSpans: [DateInterval]
        /// Fin de la période réellement simulée (la simulation s'arrête là où
        /// la production ou la consommation prévue manque) : les « pas
        /// atteint » ne valent que jusque-là.
        public var simulatedUntil: Date
    }

    /// Repères tirés des pas `steps` de `simulate`, de durée `stepMinutes`.
    /// Une date de pas marque son début : le niveau d'un pas est celui de sa
    /// fin, les franchissements sont donc datés de la fin du pas.
    public static func storage(steps: [Step], battery: Battery, calibration: Calibration,
                               start: Date, stepMinutes: Int = 15,
                               load: (Date) -> Double?, gridThresholdWatts: Double = 20,
                               maxDurationHours: Double = 72) -> Storage {
        let step = TimeInterval(stepMinutes * 60)
        let tolerance = 0.1
        let startsAtReserve = battery.level <= battery.floor + tolerance
        let startsFull = battery.level >= battery.ceiling - tolerance

        let reserveAt = startsAtReserve ? nil : steps.first { $0.level <= battery.floor + tolerance }
            .map { $0.date.addingTimeInterval(step) }
        let fullAt = startsFull ? nil : steps.first { $0.level >= battery.ceiling - tolerance }
            .map { $0.date.addingTimeInterval(step) }

        var gridWh = 0.0
        var spans: [DateInterval] = []
        for item in steps where item.gridWatts > gridThresholdWatts {
            gridWh += item.gridWatts * step / 3600
            let end = item.date.addingTimeInterval(step)
            if let last = spans.last, last.end >= item.date {
                spans[spans.count - 1] = DateInterval(start: last.start, end: end)
            } else {
                spans.append(DateInterval(start: item.date, end: end))
            }
        }

        // Énergie utilisable, dépensée à la consommation type sans soleil.
        let usableWh = max(battery.level - battery.floor, 0) * calibration.whPerPointDischarging
        var remaining = usableWh
        var elapsed: TimeInterval = 0
        var duration: TimeInterval?
        if remaining <= 0 { duration = 0 }
        while duration == nil, elapsed < maxDurationHours * 3600 {
            guard let watts = load(start.addingTimeInterval(elapsed)) else { break }
            let need = max(watts, 0) * step / 3600
            if need >= remaining {
                duration = elapsed + (need > 0 ? remaining / need * step : 0)
            } else {
                remaining -= need
                elapsed += step
            }
        }

        return Storage(reserveReachedAt: reserveAt, startsAtReserve: startsAtReserve,
                       fullAt: fullAt, startsFull: startsFull, usableWh: usableWh,
                       usableDuration: duration, gridWh: gridWh, gridSpans: spans,
                       simulatedUntil: steps.last.map { $0.date.addingTimeInterval(step) } ?? start)
    }
}

// MARK: - Scénarios et bilan

extension EnergyForecast {
    /// Un appareil ajouté au scénario : une charge constante sur une plage.
    public struct ExtraLoad: Equatable {
        public var watts: Double
        public var start: Date
        public var duration: TimeInterval

        public init(watts: Double, start: Date, duration: TimeInterval) {
            self.watts = watts
            self.start = start
            self.duration = duration
        }

        func watts(at date: Date) -> Double {
            date >= start && date < start.addingTimeInterval(duration) ? watts : 0
        }
    }

    /// Ce que dit le profil de consommation type d'une journée : le talon
    /// (ce que la maison consomme en continu) et l'énergie au-dessus.
    public struct LoadShape: Equatable {
        /// Talon : 10e centile des tranches du profil (W). Le minimum seul
        /// serait tiré par une tranche isolée.
        public var baseloadWatts: Double
        /// Énergie d'une journée au-dessus du talon (Wh).
        public var variableWh: Double

        /// Consommation d'une journée (Wh).
        public var dailyWh: Double { baseloadWatts * 24 + variableWh }

        public init(baseloadWatts: Double, variableWh: Double) {
            self.baseloadWatts = baseloadWatts
            self.variableWh = variableWh
        }
    }

    /// Talon et énergie variable du profil, nil sans aucune tranche connue.
    /// Les tranches inconnues comptent pour la moyenne des connues.
    public static func loadShape(_ profile: [Double?]) -> LoadShape? {
        let known = profile.compactMap { $0 }.map { max($0, 0) }
        guard !known.isEmpty else { return nil }
        let sorted = known.sorted()
        let baseload = sorted[Int((Double(sorted.count - 1) * 0.1).rounded(.down))]
        let hours = Double(DayCurves.bucketMinutes) / 60
        let above = known.reduce(0) { $0 + max($1 - baseload, 0) * hours }
        // Ramené à 24 h si des tranches manquent.
        let variable = above * Double(DayCurves.bucketCount) / Double(known.count)
        return LoadShape(baseloadWatts: baseload, variableWh: variable)
    }

    /// Hypothèses d'un scénario, appliquées à la prévision de référence.
    /// Simulation seulement : rien n'est envoyé à l'appareil.
    public struct Scenario: Equatable {
        /// Facteur appliqué à la production solaire prévue (1 = prévision).
        public var solarFactor: Double
        /// Consommation visée sur une journée (Wh), nil = celle mesurée.
        public var targetDailyWh: Double?
        /// Talon visé (W), nil = celui mesuré.
        public var baseloadWatts: Double?
        public var extraLoads: [ExtraLoad]
        /// Charge depuis le réseau en heures creuses, nil = aucune.
        public var gridCharging: GridCharging?

        public init(solarFactor: Double = 1, targetDailyWh: Double? = nil, baseloadWatts: Double? = nil,
                    extraLoads: [ExtraLoad] = [], gridCharging: GridCharging? = nil) {
            self.solarFactor = solarFactor
            self.targetDailyWh = targetDailyWh
            self.baseloadWatts = baseloadWatts
            self.extraLoads = extraLoads
            self.gridCharging = gridCharging
        }

        public func solar(_ curve: [SolarForecast.Point]) -> [SolarForecast.Point] {
            solarFactor == 1 ? curve : curve.map { .init(date: $0.date, watts: $0.watts * max(solarFactor, 0)) }
        }

        /// Facteur appliqué à la part au-dessus du talon pour atteindre la
        /// cible : 0 quand la cible ne dépasse pas le talon sur 24 h.
        public func variableFactor(_ shape: LoadShape) -> Double {
            let baseload = max(baseloadWatts ?? shape.baseloadWatts, 0)
            let target = max(targetDailyWh ?? shape.dailyWh, 0)
            guard shape.variableWh > 0 else { return 0 }
            return max(target - baseload * 24, 0) / shape.variableWh
        }

        /// Charge de la maison du scénario : le talon visé, plus la part du
        /// profil au-dessus du talon mesuré, mise à l'échelle pour atteindre
        /// la cible — la forme des journées est conservée. Puis les appareils
        /// ajoutés. Là où la consommation type est inconnue, elle reste
        /// inconnue : la simulation s'y arrête, comme la référence.
        public func load(_ base: @escaping (Date) -> Double?, shape: LoadShape?) -> (Date) -> Double? {
            let extras = extraLoads
            let transform: (Double) -> Double
            if let shape, targetDailyWh != nil || baseloadWatts != nil {
                let baseload = max(baseloadWatts ?? shape.baseloadWatts, 0)
                let factor = variableFactor(shape)
                transform = { baseload + max($0 - shape.baseloadWatts, 0) * factor }
            } else {
                transform = { $0 }
            }
            return { date in
                base(date).map { transform($0) + extras.reduce(0) { $0 + $1.watts(at: date) } }
            }
        }
    }

    /// Énergies (Wh) d'une simulation, par origine et par usage.
    public struct Balance: Equatable {
        public var solarWh: Double
        public var homeWh: Double
        public var solarToHomeWh: Double
        public var solarToBatteryWh: Double
        public var batteryToHomeWh: Double
        /// Soutirage réseau de la maison.
        public var gridWh: Double
        public var surplusWh: Double
        /// Charge de la batterie depuis le réseau (heures creuses).
        public var gridToBatteryWh: Double = 0

        /// Tout ce qui est pris au réseau : maison et charge de la batterie.
        public var gridImportWh: Double { gridWh + gridToBatteryWh }

        /// Part de la consommation couverte sans le réseau. L'énergie chargée
        /// depuis le réseau compte comme réseau, même restituée plus tard.
        public var selfSufficiency: Double? {
            EnergyMath.selfSufficiency(homeWh: homeWh, gridWh: gridImportWh)
        }

        /// Part de la production solaire utilisée sur place (maison ou batterie).
        public var selfConsumption: Double? {
            solarWh > 0 ? min(max((solarToHomeWh + solarToBatteryWh) / solarWh, 0), 1) : nil
        }
    }

    public static func balance(_ steps: [Step], stepMinutes: Int = 15) -> Balance {
        let hours = Double(stepMinutes) / 60
        func sum(_ value: (Step) -> Double) -> Double { steps.reduce(0) { $0 + value($1) * hours } }
        return Balance(solarWh: sum(\.solarWatts), homeWh: sum(\.homeWatts),
                       solarToHomeWh: sum(\.solarToHomeWatts), solarToBatteryWh: sum(\.solarToBatteryWatts),
                       batteryToHomeWh: sum(\.batteryToHomeWatts), gridWh: sum(\.gridWatts),
                       surplusWh: sum(\.surplusWatts), gridToBatteryWh: sum(\.gridToBatteryWatts))
    }
}
