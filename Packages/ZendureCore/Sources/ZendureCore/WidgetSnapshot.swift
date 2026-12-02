import Foundation

/// Instantané écrit par l'app dans le conteneur App Group et relu par
/// l'extension widget (sandboxée, donc sans accès direct au SolarFlow).
public struct WidgetSnapshot: Codable, Equatable {
    /// Un jour de production pour l'histogramme du widget large.
    public struct DayWh: Codable, Equatable {
        public var day: String     // "2026-08-06"
        public var wh: Double

        public init(day: String, wh: Double) {
            self.day = day
            self.wh = wh
        }
    }

    public var capturedAt: Date
    public var solarInputPower: Double     // W
    public var electricLevel: Double?      // %
    public var outputHomePower: Double     // W
    public var batteryFlow: Double         // W, >0 charge / <0 décharge
    public var energyTodayWh: Double
    public var solarHistory: [Double]      // derniers points pour la mini-courbe
    /// 14 derniers jours, du plus ancien au plus récent (aujourd'hui inclus).
    /// Optionnel : les snapshots écrits par les versions < 1.7 ne l'ont pas.
    public var dailyEnergy: [DayWh]?

    public init(capturedAt: Date, solarInputPower: Double, electricLevel: Double? = nil,
                outputHomePower: Double, batteryFlow: Double, energyTodayWh: Double,
                solarHistory: [Double], dailyEnergy: [DayWh]? = nil) {
        self.capturedAt = capturedAt
        self.solarInputPower = solarInputPower
        self.electricLevel = electricLevel
        self.outputHomePower = outputHomePower
        self.batteryFlow = batteryFlow
        self.energyTodayWh = energyTodayWh
        self.solarHistory = solarHistory
        self.dailyEnergy = dailyEnergy
    }

    public static let sample = WidgetSnapshot(
        capturedAt: .now,
        solarInputPower: 842,
        electricLevel: 64,
        outputHomePower: 410,
        batteryFlow: 432,
        energyTodayWh: 3417,
        solarHistory: [220, 380, 520, 610, 590, 700, 820, 842],
        dailyEnergy: [1820, 2540, 900, 3100, 2870, 1500, 2200, 2954, 3417].enumerated().map {
            DayWh(day: "J-\(8 - $0.offset)", wh: Double($0.element))
        }
    )
}

/// Passe-plat app → widget via un fichier JSON atomique dans l'App Group
/// (même pattern que MacInside : plus sûr qu'un UserDefaults partagé pour une
/// lecture concurrente depuis un autre process).
public enum WidgetSnapshotStore {
    /// Doit rester identique dans les entitlements de l'app ET de l'extension.
    public static let appGroupIdentifier = "KFLACS69T9.fr.lauriat.ZendureMonitor"

    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent("widget-snapshot.json")
    }

    @discardableResult
    public static func write(_ snapshot: WidgetSnapshot) -> Bool {
        guard let fileURL else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return false }
        return (try? data.write(to: fileURL, options: .atomic)) != nil
    }

    public enum ReadResult: Equatable {
        case available(WidgetSnapshot)
        /// Conteneur accessible mais l'app n'a encore rien publié.
        case notYetPublished
        /// Entitlement App Group absent (build local non signé avec --entitlements).
        case containerUnavailable
    }

    public static func read() -> ReadResult {
        guard let fileURL else { return .containerUnavailable }
        guard let data = try? Data(contentsOf: fileURL) else { return .notYetPublished }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) else {
            return .notYetPublished
        }
        return .available(snapshot)
    }
}
