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
    public enum Quantity: CaseIterable, Sendable {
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

    /// Nil pour un appareil sans batterie (Smart CT) : ni pack, ni niveau.
    public static func parseDetail(_ data: Data) throws -> LiveState? {
        guard let fields = try rootObject(data)["data"] as? [String: Any] else { throw APIError.missingDetail }
        let packs = fields["packDataList"] as? [Any] ?? []
        let packCount = max(packs.count, Int(number(fields["packNum"]) ?? 0))
        guard packCount > 0, let level = number(fields["electricLevel"]) else { return nil }
        guard let stamp = fields["updateTime"] as? String, let updatedAt = date(fromTimestamp: stamp) else {
            throw APIError.missingDetail
        }
        func watts(_ key: String) -> Double { number(fields[key]) ?? 0 }
        // Le type des packs suit ici une autre codification : capacité inconnue.
        // `outputLimit` est la consigne du moment, pas la limite réglée.
        return LiveState(device: .init(
            solar: watts("solarInputPower"), outputHome: watts("outputHomePower"), gridIn: watts("gridInputPower"),
            packIn: watts("packInputPower"), packOut: watts("outputPackPower"), soc: level, packs: packCount,
            socMin: number(fields["minSoc"]).map { $0 / 10 }, socMax: number(fields["socSet"]).map { $0 / 10 },
            packTypes: Array(repeating: nil, count: packCount)), updatedAt: updatedAt)
    }

    private static func date(fromTimestamp text: String) -> Date? {
        (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    /// État de l'installation, avec les règles du collecteur : puissances
    /// additionnées, niveau pondéré par le nombre de packs. L'âge est celui de la
    /// mesure la plus ancienne. Nil sans batterie.
    public static func combinedNow(_ states: [LiveState], now: Date) -> CollectorNow? {
        guard let oldest = states.map(\.updatedAt).min() else { return nil }
        let devices = states.map(\.device)
        func sum(_ value: (CollectorNow.Device) -> Double) -> Double { devices.reduce(0) { $0 + value($1) } }
        let supplied = sum(\.outputHome)
        return CollectorNow(
            ts: Int(oldest.timeIntervalSince1970), age: max(0, Int(now.timeIntervalSince(oldest))),
            solar: sum(\.solar), home: supplied, battery: sum(\.packIn) - sum(\.packOut),
            soc: weightedLevel(devices.map { ($0.soc, $0.packs) }), gridToHome: nil, ct: nil,
            outputHome: supplied, gridIn: sum(\.gridIn), packs: devices.reduce(0) { $0 + $1.packs },
            devices: devices, lastError: nil)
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

    /// `energy` : réponse avec les minutes ; `level` : réponse de `levelRequest`.
    /// Une minute sans niveau de batterie n'est pas mesurée : son 0 W est un trou.
    public static func parseDay(energy: Data, level: Data) throws -> DeviceDay {
        let totals = try parseEnergyFields(energy)
        guard let payload = try rootObject(energy)["data"] as? [String: Any] else { throw APIError.missingEnergy }
        let series = payload["data"] as? [String: Any] ?? [:]
        func minutes(_ id: String) -> Minutes { Minutes(series[id]) }

        var day = DeviceDay()
        day.solarWh = totals["solar"] ?? 0
        day.suppliedWh = totals["home"] ?? 0
        day.chargedWh = totals["batteryOutput"] ?? 0
        day.dischargedWh = totals["batteryInput"] ?? 0

        guard let levelPayload = try rootObject(level)["data"] as? [String: Any] else { throw APIError.missingEnergy }
        day.level = Minutes(levelPayload["energyVos"]).means.map { $0.flatMap { $0 > 0 ? $0 : nil } }

        let inputs = SeriesID.solarInputs.map(minutes)
        let supplied = minutes(SeriesID.supplied)
        let charge = minutes(SeriesID.charge)
        let discharge = minutes(SeriesID.discharge)
        if !matches(inputs.reduce(0) { $0 + $1.wattHours }, day.solarWh) { day.mismatched.insert(.solar) }
        if !matches(supplied.wattHours, day.suppliedWh) { day.mismatched.insert(.supplied) }
        if !matches(charge.wattHours, day.chargedWh) || !matches(discharge.wattHours, day.dischargedWh) {
            day.mismatched.insert(.battery)
        }
        for minute in 0..<minutesPerDay where day.level[minute] != nil {
            day.solar[minute] = inputs.reduce(0) { $0 + ($1.means[minute] ?? 0) }
            day.supplied[minute] = supplied.means[minute] ?? 0
            day.battery[minute] = (discharge.means[minute] ?? 0) - (charge.means[minute] ?? 0)
        }
        return day
    }

    /// Écart toléré : 5 %, ou 20 Wh pour les petites journées.
    private static func matches(_ sum: Double, _ total: Double) -> Bool {
        abs(sum - total) <= max(20, abs(total) * 0.05)
    }

    /// Une série par minute, rangée par minute de l'horloge ; l'heure répétée en
    /// automne est moyennée, mais compte en entier dans l'énergie.
    private struct Minutes {
        var means = [Double?](repeating: nil, count: ZendureAppAPI.minutesPerDay)
        var wattHours = 0.0

        init(_ raw: Any?) {
            var counts = [Double](repeating: 0, count: ZendureAppAPI.minutesPerDay)
            for case let entry as [String: Any] in raw as? [Any] ?? [] {
                guard let stamp = entry["dateTime"] as? String, let value = ZendureAppAPI.number(entry["data"]),
                      let minute = Self.minute(of: stamp) else { continue }
                wattHours += value / 60
                counts[minute] += 1
                let mean = means[minute] ?? 0
                means[minute] = mean + (value - mean) / counts[minute]
            }
        }

        /// « 2026-12-24 07:53 » → 473.
        private static func minute(of stamp: String) -> Int? {
            let parts = stamp.suffix(5).split(separator: ":")
            guard stamp.count >= 16, parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
                  (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
            return hour * 60 + minute
        }
    }

    /// Courbes de l'installation : une minute compte quand tous les appareils
    /// mesurés ce jour-là l'ont mesurée, pour ne jamais montrer une somme
    /// partielle. `packs` pondère le niveau. Nil si aucun appareil n'a mesuré.
    public static func combinedDay(_ day: String, devices: [(day: DeviceDay, packs: Int)]) -> (curves: DayCurves, hidden: Set<Quantity>)? {
        let devices = devices.filter(\.day.isMeasured)
        guard !devices.isEmpty else { return nil }
        let hidden = devices.reduce(into: Set<Quantity>()) { $0.formUnion($1.day.mismatched) }
        func sum(_ quantity: Quantity, _ values: KeyPath<DeviceDay, [Double?]>) -> [Double?] {
            guard !hidden.contains(quantity) else { return [] }
            return (0..<minutesPerDay).map { minute in
                devices.reduce(0) { total, device in
                    guard let total, let value = device.day[keyPath: values][minute] else { return nil }
                    return total + value
                }
            }
        }
        let level = (0..<minutesPerDay).map { minute -> Double? in
            guard devices.allSatisfy({ $0.day.level[minute] != nil }) else { return nil }
            return weightedLevel(devices.map { ($0.day.level[minute], $0.packs) })
        }
        func total(_ value: (DeviceDay) -> Double) -> Double { devices.reduce(0) { $0 + value($1.day) } }
        let curves = DayCurves(day: day, solar: sum(.solar, \.solar), home: sum(.supplied, \.supplied),
                               battery: sum(.battery, \.battery), soc: level,
                               solarWh: total(\.solarWh), homeWh: total(\.suppliedWh),
                               chargedWh: total(\.chargedWh), dischargedWh: total(\.dischargedWh))
        return (curves, hidden)
    }

    // MARK: - Totaux par jour

    /// Totaux des jours mesurés d'un appareil, par jour. Zendure ne dit pas
    /// combien de temps un jour a été mesuré : il compte comme entier.
    public static func parseDailyTotals(energy: Data, levels: Data) throws -> [String: DayTotals] {
        guard let payload = try rootObject(energy)["data"] as? [String: Any],
              let levelPayload = try rootObject(levels)["data"] as? [String: Any] else { throw APIError.missingEnergy }
        let series = payload["data"] as? [String: Any] ?? [:]
        func values(_ raw: Any?) -> [String: Double] {
            var result: [String: Double] = [:]
            for case let entry as [String: Any] in raw as? [Any] ?? [] {
                guard let day = entry["dateTime"] as? String, day.count == 10, let value = number(entry["data"]) else { continue }
                result[day] = value
            }
            return result
        }
        let inputs = SeriesID.solarInputs.map { values(series[$0]) }
        let supplied = values(series[SeriesID.supplied])
        let charge = values(series[SeriesID.charge])
        let discharge = values(series[SeriesID.discharge])
        var result: [String: DayTotals] = [:]
        for (day, level) in values(levelPayload["energyVos"]) where level > 0 {
            result[day] = DayTotals(day: day, solarWh: inputs.reduce(0) { $0 + ($1[day] ?? 0) },
                                    homeWh: supplied[day] ?? 0, chargedWh: charge[day] ?? 0,
                                    dischargedWh: discharge[day] ?? 0, gridToHomeWh: 0,
                                    homeSlots: DayCurves.bucketCount, gridSamples: 0)
        }
        return result
    }

    /// Totaux de l'installation, du plus ancien au plus récent.
    public static func combinedTotals(_ devices: [[String: DayTotals]]) -> [DayTotals] {
        var result: [String: DayTotals] = [:]
        for (day, totals) in devices.joined() {
            guard var sum = result[day] else {
                result[day] = totals
                continue
            }
            sum.solarWh += totals.solarWh
            sum.homeWh += totals.homeWh
            sum.chargedWh += totals.chargedWh
            sum.dischargedWh += totals.dischargedWh
            result[day] = sum
        }
        return result.values.sorted { $0.day < $1.day }
    }
}
