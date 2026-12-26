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
public struct DayCurves: Codable, Equatable, Sendable {
    public static let bucketMinutes = 5
    public static let bucketCount = 24 * 60 / bucketMinutes

    /// Somme et nombre d'échantillons par tranche — la moyenne reste exacte
    /// après un redémarrage, puisque l'état persistant est la somme.
    public struct Series: Codable, Equatable, Sendable {
        public private(set) var sum = [Double](repeating: 0, count: DayCurves.bucketCount)
        public private(set) var count = [Int](repeating: 0, count: DayCurves.bucketCount)

        public mutating func add(_ value: Double, at bucket: Int) {
            sum[bucket] += value
            count[bucket] += 1
        }

        /// Moyenne par tranche, nil quand la tranche n'a reçu aucun échantillon.
        public var means: [Double?] {
            zip(sum, count).map { $1 > 0 ? $0 / Double($1) : nil }
        }

        /// Moyenne par heure (24 valeurs), nil pour une heure sans échantillon.
        public var hourlyMeans: [Double?] {
            let perHour = 60 / DayCurves.bucketMinutes
            return (0..<24).map { hour in
                let range = (hour * perHour)..<((hour + 1) * perHour)
                let n = range.reduce(0) { $0 + count[$1] }
                return n > 0 ? range.reduce(0) { $0 + sum[$1] } / Double(n) : nil
            }
        }

        public var isEmpty: Bool { !count.contains { $0 > 0 } }

        /// Bien formée : exactement `bucketCount` tranches (un JSON venu du
        /// collecteur est vérifié avant usage).
        public var isValid: Bool { sum.count == DayCurves.bucketCount && count.count == DayCurves.bucketCount }

        /// Par tranche, la source qui a le plus d'échantillons.
        public func merging(_ other: Series) -> Series {
            var result = self
            for bucket in 0..<DayCurves.bucketCount where other.count[bucket] > count[bucket] {
                result.copy(other, at: bucket)
            }
            return result
        }

        mutating func copy(_ other: Series, at bucket: Int) {
            sum[bucket] = other.sum[bucket]
            count[bucket] = other.count[bucket]
        }
    }

    /// Un échantillon de flux, en W (SOC en %).
    public struct Sample {
        public var solar: Double
        public var home: Double
        /// Puissance batterie signée : décharge > 0, charge < 0.
        public var battery: Double
        public var soc: Double?
        /// Soutirage réseau de la maison seule — nil sans Smart CT joignable.
        public var gridToHome: Double?

        public init(solar: Double, home: Double, battery: Double,
                    soc: Double? = nil, gridToHome: Double? = nil) {
            self.solar = solar
            self.home = home
            self.battery = battery
            self.soc = soc
            self.gridToHome = gridToHome
        }
    }

    public private(set) var day: String
    public private(set) var solar = Series()
    public private(set) var home = Series()
    public private(set) var battery = Series()
    public private(set) var soc = Series()
    public private(set) var grid = Series()

    public private(set) var solarWh: Double = 0
    public private(set) var homeWh: Double = 0
    public private(set) var chargedWh: Double = 0
    public private(set) var dischargedWh: Double = 0
    public private(set) var gridToHomeWh: Double = 0
    public private(set) var lastSampleAt: Date?

    public init(day: String) {
        self.day = day
    }

    /// Jour déjà mesuré ailleurs : puissances par minute de l'horloge (nil = pas
    /// de mesure, vide = courbe inconnue) et totaux d'origine, gardés tels quels.
    init(day: String, solar: [Double?], home: [Double?], battery: [Double?], soc: [Double?],
         solarWh: Double, homeWh: Double, chargedWh: Double, dischargedWh: Double) {
        self.day = day
        func fill(_ series: WritableKeyPath<DayCurves, Series>, _ minutes: [Double?]) {
            for case let (minute, value?) in minutes.enumerated() where minute < Self.bucketCount * Self.bucketMinutes {
                self[keyPath: series].add(value, at: minute / Self.bucketMinutes)
            }
        }
        fill(\.solar, solar)
        fill(\.home, home)
        fill(\.battery, battery)
        fill(\.soc, soc)
        self.solarWh = solarWh
        self.homeWh = homeWh
        self.chargedWh = chargedWh
        self.dischargedWh = dischargedWh
    }

    /// Intègre un échantillon. `maxDt` borne le pas : un réveil de machine ne
    /// crédite pas des heures de veille.
    public mutating func ingest(_ sample: Sample, at date: Date, minuteOfDay: Int,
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

    /// Toutes les séries ont la bonne longueur.
    public var isValid: Bool {
        [solar, home, battery, soc, grid].allSatisfy(\.isValid)
    }

    /// Fusion avec les courbes du même jour venues d'une autre source (le
    /// collecteur 24/7) : par tranche, la source la mieux fournie ; pour les
    /// totaux, le plus grand — chaque source ne voit que ses propres périodes
    /// de mesure, aucune ne surestime.
    ///
    /// `sameSource` : deux états successifs des mesures d'un même appareil
    /// (sauvegardes locales). Les compteurs n'y font qu'augmenter : la tranche
    /// la plus fournie est la plus récente, même si le Smart CT a décroché.
    public func merging(_ other: DayCurves, sameSource: Bool = false) -> DayCurves {
        guard other.day == day, other.isValid else { return self }
        var result = self
        result.solar = solar.merging(other.solar)
        result.battery = battery.merging(other.battery)
        result.soc = soc.merging(other.soc)
        // Maison et réseau viennent toujours de la même source : sans Smart CT,
        // la maison d'une source ne compte que la sortie SolarFlow, et la
        // rapprocher du réseau de l'autre fausserait l'autosuffisance.
        for bucket in 0..<Self.bucketCount
        where sameSource ? other.home.count[bucket] > home.count[bucket]
            : other.homeGridRank(bucket) > homeGridRank(bucket) {
            result.home.copy(other.home, at: bucket)
            result.grid.copy(other.grid, at: bucket)
        }
        result.solarWh = max(solarWh, other.solarWh)
        result.homeWh = max(homeWh, other.homeWh)
        result.chargedWh = max(chargedWh, other.chargedWh)
        result.dischargedWh = max(dischargedWh, other.dischargedWh)
        result.gridToHomeWh = max(gridToHomeWh, other.gridToHomeWh)
        return result
    }

    /// Le Smart CT a répondu à au moins 90 % des mesures de la tranche. En
    /// dessous, la moyenne de la maison mêle des mesures avec et sans réseau.
    /// Même règle dans `period_totals()` du collecteur.
    private func isMatched(_ bucket: Int) -> Bool {
        home.count[bucket] > 0 && grid.count[bucket] > 0
            && grid.count[bucket] * 10 >= home.count[bucket] * 9
    }

    /// Consommation par tranche, sans celles où elle manque en partie : Smart CT
    /// muet alors que la batterie, à sa réserve, ne fournit plus la maison.
    func trustedHomeMeans(floor: Double) -> [Double?] {
        let levels = soc.means
        return home.means.enumerated().map { bucket, watts in
            isMatched(bucket) || (levels[bucket] ?? 100) > floor + 1 ? watts : nil
        }
    }

    /// Priorité d'une source pour la paire maison/réseau d'une tranche : réseau
    /// bien couvert, puis réseau partiel, puis nombre d'échantillons.
    private func homeGridRank(_ bucket: Int) -> (Int, Int) {
        (isMatched(bucket) ? 2 : grid.count[bucket] > 0 ? 1 : 0, home.count[bucket])
    }

    /// Maison et réseau sur les seules tranches où les deux sont mesurés.
    /// Sans Smart CT, `home` ne compte que la sortie SolarFlow et le réseau
    /// vaut zéro : y lire une autosuffisance donnerait toujours 100 %.
    public var matchedEnergy: (homeWh: Double, gridWh: Double, slots: Int) {
        let hours = Double(Self.bucketMinutes) / 60
        var result = (homeWh: 0.0, gridWh: 0.0, slots: 0)
        for bucket in 0..<Self.bucketCount where isMatched(bucket) {
            result.homeWh += home.sum[bucket] / Double(home.count[bucket]) * hours
            result.gridWh += grid.sum[bucket] / Double(grid.count[bucket]) * hours
            result.slots += 1
        }
        return result
    }

    /// Part (0…1) de la consommation couverte sans le réseau, par tranche ;
    /// nil sans mesure du Smart CT ou sans consommation.
    public var selfSufficiencyMeans: [Double?] {
        (0..<Self.bucketCount).map { bucket in
            guard isMatched(bucket) else { return nil }
            return EnergyMath.selfSufficiency(homeWh: home.sum[bucket] / Double(home.count[bucket]),
                                              gridWh: grid.sum[bucket] / Double(grid.count[bucket]))
        }
    }

    /// À appeler après un trou de mesure : le prochain échantillon ne crédite
    /// pas l'intervalle d'indisponibilité.
    public mutating func resetSampleClock() {
        lastSampleAt = nil
    }
}
