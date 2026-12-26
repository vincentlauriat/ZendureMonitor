import Foundation

/// Ombrage des panneaux par les bâtiments voisins, en logique pure.
///
/// Chaque bâtiment est un prisme : une emprise au sol et une hauteur. Vu d'un
/// panneau, il masque le ciel jusqu'à une certaine élévation, azimut par
/// azimut : c'est le profil d'horizon. Le soleil est caché quand il passe sous
/// ce profil. Ni les arbres ni le relief n'y figurent — OpenStreetMap ne les
/// décrit pas.
public enum Shading {
    /// Position locale en mètres autour d'une origine commune.
    public struct Point: Equatable, Sendable {
        public var east: Double
        public var north: Double

        public init(east: Double, north: Double) {
            self.east = east
            self.north = north
        }
    }

    /// Un bâtiment : emprise (polygone, fermé ou non) et hauteur au faîte.
    public struct Obstacle: Equatable, Sendable {
        public var footprint: [Point]
        public var height: Double

        public init(footprint: [Point], height: Double) {
            self.footprint = footprint
            self.height = height
        }
    }

    /// Élévation masquée (°) par degré d'azimut, pour plusieurs points d'un
    /// même champ : un champ peut n'être à l'ombre qu'en partie.
    public struct Profile: Equatable, Sendable {
        /// Une entrée par point du champ, 360 élévations chacune (0° = nord).
        public let horizons: [[Double]]

        public init(horizons: [[Double]]) {
            self.horizons = horizons
        }

        /// Part du champ privée de soleil direct (0…1), soleil levé.
        public func shadedFraction(sunElevation: Double, sunAzimuth: Double) -> Double {
            guard sunElevation > 0, !horizons.isEmpty else { return 0 }
            let hidden = horizons.filter { Self.horizon($0, at: sunAzimuth) > sunElevation }.count
            return Double(hidden) / Double(horizons.count)
        }

        /// Élévation masquée à un azimut quelconque, interpolée entre deux degrés.
        static func horizon(_ values: [Double], at azimuth: Double) -> Double {
            guard values.count == 360 else { return 0 }
            let wrapped = (azimuth.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
            let low = Int(wrapped) % 360
            let t = wrapped - wrapped.rounded(.down)
            return values[low] * (1 - t) + values[(low + 1) % 360] * t
        }
    }

    /// Profil d'un champ carré de `side` mètres centré sur `center`, à
    /// `height` mètres du sol : le centre et les quatre coins.
    public static func profile(center: Point, height: Double, side: Double,
                               obstacles: [Obstacle]) -> Profile {
        let half = max(side, 0) / 2
        let offsets: [(Double, Double)] = [(0, 0), (-half, -half), (half, -half), (half, half), (-half, half)]
        // Le bâtiment qui porte le champ (son centre est au-dessus de
        // l'emprise) ne peut pas lui faire d'ombre.
        let others = obstacles.filter { $0.height > height && !contains($0.footprint, center) }
        // Un coin tombé dans un bâtiment mitoyen plus haut n'existe pas en vrai
        // (emprises et taille du champ sont approchées) : il ne compte pas.
        let points = offsets.map { Point(east: center.east + $0.0, north: center.north + $0.1) }
            .filter { point in !others.contains { contains($0.footprint, point) } }
        return Profile(horizons: points.map { horizon(from: $0, height: height, obstacles: others) })
    }

    static func horizon(from origin: Point, height: Double, obstacles: [Obstacle]) -> [Double] {
        var result = [Double](repeating: 0, count: 360)
        for obstacle in obstacles where obstacle.footprint.count >= 3 {
            let rise = obstacle.height - height
            guard rise > 0 else { continue }
            for azimuth in 0..<360 {
                guard let distance = distance(from: origin, azimuth: Double(azimuth),
                                              to: obstacle.footprint) else { continue }
                let elevation = atan2(rise, max(distance, 0.1)) * 180 / .pi
                if elevation > result[azimuth] { result[azimuth] = elevation }
            }
        }
        return result
    }

    /// Distance au premier mur rencontré dans une direction, nil si aucun.
    static func distance(from origin: Point, azimuth: Double, to footprint: [Point]) -> Double? {
        let angle = azimuth * .pi / 180
        let dx = sin(angle), dy = cos(angle)
        var nearest: Double?
        for index in footprint.indices {
            let a = footprint[index], b = footprint[(index + 1) % footprint.count]
            let ax = a.east - origin.east, ay = a.north - origin.north
            let ex = b.east - a.east, ey = b.north - a.north
            let denominator = dx * ey - dy * ex
            guard abs(denominator) > 1e-12 else { continue }
            let along = (ax * ey - ay * ex) / denominator   // distance sur le rayon
            let edge = (ax * dy - ay * dx) / denominator    // position sur le mur
            guard along >= 0, edge >= 0, edge <= 1 else { continue }
            if along < (nearest ?? .infinity) { nearest = along }
        }
        return nearest
    }

    static func contains(_ footprint: [Point], _ point: Point) -> Bool {
        guard footprint.count >= 3 else { return false }
        var inside = false
        var previous = footprint[footprint.count - 1]
        for current in footprint {
            if (current.north > point.north) != (previous.north > point.north) {
                let crossing = (previous.east - current.east) * (point.north - current.north)
                    / (previous.north - current.north) + current.east
                if point.east < crossing { inside.toggle() }
            }
            previous = current
        }
        return inside
    }

    /// Bilan d'une journée : quand l'ombre passe, et ce qu'elle coûte par ciel clair.
    public struct Day: Equatable {
        /// Périodes où au moins une partie des panneaux est à l'ombre.
        public var spans: [DateInterval]
        /// Énergie ciel clair perdue (Wh).
        public var lostWh: Double
        /// Énergie ciel clair sans ombre (Wh).
        public var clearSkyWh: Double
    }

    /// Bilan le long de la course `track` ; nil si aucun champ n'a de profil.
    public static func day(arrays: [PanelArray], track: [SunCalc.Position],
                           correction: SolarCorrection) -> Day? {
        let known = arrays.filter { correction.shading[$0.id] != nil }
        guard !known.isEmpty, track.count > 1 else { return nil }
        let step = track[1].date.timeIntervalSince(track[0].date)
        let unshaded = SolarCorrection(gain: correction.gain)
        var result = Day(spans: [], lostWh: 0, clearSkyWh: 0)
        for position in track.dropLast() where position.elevation > 0 {
            let clear = SolarGeometry.clearSkyWatts(for: known, sunElevation: position.elevation,
                                                    sunAzimuth: position.azimuth, correction: unshaded)
            let actual = SolarGeometry.clearSkyWatts(for: known, sunElevation: position.elevation,
                                                     sunAzimuth: position.azimuth, correction: correction)
            result.clearSkyWh += clear * step / 3600
            result.lostWh += (clear - actual) * step / 3600
            let shaded = known.contains {
                (correction.shading[$0.id]?.shadedFraction(sunElevation: position.elevation,
                                                           sunAzimuth: position.azimuth) ?? 0) > 0
            }
            guard shaded else { continue }
            let end = position.date.addingTimeInterval(step)
            if let last = result.spans.last, last.end >= position.date {
                result.spans[result.spans.count - 1] = DateInterval(start: last.start, end: end)
            } else {
                result.spans.append(DateInterval(start: position.date, end: end))
            }
        }
        return result
    }
}

/// Ce qui corrige le modèle ciel clair pour une installation donnée.
public struct SolarCorrection: Equatable {
    /// Rapport appris entre la production mesurée et le modèle (1 = inconnu).
    public var gain: Double
    /// Le même rapport pour le modèle qui part du rayonnement prévu, appris à
    /// part : les deux modèles n'ont pas le même écart (nil = inconnu).
    public var irradianceGain: Double?
    /// Profil d'ombrage par champ ; un champ absent est supposé dégagé.
    public var shading: [UUID: Shading.Profile]

    public init(gain: Double = 1, irradianceGain: Double? = nil, shading: [UUID: Shading.Profile] = [:]) {
        self.gain = gain
        self.irradianceGain = irradianceGain
        self.shading = shading
    }

    public static let none = SolarCorrection()
}

/// Calage du modèle ciel clair sur la production mesurée.
///
/// Le modèle part de la puissance crête saisie et de constantes générales : sur
/// une installation réelle, l'hiver, il annonçait ~27 % de moins que la mesure
/// à toute heure, alors que l'orientation était juste. Un seul facteur corrige
/// cet écart ; il est appris sur les quarts d'heure de ciel dégagé.
public enum SolarGain {
    /// Facteur plausible : au-delà, c'est la puissance crête saisie qui est fausse.
    public static let bounds = 0.5...1.8
    static let maxCloudPercent = 25.0
    static let minElevation = 10.0
    static let minSlots = 8

    /// Médiane pondérée (par la puissance attendue) des rapports mesuré /
    /// modèle : quelques quarts d'heure voilés ne la déplacent pas. Ceux où la
    /// batterie est pleine (à `fullLevel` ou plus) sont écartés : la production
    /// y est bridée, parfois la moitié d'une belle journée. Nil sous deux heures de ciel
    /// dégagé.
    public static func estimate(days: [DayCurves], arrays: [PanelArray], latitude: Double, longitude: Double,
                                cloudCover: [SolarForecast.CloudCover],
                                shading: [UUID: Shading.Profile] = [:], fullLevel: Double = 97,
                                calendar: Calendar = .current) -> Double? {
        // Le modèle ciel clair se juge par ciel dégagé, à la nébulosité seule.
        let clear = cloudCover.filter { $0.percent <= maxCloudPercent }
            .map { SolarForecast.CloudCover(hourStart: $0.hourStart, percent: $0.percent) }
        return ratio(days: days, arrays: arrays, latitude: latitude, longitude: longitude, sky: clear,
                     shading: shading, fullLevel: fullLevel, calendar: calendar)
    }

    /// Calage du modèle au rayonnement : mêmes mesures, mais tous les ciels
    /// comptent, puisque le rayonnement dit déjà ce que laissent passer les nuages.
    public static func irradianceEstimate(days: [DayCurves], arrays: [PanelArray], latitude: Double, longitude: Double,
                                          cloudCover: [SolarForecast.CloudCover],
                                          shading: [UUID: Shading.Profile] = [:], fullLevel: Double = 97,
                                          calendar: Calendar = .current) -> Double? {
        ratio(days: days, arrays: arrays, latitude: latitude, longitude: longitude,
              sky: cloudCover.filter { $0.irradiance != nil }, shading: shading, fullLevel: fullLevel, calendar: calendar)
    }

    private static func ratio(days: [DayCurves], arrays: [PanelArray], latitude: Double, longitude: Double,
                              sky: [SolarForecast.CloudCover], shading: [UUID: Shading.Profile], fullLevel: Double,
                              calendar: Calendar) -> Double? {
        guard !arrays.isEmpty, !sky.isEmpty else { return nil }
        // Les heures de la météo ne commencent pas toutes à une heure ronde UTC
        // (fuseaux décalés de 30 ou 45 min).
        let offset = sky[0].hourStart.timeIntervalSince1970.truncatingRemainder(dividingBy: 3600)
        func hour(_ date: Date) -> Int { Int(((date.timeIntervalSince1970 - offset) / 3600).rounded(.down)) }
        let hours = Dictionary(sky.map { (hour($0.hourStart), $0) }, uniquingKeysWith: { $1 })
        let correction = SolarCorrection(shading: shading)
        let perSlot = 15 / DayCurves.bucketMinutes
        var ratios: [(ratio: Double, weight: Double)] = []
        for day in days where day.isValid {
            guard let midnight = DayKey.date(from: day.day, in: calendar.timeZone) else { continue }
            let means = day.solar.means
            let levels = day.soc.means
            for slot in 0..<(DayCurves.bucketCount / perSlot) {
                let values = means[(slot * perSlot)..<((slot + 1) * perSlot)].compactMap { $0 }
                guard values.count == perSlot else { continue }
                let level = levels[(slot * perSlot)..<((slot + 1) * perSlot)].compactMap { $0 }.max() ?? 0
                guard level < fullLevel else { continue }
                // Heure murale, comme `DayCurves.ingest` range les mesures ;
                // milieu du quart d'heure.
                guard let start = calendar.date(bySettingHour: slot / 4, minute: slot % 4 * 15, second: 0, of: midnight)
                else { continue }
                let date = start.addingTimeInterval(450)
                guard let sky = hours[hour(date)] else { continue }
                let sun = SunCalc.compute(at: date, latitude: latitude, longitude: longitude, calendar: calendar)
                guard sun.elevation >= minElevation else { continue }
                let expected = SolarForecast.watts(sky, arrays: arrays, sunElevation: sun.elevation,
                                                   sunAzimuth: sun.azimuth, correction: correction)
                guard expected > 50 else { continue }
                ratios.append((values.reduce(0, +) / Double(perSlot) / expected, expected))
            }
        }
        guard ratios.count >= minSlots else { return nil }
        ratios.sort { $0.ratio < $1.ratio }
        let half = ratios.reduce(0) { $0 + $1.weight } / 2
        var cumulated = 0.0
        for item in ratios {
            cumulated += item.weight
            if cumulated >= half { return min(max(item.ratio, bounds.lowerBound), bounds.upperBound) }
        }
        return nil
    }
}
