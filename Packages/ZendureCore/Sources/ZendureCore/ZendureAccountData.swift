import Foundation

/// Lecture des données du compte Zendure : état en direct, puissances par
/// minute et totaux par jour, traduits dans les types que les écrans utilisent
/// déjà avec le collecteur (`CollectorNow`, `DayCurves`, `DayTotals`).
///
/// Le compte ne connaît pas le Smart CT : « home » est ici ce que la batterie et
/// le solaire **fournissent** à la maison, pas sa consommation totale, et le
/// réseau n'est jamais renseigné.
extension ZendureAppAPI {
    /// Grandeur dont la courbe peut être écartée.
    public enum Quantity: String, Codable, CaseIterable, Sendable {
        case solar, supplied, battery
    }

    /// Numéros des séries par minute de `energy`, identifiés par leur somme.
    private enum SeriesID {
        static let solarInputs = ["1", "5", "14"]
        static let discharge = "2"
        static let supplied = "3"
        static let charge = "4"
    }

    // MARK: - Requêtes

    public static func detailRequest(session: Session, device: AppDevice) -> URLRequest {
        request(session: session, path: "device/solarFlow/detail", body: ["deviceId": deviceValue(device)])
    }

    /// Niveau de batterie d'un jour, minute par minute.
    public static func levelRequest(session: Session, device: AppDevice, date: String,
                                    zone: String = TimeZone.current.identifier) -> URLRequest {
        rangeRequest(session: session, device: device, endpoint: "electric", from: date, to: date, type: 0, zone: zone)
    }

    /// Un total par jour sur la plage.
    public static func dailyTotalsRequest(session: Session, device: AppDevice, from: String, to: String,
                                          zone: String = TimeZone.current.identifier) -> URLRequest {
        rangeRequest(session: session, device: device, endpoint: "energy", from: from, to: to, type: 1, zone: zone)
    }

    /// Niveau moyen de chaque jour de la plage : 0 quand rien n'a été mesuré.
    public static func dailyLevelsRequest(session: Session, device: AppDevice, from: String, to: String,
                                          zone: String = TimeZone.current.identifier) -> URLRequest {
        rangeRequest(session: session, device: device, endpoint: "electric", from: from, to: to, type: 1, zone: zone)
    }

    private static func rangeRequest(session: Session, device: AppDevice, endpoint: String, from: String,
                                     to: String, type: Int, zone: String) -> URLRequest {
        request(session: session, path: "tdengine/device/solarFlow/\(endpoint)", body: [
            "aceId": "", "deviceId": deviceValue(device), "beginDate": from, "endDate": to, "zone": zone, "type": type,
        ])
    }

    // MARK: - État en direct

    /// Dernier état d'un appareil connu de Zendure, avec l'heure de sa mesure.
    public struct LiveState: Equatable, Sendable {
        public var device: CollectorNow.Device
        public var updatedAt: Date

        public init(device: CollectorNow.Device, updatedAt: Date) {
            self.device = device
            self.updatedAt = updatedAt
        }
    }

    /// Nil pour un appareil sans batterie (Smart CT). Une puissance absente est
    /// une réponse incomprise, pas 0 W ; seule la charge secteur peut manquer
    /// (modèles sans entrée AC).
    public static func parseDetail(_ data: Data) throws -> LiveState? {
        guard let fields = try rootObject(data)["data"] as? [String: Any] else { throw APIError.missingDetail }
        let listed = (fields["packDataList"] as? [Any] ?? []).count
        var packCount = min(max(listed, Int(number(fields["packNum"]) ?? 0)), 64)
        // Un niveau sans pack annoncé reste une batterie.
        if packCount == 0, let level = number(fields["electricLevel"]), level > 0 { packCount = 1 }
        guard packCount > 0 else { return nil }
        guard let level = number(fields["electricLevel"]),
              let solar = number(fields["solarInputPower"]), let supplied = number(fields["outputHomePower"]),
              let discharge = number(fields["packInputPower"]), let charge = number(fields["outputPackPower"]),
              let stamp = fields["updateTime"] as? String, let updatedAt = date(fromTimestamp: stamp) else {
            throw APIError.missingDetail
        }
        // Le type des packs suit ici une autre codification : capacité inconnue.
        // `outputLimit` est la consigne du moment, pas la limite réglée.
        return LiveState(device: .init(
            solar: solar, outputHome: supplied, gridIn: number(fields["gridInputPower"]) ?? 0,
            packIn: discharge, packOut: charge, soc: level, packs: packCount,
            socMin: number(fields["minSoc"]).map { $0 / 10 }, socMax: number(fields["socSet"]).map { $0 / 10 },
            packTypes: Array(repeating: nil, count: packCount)), updatedAt: updatedAt)
    }

    private static func date(fromTimestamp text: String) -> Date? {
        (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    /// État de l'installation.
    public struct LiveInstallation: Equatable, Sendable {
        public var now: CollectorNow
        /// Batteries laissées de côté : leur dernière mesure est trop ancienne
        /// pour être additionnée aux autres.
        public var silentDevices: Int
    }

    /// Retard au-delà duquel une batterie est laissée de côté (s).
    private static let silenceAfter: TimeInterval = 600

    /// Mêmes règles que le collecteur : puissances additionnées, niveau pondéré
    /// par le nombre de packs. L'âge est celui de la plus ancienne mesure retenue.
    /// Nil sans batterie.
    public static func combinedNow(_ states: [LiveState], now: Date) -> LiveInstallation? {
        // Une horloge en avance ne doit pas faire passer les autres pour muettes.
        let stamps = states.map(\.updatedAt)
        guard let newest = stamps.filter({ $0 <= now.addingTimeInterval(120) }).max() ?? stamps.max() else { return nil }
        let kept = states.filter { abs(newest.timeIntervalSince($0.updatedAt)) <= silenceAfter }
        let oldest = kept.map(\.updatedAt).min() ?? newest
        let devices = kept.map(\.device)
        func sum(_ value: (CollectorNow.Device) -> Double) -> Double { devices.reduce(0) { $0 + value($1) } }
        let supplied = sum(\.outputHome)
        // Une heure à venir trahit une horloge fausse : pas une mesure fraîche.
        let age = Int(abs(now.timeIntervalSince(oldest)))
        return LiveInstallation(now: CollectorNow(
            ts: Int(oldest.timeIntervalSince1970), age: age,
            solar: sum(\.solar), home: supplied, battery: sum(\.packIn) - sum(\.packOut),
            soc: weightedLevel(devices.map { ($0.soc, $0.packs) }), gridToHome: nil, ct: nil,
            outputHome: supplied, gridIn: sum(\.gridIn), packs: devices.reduce(0) { $0 + $1.packs },
            devices: devices, lastError: nil), silentDevices: states.count - kept.count)
    }

    private static func weightedLevel(_ levels: [(level: Double?, packs: Int)]) -> Double? {
        var total = 0.0
        var weights = 0.0
        for case let (level?, packs) in levels {
            total += level * Double(max(packs, 1))
            weights += Double(max(packs, 1))
        }
        return weights > 0 ? total / weights : nil
    }

    // MARK: - Un jour, minute par minute

    static let minutesPerDay = 24 * 60

    /// Un jour d'un appareil : totaux de Zendure (Wh) et puissances par minute
    /// de l'horloge (W, niveau en %), nil quand rien n'a été mesuré.
    public struct DeviceDay: Equatable, Sendable {
        public var solarWh = 0.0
        public var suppliedWh = 0.0
        public var chargedWh = 0.0
        public var dischargedWh = 0.0
        public var solar = [Double?](repeating: nil, count: minutesPerDay)
        public var supplied = [Double?](repeating: nil, count: minutesPerDay)
        /// Décharge > 0, charge < 0.
        public var battery = [Double?](repeating: nil, count: minutesPerDay)
        public var level = [Double?](repeating: nil, count: minutesPerDay)
        /// Grandeurs dont les minutes ne retrouvent pas le total de Zendure : un
        /// modèle dont les séries ont un autre sens. Leur courbe n'est pas montrée.
        public var mismatched: Set<Quantity> = []

        /// Un niveau à 0 toute la journée est une absence de mesure.
        public var isMeasured: Bool { level.contains { $0 != nil } }
    }

    /// Totaux que Zendure donne toujours, même à zéro. Absents, la réponse n'est
    /// pas comprise.
    private struct Totals {
        var solar, supplied, charged, discharged: Double

        init(_ payload: [String: Any]) throws {
            let fields = ZendureAppAPI.energyFields(payload)
            guard let solar = fields["solar"], let supplied = fields["home"],
                  let charged = fields["batteryOutput"], let discharged = fields["batteryInput"] else {
                throw APIError.missingEnergy
            }
            (self.solar, self.supplied, self.charged, self.discharged) = (solar, supplied, charged, discharged)
        }

        /// Grandeurs dont les séries sont absentes, ou ne retrouvent pas le total.
        func mismatched(solar: Double?, supplied: Double?, charged: Double?, discharged: Double?) -> Set<Quantity> {
            func matches(_ sum: Double?, _ total: Double) -> Bool {
                guard let sum else { return false }
                return abs(sum - total) <= max(20, abs(total) * 0.05)
            }
            var result: Set<Quantity> = []
            if !matches(solar, self.solar) { result.insert(.solar) }
            if !matches(supplied, self.supplied) { result.insert(.supplied) }
            if !matches(charged, self.charged) || !matches(discharged, self.discharged) { result.insert(.battery) }
            return result
        }
    }

    /// Somme des séries présentes, nil si aucune ne l'est.
    private static func sum(_ values: [Double?]) -> Double? {
        let present = values.compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(0, +)
    }

    /// `energy` : réponse avec les minutes ; `level` : réponse de `levelRequest`.
    /// Une minute sans niveau de batterie n'est pas mesurée : son 0 W est un trou.
    /// Près d'un mégaoctet à lire : à appeler hors du fil principal.
    public static func parseDay(_ date: String, energy: Data, level: Data) throws -> DeviceDay {
        let payload = try energyPayload(energy)
        let totals = try Totals(payload)
        let series = payload["data"] as? [String: Any] ?? [:]
        func minutes(_ id: String) -> Minutes? { Minutes(series[id], day: date) }

        var day = DeviceDay()
        day.solarWh = totals.solar
        day.suppliedWh = totals.supplied
        day.chargedWh = totals.charged
        day.dischargedWh = totals.discharged
        if let levels = Minutes(try energyPayload(level)["energyVos"], day: date, zeroIsMissing: true) {
            day.level = levels.means
        }

        let inputs = SeriesID.solarInputs.map(minutes)
        let supplied = minutes(SeriesID.supplied)
        let charge = minutes(SeriesID.charge)
        let discharge = minutes(SeriesID.discharge)
        day.mismatched = totals.mismatched(solar: sum(inputs.map { $0?.wattHours }), supplied: supplied?.wattHours,
                                           charged: charge?.wattHours, discharged: discharge?.wattHours)
        for minute in 0..<minutesPerDay where day.level[minute] != nil {
            day.solar[minute] = sum(inputs.map { $0?[minute] })
            day.supplied[minute] = supplied?[minute]
            if let out = discharge?[minute], let into = charge?[minute] { day.battery[minute] = out - into }
        }
        return day
    }

    /// Une série par minute, rangée par minute de l'horloge ; l'heure répétée en
    /// automne est moyennée, mais compte en entier dans l'énergie. Nil si la série
    /// est absente ; une série inutilisée (un seul élément sans date) vaut 0.
    private struct Minutes {
        var means = [Double?](repeating: nil, count: ZendureAppAPI.minutesPerDay)
        var wattHours = 0.0
        /// Zendure abrège une grandeur nulle toute la journée.
        private var isUnused = false

        subscript(minute: Int) -> Double? { isUnused ? 0 : means[minute] }

        init?(_ raw: Any?, day: String, zeroIsMissing: Bool = false) {
            guard let entries = raw as? [Any], !entries.isEmpty else { return nil }
            isUnused = entries.count == 1 && (entries[0] as? [String: Any]).map { ($0["dateTime"] as? String ?? "").isEmpty } == true
            var counts = [Double](repeating: 0, count: ZendureAppAPI.minutesPerDay)
            for case let entry as [String: Any] in entries {
                guard let stamp = entry["dateTime"] as? String, let value = ZendureAppAPI.number(entry["data"]),
                      let minute = Self.minute(of: stamp, day: day), !(zeroIsMissing && value <= 0) else { continue }
                wattHours += value / 60
                counts[minute] += 1
                let mean = means[minute] ?? 0
                means[minute] = mean + (value - mean) / counts[minute]
            }
        }

        /// « 2026-12-24 07:53 » → 473, nil pour un autre jour ou une autre forme.
        private static func minute(of stamp: String, day: String) -> Int? {
            guard stamp.utf8.count == 16, stamp.hasPrefix(day + " ") else { return nil }
            let parts = stamp.suffix(5).split(separator: ":")
            guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
                  (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
            return hour * 60 + minute
        }
    }

    /// Un jour de l'installation.
    public struct InstallationDay: Equatable {
        public var curves: DayCurves
        /// Totaux et temps mesuré, justes même quand une courbe est masquée.
        public var totals: DayTotals
        /// Courbes contredites par leur total : seul le total se montre.
        public var hidden: Set<Quantity>
        /// Batteries sans aucune mesure ce jour-là, absentes des totaux.
        public var silentDevices: Int
    }

    /// Une minute compte quand toutes les batteries mesurées ce jour-là l'ont
    /// mesurée, pour ne jamais montrer une somme partielle. `packs` pondère le
    /// niveau. Nil si aucune batterie n'a mesuré.
    public static func combinedDay(_ date: String, batteries: [(day: DeviceDay, packs: Int)]) -> InstallationDay? {
        let measured = batteries.filter(\.day.isMeasured)
        guard !measured.isEmpty else { return nil }
        let hidden = measured.reduce(into: Set<Quantity>()) { $0.formUnion($1.day.mismatched) }
        func sum(_ quantity: Quantity, _ values: KeyPath<DeviceDay, [Double?]>) -> [Double?] {
            guard !hidden.contains(quantity) else { return [] }
            var result = [Double?](repeating: 0, count: minutesPerDay)
            for battery in measured {
                let minutes = battery.day[keyPath: values]
                for minute in 0..<minutesPerDay {
                    result[minute] = result[minute].flatMap { total in minutes[minute].map { total + $0 } }
                }
            }
            return result
        }
        let level = (0..<minutesPerDay).map { minute -> Double? in
            guard measured.allSatisfy({ $0.day.level[minute] != nil }) else { return nil }
            return weightedLevel(measured.map { ($0.day.level[minute], $0.packs) })
        }
        func total(_ value: (DeviceDay) -> Double) -> Double { measured.reduce(0) { $0 + value($1.day) } }
        let curves = DayCurves(day: date, solar: sum(.solar, \.solar), home: sum(.supplied, \.supplied),
                               battery: sum(.battery, \.battery), soc: level,
                               solarWh: total(\.solarWh), homeWh: total(\.suppliedWh),
                               chargedWh: total(\.chargedWh), dischargedWh: total(\.dischargedWh))
        var totals = DayTotals(curves: curves)
        totals.homeSlots = curves.soc.count.filter { $0 > 0 }.count
        return InstallationDay(curves: curves, totals: totals, hidden: hidden, silentDevices: batteries.count - measured.count)
    }

    // MARK: - Totaux par jour

    public struct DailyTotals: Codable, Equatable, Sendable {
        /// Du plus ancien au plus récent, jours mesurés seulement.
        public var days: [DayTotals]
        /// Grandeurs dont les jours ne retrouvent pas le total de la plage.
        public var hidden: Set<Quantity>
        /// Jours où une batterie déjà en service n'a rien mesuré : la somme est
        /// celle des autres.
        public var incompleteDays: Set<String>

        public init(days: [DayTotals], hidden: Set<Quantity>, incompleteDays: Set<String> = []) {
            self.days = days
            self.hidden = hidden
            self.incompleteDays = incompleteDays
        }
    }

    /// Totaux des jours mesurés d'une batterie. Zendure ne dit pas combien de
    /// temps un jour a été mesuré : il compte comme entier, aujourd'hui jusqu'à `now`.
    public static func parseDailyTotals(energy: Data, levels: Data, now: Date) throws -> DailyTotals {
        let payload = try energyPayload(energy)
        let totals = try Totals(payload)
        let series = payload["data"] as? [String: Any] ?? [:]
        func values(_ raw: Any?) -> [String: Double]? {
            guard let entries = raw as? [Any], !entries.isEmpty else { return nil }
            var result: [String: Double] = [:]
            for case let entry as [String: Any] in entries {
                guard let day = entry["dateTime"] as? String, day.utf8.count == 10, let value = number(entry["data"]) else { continue }
                result[day] = value
            }
            return result
        }
        func total(_ values: [String: Double]?) -> Double? { values.map { $0.values.reduce(0, +) } }
        let inputs = SeriesID.solarInputs.map { values(series[$0]) }
        let supplied = values(series[SeriesID.supplied])
        let charge = values(series[SeriesID.charge])
        let discharge = values(series[SeriesID.discharge])
        let hidden = totals.mismatched(solar: sum(inputs.map(total)), supplied: total(supplied),
                                       charged: total(charge), discharged: total(discharge))
        let levels = values(try energyPayload(levels)["energyVos"]) ?? [:]
        let days = levels.filter { $0.value > 0 }.keys.sorted().map { day in
            DayTotals(day: day, solarWh: inputs.reduce(0) { $0 + ($1?[day] ?? 0) },
                      homeWh: supplied?[day] ?? 0, chargedWh: charge?[day] ?? 0,
                      dischargedWh: discharge?[day] ?? 0, gridToHomeWh: 0,
                      homeSlots: PeriodCalendar.expectedSlots(day, now: now), gridSamples: 0)
        }
        return DailyTotals(days: days, hidden: days.isEmpty ? [] : hidden)
    }

    /// Totaux de l'installation : les batteries additionnées, jour par jour.
    public static func combinedTotals(_ batteries: [DailyTotals]) -> DailyTotals {
        var result: [String: DayTotals] = [:]
        for totals in batteries.flatMap(\.days) {
            guard var sum = result[totals.day] else {
                result[totals.day] = totals
                continue
            }
            sum.solarWh += totals.solarWh
            sum.homeWh += totals.homeWh
            sum.chargedWh += totals.chargedWh
            sum.dischargedWh += totals.dischargedWh
            result[totals.day] = sum
        }
        // Avant son premier jour mesuré, une batterie n'était peut-être pas installée.
        let incomplete = batteries.reduce(into: Set<String>()) { incomplete, battery in
            guard let first = battery.days.map(\.day).min() else { return }
            let measured = Set(battery.days.map(\.day))
            incomplete.formUnion(result.keys.filter { $0 > first && !measured.contains($0) })
        }
        return DailyTotals(days: result.values.sorted { $0.day < $1.day },
                           hidden: batteries.reduce(into: []) { $0.formUnion($1.hidden) }, incompleteDays: incomplete)
    }
}
