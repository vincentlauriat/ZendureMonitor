import Foundation

/// Météo locale via Open-Meteo (HTTPS, sans clé, usage non commercial libre).
public enum OpenMeteo {
    public struct Weather: Equatable {
        public var temperature: Double        // °C
        public var cloudCover: Double         // % actuel
        public var weatherCode: Int           // code WMO
        public var sunshineForecastSec: Double?   // s d'ensoleillement prévu aujourd'hui
        /// Nébulosité heure par heure, des 7 derniers jours à après-demain :
        /// prévision solaire, scène Soleil et calage sur les jours mesurés.
        public var hourlyCloud: [SolarForecast.CloudCover] = []
        public var fetchedAt: Date

        public init(temperature: Double, cloudCover: Double, weatherCode: Int, sunshineForecastSec: Double?,
                    hourlyCloud: [SolarForecast.CloudCover] = [], fetchedAt: Date) {
            self.temperature = temperature
            self.cloudCover = cloudCover
            self.weatherCode = weatherCode
            self.sunshineForecastSec = sunshineForecastSec
            self.hourlyCloud = hourlyCloud
            self.fetchedAt = fetchedAt
        }
    }

    /// Jours passés demandés avec la prévision : ceux du calage solaire
    /// (`ProjectionService.recentDayCount`) et des 48 h rejouées dans Soleil.
    static let pastDays = 7

    /// `timeout` (s) : délai de la requête ; nil garde celui de `URLSession.shared`.
    public static func fetch(latitude: Double, longitude: Double, timeout: TimeInterval? = nil) async throws -> Weather {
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
        let (data, response) = if let timeout {
            try await URLSession.shared.data(for: URLRequest(url: components.url!, timeoutInterval: timeout))
        } else {
            try await URLSession.shared.data(from: components.url!)
        }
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
