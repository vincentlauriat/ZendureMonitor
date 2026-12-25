import Foundation
import ZendureCore

/// D'où viennent les mesures affichées. Les écrans ne connaissent que ce
/// protocole, jamais l'adresse d'un serveur.
protocol MeasureSource: Sendable {
    /// Identifie l'installation lue : rien d'une autre source ne reste affiché
    /// quand il change. Rangé en clair : jamais une donnée personnelle.
    var id: String { get }
    /// Délai entre deux relevés de l'état actuel, puis des courbes du jour.
    var liveInterval: TimeInterval { get }
    var dayInterval: TimeInterval { get }

    /// Délai maximal entre deux relevés quand la source ne répond plus.
    var maxLiveInterval: TimeInterval { get }
    /// Faux quand la source ne connaît que ce que fournissent la batterie et le
    /// solaire : ni consommation totale, ni réseau, ni autosuffisance.
    var measuresWholeHome: Bool { get }

    func now() async throws -> LiveReading
    /// Nil quand rien n'a été mesuré ce jour-là.
    func day(_ day: String) async throws -> MeasuredDay?
    /// Totaux par jour entre deux jours inclus, jours mesurés seulement.
    func totals(from: String, to: String) async throws -> MeasuredDays
}

extension MeasureSource {
    var maxLiveInterval: TimeInterval { liveInterval }
    var measuresWholeHome: Bool { true }
}

/// État actuel de l'installation.
struct LiveReading: Equatable, Sendable {
    var now: CollectorNow
    /// Batteries nommées, quand la source en connaît le modèle.
    var batteries: [BatteryInfo] = []
    /// Batteries muettes ou illisibles, absentes des sommes.
    var silentDevices = 0
}

struct BatteryInfo: Equatable, Sendable {
    var model: String
    /// Modèle dont les mesures ont été comparées à un relevé local.
    var isVerified: Bool
    /// Nil quand son état n'a pas pu être lu.
    var device: CollectorNow.Device?
    var updatedAt: Date?
}

/// Totaux par jour d'une période.
struct MeasuredDays: Codable, Equatable, Sendable {
    var days: [String: DayTotals] = [:]
    /// Grandeurs dont les jours contredisent le total de la source.
    var hidden: Set<ZendureAppAPI.Quantity> = []
    /// Jours où il manque une batterie.
    var incompleteDays: Set<String> = []

    mutating func formUnion(_ other: MeasuredDays) {
        days.merge(other.days) { $1 }
        hidden.formUnion(other.hidden)
        incompleteDays.formUnion(other.incompleteDays)
    }
}

/// Un jour mesuré. Les totaux sont portés à part : une source peut les connaître
/// sans pouvoir en montrer la courbe.
struct MeasuredDay: Codable, Equatable, Sendable {
    var curves: DayCurves
    var totals: DayTotals
    /// Courbes contredites par leur total : seul le total se montre.
    var hidden: Set<ZendureAppAPI.Quantity>
    /// Batteries sans mesure ce jour-là, absentes des sommes.
    var silentDevices: Int

    init(curves: DayCurves, totals: DayTotals? = nil, hidden: Set<ZendureAppAPI.Quantity> = [], silentDevices: Int = 0) {
        self.hidden = hidden
        self.silentDevices = silentDevices
        self.curves = curves
        self.totals = totals ?? DayTotals(curves: curves)
    }
}

/// Le collecteur 24/7 (`Scripts/collector`).
struct CollectorSource: MeasureSource {
    let client: CollectorClient

    var id: String { client.server }
    var liveInterval: TimeInterval { 5 }
    var dayInterval: TimeInterval { 60 }

    func now() async throws -> LiveReading { LiveReading(now: try await client.now()) }

    func day(_ day: String) async throws -> MeasuredDay? {
        do {
            let curves = try await client.curves(day: day)
            return curves.isValid ? MeasuredDay(curves: curves) : nil
        } catch CollectorClient.Failure.http(404) {
            return nil
        }
    }

    func totals(from: String, to: String) async throws -> MeasuredDays {
        MeasuredDays(days: Dictionary(try await client.totals(from: from, to: to).map { ($0.day, $0) },
                                      uniquingKeysWith: { $0.merging($1) }))
    }
}

/// Installation fictive, sans réseau.
struct DemoSource: MeasureSource {
    var id: String { SharedStore.demoServer }
    var liveInterval: TimeInterval { 5 }
    var dayInterval: TimeInterval { 60 }

    func now() async throws -> LiveReading { LiveReading(now: DemoData.now) }
    func day(_ day: String) async throws -> MeasuredDay? { DemoData.measuredDay(day).map { MeasuredDay(curves: $0) } }

    func totals(from: String, to: String) async throws -> MeasuredDays {
        var days: [String] = []
        var date = DayKey.date(from: from)
        while let current = date, DayKey.string(from: current) <= to {
            days.append(DayKey.string(from: current))
            date = PeriodCalendar.calendar.date(byAdding: .day, value: 1, to: current)
        }
        return MeasuredDays(days: Dictionary(DemoData.totals(days: days).map { ($0.day, $0) }, uniquingKeysWith: { $1 }))
    }
}
