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

        public init(level: Double, floor: Double, ceiling: Double, outputLimit: Double?) {
            self.level = level
            self.floor = floor
            self.ceiling = ceiling
            self.outputLimit = outputLimit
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

    /// Profil de la charge de la maison : sortie du SolarFlow plus soutirage
    /// réseau (zéro pour une tranche sans mesure du Smart CT).
    ///
    /// Biais connu : `grid` est le soutirage (borné à zéro) et `home` la sortie
    /// du SolarFlow, injection comprise — quand la batterie est pleine et que
    /// le surplus part au réseau, la charge est surestimée.
    public static func loadProfile(_ days: [DayCurves], minDays: Int = 2) -> [Double?] {
        average(days.filter(\.isValid).map { day in
            zip(day.home.means, day.grid.means).map { home, grid in home.map { $0 + (grid ?? 0) } }
        }, minDays: minDays)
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
    /// s'arrête au premier pas sans charge connue.
    public static func simulate(battery: Battery, calibration: Calibration,
                                solar: [SolarForecast.Point],
                                load: (Date) -> Double?) -> [Step] {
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
            if sun >= output {
                // Surplus : charge jusqu'au plafond, le reste n'est pas stocké.
                let room = max(battery.ceiling - level, 0) * calibration.whPerPointCharging / stepHours
                let charge = min(sun - output, room)
                batteryWatts = -charge
                level += charge * stepHours / calibration.whPerPointCharging
                delivered = output
            } else {
                let available = max(level - battery.floor, 0) * calibration.whPerPointDischarging / stepHours
                let discharge = min(output - sun, available)
                batteryWatts = discharge
                level -= discharge * stepHours / calibration.whPerPointDischarging
                delivered = sun + discharge
            }
            steps.append(Step(date: point.date, batteryWatts: batteryWatts,
                              level: level, gridWatts: max(home - delivered, 0)))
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
