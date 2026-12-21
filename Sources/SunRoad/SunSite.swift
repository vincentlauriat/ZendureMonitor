import Foundation
import ZendureCore

/// L'installation vue par le soleil : où est la maison, ce qui l'entoure, et
/// l'ombre portée sur les panneaux. Partagé par la scène et par le service de
/// projection, qui n'a pas de vue.
enum SunSite {
    static let houseLatitudeKey = "sunroadHouseLat"
    static let houseLongitudeKey = "sunroadHouseLon"

    /// La maison désignée dans la scène, sinon la position des réglages.
    static func house(in defaults: UserDefaults) -> (latitude: Double, longitude: Double) {
        let latitude = defaults.double(forKey: houseLatitudeKey)
        let longitude = defaults.double(forKey: houseLongitudeKey)
        guard latitude == 0, longitude == 0 else { return (latitude, longitude) }
        return settingsPosition(in: defaults)
    }

    static func settingsPosition(in defaults: UserDefaults) -> (latitude: Double, longitude: Double) {
        (defaults.double(forKey: "sunLatitude"), defaults.double(forKey: "sunLongitude"))
    }

    /// Le quartier déjà sur le disque. Le cache des réglages dépanne quand
    /// celui de la maison désignée manque : les coordonnées OSM sont absolues.
    static func cachedDistrict(in defaults: UserDefaults) -> SunRoadNeighborhood? {
        let house = house(in: defaults), settings = settingsPosition(in: defaults)
        return SunRoadCache.load(latitude: house.latitude, longitude: house.longitude)
            ?? SunRoadCache.load(latitude: settings.latitude, longitude: settings.longitude)
    }

    /// Profil d'ombrage de chaque champ dont l'emplacement est connu. Rien
    /// pour les autres : sans emplacement, l'ombre serait inventée.
    static func shading(arrays: [PanelArray], district: SunRoadNeighborhood?) -> [UUID: Shading.Profile] {
        guard let district, !district.buildings.isEmpty else { return [:] }
        var result: [UUID: Shading.Profile] = [:]
        for array in arrays {
            guard let place = array.placement else { continue }
            let obstacles = district.buildings.map { building in
                Shading.Obstacle(footprint: building.points.map {
                    let meters = GeoProjection.meters(lat: $0.lat, lon: $0.lon,
                                                      originLat: place.latitude, originLon: place.longitude)
                    return Shading.Point(east: meters.east, north: meters.north)
                }, height: building.height)
            }
            let side = SunRoadGeometry.panelArea(peakWatts: array.peakWatts).squareRoot()
            result[array.id] = Shading.profile(center: .init(east: 0, north: 0), height: place.height,
                                               side: side, obstacles: obstacles)
        }
        return result
    }
}
