import Foundation

struct WeatherPlace: Codable, Identifiable, Sendable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    let admin1: String?
    let country: String?

    var label: String {
        var parts = [name]
        for part in [admin1, country].compactMap({ $0 }) where !part.isEmpty && !parts.contains(part) {
            parts.append(part)
        }
        return parts.joined(separator: ", ")
    }
}

enum OpenMeteo {
    private struct SearchResponse: Decodable {
        let results: [WeatherPlace]?
    }

    private struct WeatherResponse: Decodable {
        struct Conditions: Decodable {
            let temperature: Double
            let weatherCode: Int

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case weatherCode = "weather_code"
            }

            var caption: String {
                let degrees = Measurement(value: temperature, unit: UnitTemperature.celsius)
                let formatted = degrees.formatted(.measurement(
                    width: .abbreviated,
                    usage: .weather,
                    numberFormatStyle: .number.precision(.fractionLength(0))
                ))
                guard let description else { return formatted }
                return "\(formatted) · \(description)"
            }

            private var description: String? {
                switch weatherCode {
                case 0: return "Clear"
                case 1: return "Mostly clear"
                case 2: return "Partly cloudy"
                case 3: return "Overcast"
                case 45, 48: return "Fog"
                case 51, 53, 55: return "Drizzle"
                case 56, 57: return "Freezing drizzle"
                case 61, 63, 65: return "Rain"
                case 66, 67: return "Freezing rain"
                case 71, 73, 75, 77: return "Snow"
                case 80, 81, 82: return "Rain showers"
                case 85, 86: return "Snow showers"
                case 95, 97: return "Thunderstorm"
                case 96, 99: return "Thunderstorm with hail"
                default: return nil
                }
            }
        }

        let current: Conditions
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    static func search(_ query: String) async throws -> [WeatherPlace] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let response = try await fetch(SearchResponse.self, host: "geocoding-api.open-meteo.com", path: "/v1/search", query: [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: language)
        ])
        return response.results ?? []
    }

    static func caption(for place: WeatherPlace) async throws -> String {
        let response = try await fetch(WeatherResponse.self, host: "api.open-meteo.com", path: "/v1/forecast", query: [
            URLQueryItem(name: "latitude", value: String(place.latitude)),
            URLQueryItem(name: "longitude", value: String(place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code")
        ])
        guard response.current.temperature.isFinite else { throw URLError(.cannotDecodeContentData) }
        return "\(response.current.caption) · \(place.name)"
    }

    private static func fetch<Response: Decodable>(
        _ type: Response.Type, host: String, path: String, query: [URLQueryItem]
    ) async throws -> Response {
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = host
        endpoint.path = path
        endpoint.queryItems = query
        guard let url = endpoint.url else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: url)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        try Task.checkCancellation()
        return try JSONDecoder().decode(type, from: data)
    }
}
