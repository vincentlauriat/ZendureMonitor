import Foundation
import ZendureCore

/// Météo locale pour la section Soleil, via Open-Meteo (HTTPS, sans clé,
/// usage non commercial libre). Rafraîchie au plus toutes les 30 min —
/// inutile de marteler l'API pour de la prévision horaire.
@MainActor
final class WeatherService: ObservableObject {
    typealias Weather = OpenMeteo.Weather

    @Published private(set) var weather: Weather?
    @Published private(set) var lastError: String?

    private var task: Task<Void, Never>?
    private var fetchedFor: (lat: Double, lon: Double) = (0, 0)

    func refresh(latitude: Double, longitude: Double) {
        guard latitude != 0 || longitude != 0 else { return }
        // Cache 30 min, invalidé si la position change.
        if let weather, fetchedFor == (latitude, longitude),
           Date.now.timeIntervalSince(weather.fetchedAt) < 1800 { return }
        guard task == nil else { return }

        task = Task { [weak self] in
            defer { self?.task = nil }
            do {
                let weather = try await OpenMeteo.fetch(latitude: latitude, longitude: longitude)
                self?.weather = weather
                self?.fetchedFor = (latitude, longitude)
                self?.lastError = nil
            } catch {
                self?.lastError = error.localizedDescription
            }
        }
    }
}

/// Libellé + symbole SF pour un code météo WMO (groupes, pas l'exhaustivité).
enum WMOCode {
    static func describe(_ code: Int) -> (symbol: String, label: String) {
        switch code {
        case 0: return ("sun.max.fill", String(localized: "Ciel clair"))
        case 1, 2: return ("cloud.sun.fill", String(localized: "Partiellement nuageux"))
        case 3: return ("cloud.fill", String(localized: "Couvert"))
        case 45, 48: return ("cloud.fog.fill", String(localized: "Brouillard"))
        case 51...57: return ("cloud.drizzle.fill", String(localized: "Bruine"))
        case 61...67, 80...82: return ("cloud.rain.fill", String(localized: "Pluie"))
        case 71...77, 85, 86: return ("cloud.snow.fill", String(localized: "Neige"))
        case 95...99: return ("cloud.bolt.rain.fill", String(localized: "Orage"))
        default: return ("cloud.fill", String(localized: "Nuageux"))
        }
    }
}
