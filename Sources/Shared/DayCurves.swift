import Foundation

/// Courbes d'une journée, par tranche de 5 min, en logique pure (testable sans
/// Monitor) : elles alimentent la vue « Jour » de la fenêtre Historique.
///
/// Contrairement à `DailyAccumulator.curve` (pic par tranche, pour SunRoad),
/// chaque tranche garde ici la **moyenne** de ses échantillons : un flux signé
/// comme la batterie, qui peut alterner charge et décharge dans la même
/// tranche, ne se résume pas par son maximum. Une tranche sans échantillon
/// (Mac en veille, appareil injoignable) reste **vide** — un trou affiché comme
/// tel, jamais un zéro.
///
/// Le jour (`day`) est fixé par l'appelant, qui crée une nouvelle instance à
/// la bascule de jour.
struct DayCurves: Codable, Equatable {
    static let bucketMinutes = 5
    static let bucketCount = 24 * 60 / bucketMinutes

    /// Somme et nombre d'échantillons par tranche — la moyenne reste exacte
    /// après un redémarrage, puisque l'état persistant est la somme.
    struct Series: Codable, Equatable {
        private(set) var sum = [Double](repeating: 0, count: DayCurves.bucketCount)
        private(set) var count = [Int](repeating: 0, count: DayCurves.bucketCount)

        mutating func add(_ value: Double, at bucket: Int) {
            sum[bucket] += value
            count[bucket] += 1
        }

        /// Moyenne par tranche, nil quand la tranche n'a reçu aucun échantillon.
        var means: [Double?] {
            zip(sum, count).map { $1 > 0 ? $0 / Double($1) : nil }
        }

        var isEmpty: Bool { !count.contains { $0 > 0 } }
    }

    /// Un échantillon de flux, en W (SOC en %).
    struct Sample {
        var solar: Double
        var home: Double
        /// Puissance batterie signée : décharge > 0, charge < 0.
        var battery: Double
        var soc: Double?
        /// Soutirage réseau de la maison seule — nil sans Smart CT joignable.
        var gridToHome: Double?
    }

    private(set) var day: String
    private(set) var solar = Series()
    private(set) var home = Series()
    private(set) var battery = Series()
    private(set) var soc = Series()
    private(set) var grid = Series()

    private(set) var solarWh: Double = 0
    private(set) var homeWh: Double = 0
    private(set) var chargedWh: Double = 0
    private(set) var dischargedWh: Double = 0
    private(set) var gridToHomeWh: Double = 0
    private(set) var lastSampleAt: Date?

    init(day: String) {
        self.day = day
    }

    /// Intègre un échantillon. `maxDt` borne le pas : un réveil de machine ne
    /// crédite pas des heures de veille.
    mutating func ingest(_ sample: Sample, at date: Date, minuteOfDay: Int,
                         maxDt: TimeInterval) {
        if let last = lastSampleAt {
            let dt = min(date.timeIntervalSince(last), maxDt)
            if dt > 0 {
                let hours = dt / 3600
                solarWh += sample.solar * hours
                homeWh += sample.home * hours
                if sample.battery > 0 {
                    dischargedWh += sample.battery * hours
                } else {
                    chargedWh += -sample.battery * hours
                }
                if let gridToHome = sample.gridToHome {
                    gridToHomeWh += gridToHome * hours
                }
            }
        }
        lastSampleAt = date

        let bucket = min(max(0, minuteOfDay) / Self.bucketMinutes, Self.bucketCount - 1)
        solar.add(sample.solar, at: bucket)
        home.add(sample.home, at: bucket)
        battery.add(sample.battery, at: bucket)
        if let level = sample.soc { soc.add(level, at: bucket) }
        if let gridToHome = sample.gridToHome { grid.add(gridToHome, at: bucket) }
    }

    /// À appeler après un trou de mesure : le prochain échantillon ne crédite
    /// pas l'intervalle d'indisponibilité.
    mutating func resetSampleClock() {
        lastSampleAt = nil
    }
}
