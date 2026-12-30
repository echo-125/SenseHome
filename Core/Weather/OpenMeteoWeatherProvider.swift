import Foundation

final class OpenMeteoWeatherProvider: WeatherProvider {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchWeather(latitude: Double, longitude: Double, cityName: String) async throws -> OutdoorWeather {
        guard let url = Self.forecastURL(latitude: latitude, longitude: longitude) else {
            throw WeatherError.invalidURL
        }
        return try await fetchWeather(from: url, latitude: latitude, longitude: longitude, cityName: cityName)
    }

    func fetchWeather(from url: URL, latitude: Double, longitude: Double, cityName: String) async throws -> OutdoorWeather {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WeatherError.httpStatus(http.statusCode)
        }
        return try Self.parseWeather(data: data, cityName: cityName, latitude: latitude, longitude: longitude)
    }

    func searchCities(query: String) async throws -> [CitySearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let url = Self.geocodingURL(query: trimmed) else { throw WeatherError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WeatherError.httpStatus(http.statusCode)
        }
        return try Self.parseCities(data: data)
    }

    static func forecastURL(latitude: Double, longitude: Double) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.open-meteo.com"
        components.path = "/v1/forecast"
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code"),
            URLQueryItem(name: "hourly", value: "temperature_2m,relative_humidity_2m"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "1")
        ]
        return components.url
    }

    static func geocodingURL(query: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "geocoding-api.open-meteo.com"
        components.path = "/v1/search"
        components.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: "zh"),
            URLQueryItem(name: "format", value: "json")
        ]
        return components.url
    }

    static func weatherCodeInfo(_ code: Int) -> (description: String, symbolName: String) {
        switch code {
        case 0: return ("晴", "sun.max.fill")
        case 1: return ("晴间少云", "sun.min.fill")
        case 2: return ("局部多云", "cloud.sun.fill")
        case 3: return ("阴", "cloud.fill")
        case 45: return ("雾", "cloud.fog.fill")
        case 48: return ("冻雾", "cloud.fog.fill")
        case 51: return ("小毛毛雨", "cloud.drizzle.fill")
        case 53: return ("毛毛雨", "cloud.drizzle.fill")
        case 55: return ("强毛毛雨", "cloud.drizzle.fill")
        case 56: return ("冻毛毛雨", "cloud.drizzle.fill")
        case 57: return ("强冻毛毛雨", "cloud.drizzle.fill")
        case 61: return ("小雨", "cloud.rain.fill")
        case 63: return ("中雨", "cloud.rain.fill")
        case 65: return ("大雨", "cloud.rain.fill")
        case 66: return ("冻雨", "cloud.rain.fill")
        case 67: return ("强冻雨", "cloud.rain.fill")
        case 71: return ("小雪", "cloud.snow.fill")
        case 73: return ("中雪", "cloud.snow.fill")
        case 75: return ("大雪", "cloud.snow.fill")
        case 77: return ("雪粒", "cloud.snow.fill")
        case 80: return ("小阵雨", "cloud.rain.fill")
        case 81: return ("阵雨", "cloud.rain.fill")
        case 82: return ("强阵雨", "cloud.rain.fill")
        case 85: return ("小阵雪", "cloud.snow.fill")
        case 86: return ("大阵雪", "cloud.snow.fill")
        case 95: return ("雷阵雨", "cloud.bolt.rain.fill")
        case 96: return ("雷阵雨伴冰雹", "cloud.bolt.rain.fill")
        case 99: return ("强雷暴伴冰雹", "cloud.bolt.rain.fill")
        default: return ("未知天气", "questionmark.circle")
        }
    }

    private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let relative_humidity_2m: Double
            let apparent_temperature: Double
            let weather_code: Int
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
        let current: Current
        let daily: Daily
    }

    static func parseWeather(data: Data, cityName: String, latitude: Double, longitude: Double) throws -> OutdoorWeather {
        let decoded = try JSONDecoder().decode(ForecastResponse.self, from: data)
        guard let maxTemp = decoded.daily.temperature_2m_max.first else {
            throw WeatherError.missingField("daily.temperature_2m_max")
        }
        guard let minTemp = decoded.daily.temperature_2m_min.first else {
            throw WeatherError.missingField("daily.temperature_2m_min")
        }
        let info = weatherCodeInfo(decoded.current.weather_code)
        return OutdoorWeather(
            cityName: cityName,
            temperatureC: decoded.current.temperature_2m,
            humidityPercent: decoded.current.relative_humidity_2m,
            apparentTemperatureC: decoded.current.apparent_temperature,
            description: info.description,
            symbolName: info.symbolName,
            maxTemperatureC: maxTemp,
            minTemperatureC: minTemp,
            latitude: latitude,
            longitude: longitude,
            timestamp: Date()
        )
    }

    static func parseCities(data: Data) throws -> [CitySearchResult] {
        struct GeocodingResponse: Decodable {
            let results: [CitySearchResult]?
        }
        let decoded = try JSONDecoder().decode(GeocodingResponse.self, from: data)
        return decoded.results ?? []
    }
}
