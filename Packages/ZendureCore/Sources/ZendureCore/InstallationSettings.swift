import Foundation

/// Ce que le Mac publie sur le collecteur (`PUT /settings`) pour que l'iPhone
/// calcule les mêmes projections : position, champs de panneaux et correction
/// solaire déjà calculée (calage appris et ombrage des bâtiments).
///
/// Volontairement réduit : la position est arrondie à 2 décimales (~1 km, sans
/// effet visible sur la course du soleil), l'emplacement exact des champs n'est
/// pas transmis (seul leur profil d'ombre l'est), ni leur nom, et l'ombre est arrondie au
/// dixième de degré. Les curseurs du scénario restent propres à chaque appareil.
public struct InstallationSettings: Codable, Equatable {
    public static let currentVersion = 1
    /// Taille maximale acceptée par le collecteur.
    public static let maxBytes = 64 * 1024

    public var version: Int
    /// Date de l'envoi (secondes Unix dans le JSON).
    public var updatedAt: Date
    public var latitude: Double
    public var longitude: Double
    public var arrays: [PanelArray]
    /// Rapport mesuré / modèle ciel clair (1 = inconnu).
    public var solarGain: Double
    /// Le même rapport pour le modèle au rayonnement ; absent d'un Mac plus ancien.
    public var irradianceGain: Double?
    /// Profil d'ombre par champ (`PanelArray.id` en texte : un dictionnaire à
    /// clés `UUID` ne s'encoderait pas en objet JSON), élévations masquées par
    /// point du champ et par degré d'azimut.
    public var shading: [String: [[Double]]]

    public init(latitude: Double, longitude: Double, arrays: [PanelArray], correction: SolarCorrection,
                updatedAt: Date = .now) {
        version = Self.currentVersion
        self.updatedAt = Date(timeIntervalSince1970: updatedAt.timeIntervalSince1970.rounded(.down))
        self.latitude = Self.round(latitude, places: 2)
        self.longitude = Self.round(longitude, places: 2)
        // Ni emplacement exact ni nom saisi : seulement ce que le calcul utilise.
        self.arrays = arrays.map { array in
            PanelArray(id: array.id, peakWatts: Self.round(array.peakWatts, places: 1),
                       azimuth: Self.round(array.azimuth, places: 1), tilt: Self.round(array.tilt, places: 1))
        }
        solarGain = Self.round(correction.gain, places: 3)
        irradianceGain = correction.irradianceGain.map { Self.round($0, places: 3) }
        shading = Dictionary(uniqueKeysWithValues: correction.shading.map { id, profile in
            (id.uuidString, profile.horizons.map { $0.map { Self.round($0, places: 1) } })
        })
    }

    /// Correction à appliquer à la prévision solaire.
    public var correction: SolarCorrection {
        SolarCorrection(gain: solarGain, irradianceGain: irradianceGain, shading: Dictionary(uniqueKeysWithValues: shading.compactMap { key, horizons in
            UUID(uuidString: key).map { ($0, Shading.Profile(horizons: horizons)) }
        }))
    }

    /// Même installation, quelle que soit la date d'envoi.
    public func hasSameContent(as other: InstallationSettings) -> Bool {
        var other = other
        other.updatedAt = updatedAt
        return self == other
    }

    /// Ne diffère de `other` que par le calage appris, qui bouge un peu à
    /// chaque calcul : un tel écart n'a pas besoin d'être envoyé à chaque fois.
    public func differsOnlyByGain(from other: InstallationSettings) -> Bool {
        var other = other
        other.updatedAt = updatedAt
        other.solarGain = solarGain
        other.irradianceGain = irradianceGain
        return self == other
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    /// Nil pour un JSON illisible ou d'une version que cette app ne connaît pas.
    public static func decode(_ data: Data) -> InstallationSettings? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let settings = try? decoder.decode(InstallationSettings.self, from: data),
              settings.version == currentVersion,
              settings.latitude.isFinite, settings.longitude.isFinite, settings.solarGain.isFinite
        else { return nil }
        return settings
    }

    private static func round(_ value: Double, places: Int) -> Double {
        guard value.isFinite else { return 0 }
        let scale = pow(10, Double(places))
        return (value * scale).rounded() / scale
    }
}
