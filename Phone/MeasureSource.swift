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

    func now() async throws -> CollectorNow
    /// Nil quand rien n'a été mesuré ce jour-là.
    func day(_ day: String) async throws -> MeasuredDay?
    /// Totaux par jour entre deux jours inclus, jours mesurés seulement.
    func totals(from: String, to: String) async throws -> [String: DayTotals]
}

/// Un jour mesuré. Les totaux sont portés à part : une source peut les connaître
/// sans pouvoir en montrer la courbe.
struct MeasuredDay: Equatable {
    var curves: DayCurves
    var totals: DayTotals

    init(curves: DayCurves, totals: DayTotals? = nil) {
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

    func now() async throws -> CollectorNow { try await client.now() }

    func day(_ day: String) async throws -> MeasuredDay? {
        do {
            let curves = try await client.curves(day: day)
            return curves.isValid ? MeasuredDay(curves: curves) : nil
        } catch CollectorClient.Failure.http(404) {
            return nil
        }
    }

    func totals(from: String, to: String) async throws -> [String: DayTotals] {
        Dictionary(try await client.totals(from: from, to: to).map { ($0.day, $0) }, uniquingKeysWith: { $0.merging($1) })
    }
}

/// Installation fictive, sans réseau.
struct DemoSource: MeasureSource {
    var id: String { SharedStore.demoServer }
    var liveInterval: TimeInterval { 5 }
    var dayInterval: TimeInterval { 60 }

    func now() async throws -> CollectorNow { DemoData.now }
    func day(_ day: String) async throws -> MeasuredDay? { DemoData.measuredDay(day).map { MeasuredDay(curves: $0) } }

    func totals(from: String, to: String) async throws -> [String: DayTotals] {
        var days: [String] = []
        var date = DayKey.date(from: from)
        while let current = date, DayKey.string(from: current) <= to {
            days.append(DayKey.string(from: current))
            date = PeriodCalendar.calendar.date(byAdding: .day, value: 1, to: current)
        }
        return Dictionary(DemoData.totals(days: days).map { ($0.day, $0) }, uniquingKeysWith: { $1 })
    }
}
