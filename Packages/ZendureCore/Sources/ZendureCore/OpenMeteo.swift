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
            .init(name: "hourly", value: "cloud_cover,direct_normal_irradiance,diffuse_radiation"),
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
                let direct_normal_irradiance: [Double?]?
                let diffuse_radiation: [Double?]?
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
            hourlyCloud: decoded.hourly.map {
                hourlySky(time: $0.time, cloud: $0.cloud_cover, direct: $0.direct_normal_irradiance ?? [],
                          diffuse: $0.diffuse_radiation ?? [])
            } ?? [],
            fetchedAt: .now
        )
    }

    /// Ciel heure par heure. Open-Meteo date le rayonnement de la **fin** de
    /// l'heure qu'il moyenne : celui de l'heure qui commence à `time` se lit une
    /// heure plus tard. Une valeur absente laisse la nébulosité seule.
    static func hourlySky(time: [Double], cloud: [Double?], direct: [Double?],
                          diffuse: [Double?]) -> [SolarForecast.CloudCover] {
        var irradiance: [Double: SolarForecast.Irradiance] = [:]
        for (end, (direct, diffuse)) in zip(time, zip(direct, diffuse)) {
            if let direct, let diffuse { irradiance[end - 3600] = .init(direct: direct, diffuse: diffuse) }
        }
        return zip(time, cloud).compactMap { time, cover in
            cover.map { .init(hourStart: Date(timeIntervalSince1970: time), percent: $0, irradiance: irradiance[time]) }
        }
    }
}
