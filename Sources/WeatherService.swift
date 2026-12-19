import Foundation
import ZendureCore

/// Météo locale pour la section Soleil, via Open-Meteo (HTTPS, sans clé,
/// usage non commercial libre). Rafraîchie au plus toutes les 30 min —
/// inutile de marteler l'API pour de la prévision horaire.
@MainActor
final class WeatherService: ObservableObject {
    struct Weather: Equatable {
        var temperature: Double        // °C
        var cloudCover: Double         // % actuel
        var weatherCode: Int           // code WMO
        var sunshineForecastSec: Double?   // s d'ensoleillement prévu aujourd'hui
        /// Nébulosité heure par heure, des 7 derniers jours à après-demain :
        /// prévision solaire, scène Soleil et calage sur les jours mesurés.
        var hourlyCloud: [SolarForecast.CloudCover] = []
        var fetchedAt: Date
    }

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
                let weather = try await Self.fetch(latitude: latitude, longitude: longitude)
                self?.weather = weather
                self?.fetchedFor = (latitude, longitude)
                self?.lastError = nil
            } catch {
                self?.lastError = error.localizedDescription
            }
        }
    }

    /// Jours passés demandés avec la prévision : ceux du calage solaire
    /// (`ProjectionService.recentDayCount`) et des 48 h rejouées dans Soleil.
    private static let pastDays = 7

    private static func fetch(latitude: Double, longitude: Double) async throws -> Weather {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", latitude)),
            .init(name: "longitude", value: String(format: "%.4f", longitude)),
            .init(name: "current", value: "temperature_2m,cloud_cover,weather_code"),
            .init(name: "daily", value: "sunshine_duration"),
            .init(name: "hourly", value: "cloud_cover"),
            // Horodatage Unix : pas d'ambiguïté de fuseau sur les heures.
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "forecast_days", value: "3"),
            .init(name: "past_days", value: String(pastDays)),
            .init(name: "timezone", value: "auto"),
        ]
        struct Response: Decodable {
            struct Current: Decodable {
                let temperature_2m: Double
                let cloud_cover: Double
                let weather_code: Int
            }
            struct Daily: Decodable { let sunshine_duration: [Double?] }
            struct Hourly: Decodable {
                let time: [Double]
                let cloud_cover: [Double?]
            }
            let current: Current
            let daily: Daily?
            let hourly: Hourly?
        }
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return Weather(
            temperature: decoded.current.temperature_2m,
            cloudCover: decoded.current.cloud_cover,
            weatherCode: decoded.current.weather_code,
            // Les jours passés viennent d'abord : aujourd'hui est à l'indice `pastDays`.
            sunshineForecastSec: decoded.daily?.sunshine_duration.dropFirst(pastDays).first ?? nil,
            hourlyCloud: decoded.hourly.map { hourly in
                zip(hourly.time, hourly.cloud_cover).compactMap { time, cover in
                    cover.map { SolarForecast.CloudCover(hourStart: Date(timeIntervalSince1970: time),
                                                          percent: $0) }
                }
            } ?? [],
            fetchedAt: .now
        )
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
