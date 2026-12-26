import Foundation

/// Un champ de panneaux : puissance crête et orientation.
///
/// Azimut dans la même convention que `SunCalc` — 0° = nord, 90° = est,
/// 180° = sud, 270° = ouest. Inclinaison : 0° = à plat, 90° = vertical.
public struct PanelArray: Codable, Identifiable, Hashable {
    public var id: UUID
    public var name: String        // vide = « Champ n » calculé à l'affichage
    public var peakWatts: Double
    public var azimuth: Double
    public var tilt: Double
    /// Emplacement désigné dans la scène Soleil ; nil tant qu'il ne l'est pas
    /// (l'ombrage n'est alors pas calculé). Absent des réglages antérieurs.
    public var placement: Placement?

    /// Où le champ est posé : coordonnées et hauteur au-dessus du sol (m).
    public struct Placement: Codable, Hashable, Sendable {
        public var latitude: Double
        public var longitude: Double
        public var height: Double

        public init(latitude: Double, longitude: Double, height: Double) {
            self.latitude = latitude
            self.longitude = longitude
            self.height = height
        }
    }

    public init(id: UUID = UUID(), name: String = "", peakWatts: Double,
         azimuth: Double = 180, tilt: Double = 30, placement: Placement? = nil) {
        self.id = id
        self.name = name
        self.peakWatts = peakWatts
        self.azimuth = azimuth
        self.tilt = tilt
        self.placement = placement
    }
}

/// Persistance des champs de panneaux (JSON dans UserDefaults).
///
/// L'ancien réglage `sunPeakWatts` — une seule puissance crête, sans
/// orientation — reste lu : tant qu'aucun champ n'a été saisi, il est présenté
/// comme un champ unique plein sud incliné à 30°, l'hypothèse la plus courante.
public enum PanelArrayStore {
    public static let key = "sunArrays"
    public static let legacyPeakKey = "sunPeakWatts"

    public static func load(from defaults: UserDefaults = .standard) -> [PanelArray] {
        if let json = defaults.string(forKey: key),
           let data = json.data(using: .utf8),
           let arrays = try? JSONDecoder().decode([PanelArray].self, from: data),
           !arrays.isEmpty {
            return arrays
        }
        let legacyPeak = defaults.double(forKey: legacyPeakKey)
        guard legacyPeak > 0 else { return [] }
        return [PanelArray(peakWatts: legacyPeak, azimuth: 180, tilt: 30)]
    }

    public static func encode(_ arrays: [PanelArray]) -> String {
        guard let data = try? JSONEncoder().encode(arrays),
              let json = String(data: data, encoding: .utf8) else { return "" }
        return json
    }

    public static func decode(_ json: String) -> [PanelArray] {
        guard let data = json.data(using: .utf8),
              let arrays = try? JSONDecoder().decode([PanelArray].self, from: data) else { return [] }
        return arrays
    }

    public static func save(_ arrays: [PanelArray], to defaults: UserDefaults = .standard) {
        defaults.set(encode(arrays), forKey: key)
    }
}

/// Géométrie panneau × soleil : angle d'incidence et productible ciel clair
/// par orientation. Modèle volontairement simple — pas de suivi d'albédo ni de
/// trouble atmosphérique — mais cohérent avec l'estimation historique de la
/// fenêtre Soleil : à plat, il redonne exactement `crête × sin(élévation)`.
public enum SolarGeometry {
    /// Part directe de l'irradiance par ciel clair ; le reste est diffus.
    public static let directShare = 0.85
    /// Pertes onduleur + câblage + température, valeur déjà utilisée par l'app.
    public static let systemEfficiency = 0.9

    /// Cosinus de l'angle d'incidence entre la normale du panneau et la
    /// direction du soleil. Vaut `sin(élévation)` pour un panneau à plat, 1
    /// quand le panneau pointe pile sur le soleil.
    public static func cosIncidence(sunElevation: Double, sunAzimuth: Double,
                             tilt: Double, azimuth: Double) -> Double {
        let elevation = rad(sunElevation)
        let panelTilt = rad(tilt)
        return sin(elevation) * cos(panelTilt)
            + cos(elevation) * sin(panelTilt) * cos(rad(sunAzimuth - azimuth))
    }

    /// Angle d'incidence en degrés (0° = soleil dans l'axe du panneau).
    public static func incidenceAngle(sunElevation: Double, sunAzimuth: Double,
                               tilt: Double, azimuth: Double) -> Double {
        let cosine = cosIncidence(sunElevation: sunElevation, sunAzimuth: sunAzimuth,
                                  tilt: tilt, azimuth: azimuth)
        return deg(acos(min(1, max(-1, cosine))))
    }

    /// Transmittance du rayonnement direct à travers l'atmosphère
    /// (Meinel & Meinel : 0,7^masse d'air^0,678), ramenée à 1 au zénith. Sans
    /// elle, une façade ouest afficherait sa pleine puissance au coucher du
    /// soleil alors que le rayon traverse 25 fois l'épaisseur d'atmosphère.
    public static func atmosphericTransmittance(sunElevation: Double) -> Double {
        guard let airMass = airMass(sunElevation: sunElevation) else { return 0 }
        return pow(0.7, pow(airMass, 0.678) - 1)
    }

    /// Irradiance dans le plan des panneaux, en fraction de l'irradiance crête
    /// (0…1). Direct pondéré par l'incidence et par la traversée d'atmosphère,
    /// diffus par la fraction de ciel vue par le panneau — un champ à
    /// contre-jour garde donc un fond diffus au lieu de tomber à zéro en plein
    /// jour, et un champ face au soleil couchant ne prétend pas être au maximum.
    /// `shaded` (0…1) retire la part du direct masquée par les bâtiments.
    public static func planeOfArrayFactor(sunElevation: Double, sunAzimuth: Double,
                                   tilt: Double, azimuth: Double, shaded: Double = 0) -> Double {
        guard sunElevation > 0 else { return 0 }
        let direct = directShare
            * max(0, cosIncidence(sunElevation: sunElevation, sunAzimuth: sunAzimuth,
                                  tilt: tilt, azimuth: azimuth))
            * atmosphericTransmittance(sunElevation: sunElevation)
            * (1 - min(max(shaded, 0), 1))
        let skyView = (1 + cos(rad(tilt))) / 2
        let diffuse = (1 - directShare) * sin(rad(sunElevation)) * skyView
        return direct + diffuse
    }

    public static func planeOfArrayFactor(for array: PanelArray,
                                   sunElevation: Double, sunAzimuth: Double,
                                   shaded: Double = 0) -> Double {
        planeOfArrayFactor(sunElevation: sunElevation, sunAzimuth: sunAzimuth,
                           tilt: array.tilt, azimuth: array.azimuth, shaded: shaded)
    }

    /// Productible ciel clair d'un champ (W), corrigé du calage et de l'ombre.
    public static func clearSkyWatts(for array: PanelArray,
                              sunElevation: Double, sunAzimuth: Double,
                              correction: SolarCorrection = .none) -> Double {
        let shaded = correction.shading[array.id]?
            .shadedFraction(sunElevation: sunElevation, sunAzimuth: sunAzimuth) ?? 0
        return array.peakWatts * planeOfArrayFactor(for: array,
                                                    sunElevation: sunElevation,
                                                    sunAzimuth: sunAzimuth,
                                                    shaded: shaded) * systemEfficiency * correction.gain
    }

    /// Productible ciel clair de l'installation entière (W).
    public static func clearSkyWatts(for arrays: [PanelArray],
                              sunElevation: Double, sunAzimuth: Double,
                              correction: SolarCorrection = .none) -> Double {
        arrays.reduce(0) { total, array in
            total + clearSkyWatts(for: array, sunElevation: sunElevation, sunAzimuth: sunAzimuth,
                                  correction: correction)
        }
    }

    /// Production (W) sous un rayonnement prévu, corrigée du calage propre au
    /// rayonnement et de l'ombre (qui ne masque que le direct).
    public static func watts(for arrays: [PanelArray], irradiance: SolarForecast.Irradiance,
                             sunElevation: Double, sunAzimuth: Double,
                             correction: SolarCorrection = .none) -> Double {
        guard sunElevation > 0 else { return 0 }
        return arrays.reduce(0) { total, array in
            let shaded = correction.shading[array.id]?
                .shadedFraction(sunElevation: sunElevation, sunAzimuth: sunAzimuth) ?? 0
            let direct = max(irradiance.direct, 0)
                * max(0, cosIncidence(sunElevation: sunElevation, sunAzimuth: sunAzimuth,
                                      tilt: array.tilt, azimuth: array.azimuth))
                * (1 - min(max(shaded, 0), 1))
            let diffuse = max(irradiance.diffuse, 0) * (1 + cos(rad(array.tilt))) / 2
            return total + array.peakWatts * (direct + diffuse) / 1000
                * systemEfficiency * (correction.irradianceGain ?? 1)
        }
    }

    /// Instant de meilleure production d'un champ sur la course fournie.
    public static func bestMoment(for array: PanelArray,
                           track: [SunCalc.Position],
                           correction: SolarCorrection = .none) -> (date: Date, watts: Double)? {
        var best: (date: Date, watts: Double)?
        for position in track where position.elevation > 0 {
            let watts = clearSkyWatts(for: array,
                                      sunElevation: position.elevation,
                                      sunAzimuth: position.azimuth,
                                      correction: correction)
            if watts > (best?.watts ?? 0) {
                best = (position.date, watts)
            }
        }
        return best
    }

    /// Énergie ciel clair sur la journée (Wh), intégrée le long de la course.
    public static func clearSkyEnergyWh(for arrays: [PanelArray],
                                 track: [SunCalc.Position],
                                 correction: SolarCorrection = .none) -> Double {
        guard arrays.isEmpty == false, track.count > 1 else { return 0 }
        let stepHours = track[1].date.timeIntervalSince(track[0].date) / 3600
        return track.reduce(0) { total, position in
            guard position.elevation > 0 else { return total }
            return total + clearSkyWatts(for: arrays,
                                         sunElevation: position.elevation,
                                         sunAzimuth: position.azimuth,
                                         correction: correction) * stepHours
        }
    }

    /// Contour d'iso-incidence : les directions du ciel formant exactement
    /// l'angle `angle` avec la normale du panneau. Tracé tel quel dans le dôme
    /// et le compas, il dessine la zone où ce champ travaille près de son
    /// optimum — un cercle autour de la normale, déformé par la projection.
    public static func incidenceLocus(tilt: Double, azimuth: Double, angle: Double,
                               samples: Int = 60) -> [(azimuth: Double, elevation: Double)] {
        // Repère orthonormé (normale, u, v) ; x vers l'est, y vers le nord, z au zénith.
        let normalElevation = rad(90 - tilt)
        let normalAzimuth = rad(azimuth)
        let n = (x: cos(normalElevation) * sin(normalAzimuth),
                 y: cos(normalElevation) * cos(normalAzimuth),
                 z: sin(normalElevation))
        let u = (x: cos(normalAzimuth), y: -sin(normalAzimuth), z: 0.0)
        let v = (x: u.y * n.z - u.z * n.y,
                 y: u.z * n.x - u.x * n.z,
                 z: u.x * n.y - u.y * n.x)

        let theta = rad(angle)
        return (0...max(8, samples)).map { step in
            let phi = 2 * Double.pi * Double(step) / Double(max(8, samples))
            let spread = (cos: cos(phi) * sin(theta), sin: sin(phi) * sin(theta))
            let x = n.x * cos(theta) + u.x * spread.cos + v.x * spread.sin
            let y = n.y * cos(theta) + u.y * spread.cos + v.y * spread.sin
            let z = n.z * cos(theta) + u.z * spread.cos + v.z * spread.sin
            var skyAzimuth = deg(atan2(x, y))
            if skyAzimuth < 0 { skyAzimuth += 360 }
            return (azimuth: skyAzimuth, elevation: deg(asin(min(1, max(-1, z)))))
        }
    }

    /// Masse d'air relative traversée (Kasten & Young 1989) : 1 au zénith,
    /// ~38 à l'horizon. `nil` sous l'horizon.
    public static func airMass(sunElevation: Double) -> Double? {
        guard sunElevation > 0 else { return nil }
        return 1 / (sin(rad(sunElevation)) + 0.50572 * pow(sunElevation + 6.07995, -1.6364))
    }

    /// Longueur de l'ombre d'un objet d'une unité de haut. `nil` sous l'horizon.
    public static func shadowRatio(sunElevation: Double) -> Double? {
        guard sunElevation > 0.5 else { return nil }
        return 1 / tan(rad(sunElevation))
    }

    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
    private static func deg(_ r: Double) -> Double { r * 180 / .pi }
}
