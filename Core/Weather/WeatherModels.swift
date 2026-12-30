import Foundation

struct OutdoorWeather: Codable, Equatable {
    var cityName: String
    var temperatureC: Double
    var humidityPercent: Double
    var apparentTemperatureC: Double
    var description: String
    var symbolName: String
    var maxTemperatureC: Double
    var minTemperatureC: Double
    var latitude: Double
    var longitude: Double
    var timestamp: Date

    init(cityName: String, temperatureC: Double, humidityPercent: Double,
         apparentTemperatureC: Double, description: String, symbolName: String,
         maxTemperatureC: Double, minTemperatureC: Double, latitude: Double,
         longitude: Double, timestamp: Date = Date()) {
        self.cityName = cityName
        self.temperatureC = temperatureC
        self.humidityPercent = humidityPercent
        self.apparentTemperatureC = apparentTemperatureC
        self.description = description
        self.symbolName = symbolName
        self.maxTemperatureC = maxTemperatureC
        self.minTemperatureC = minTemperatureC
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
    }

    var snapshot: OutdoorWeatherSnapshot {
        OutdoorWeatherSnapshot(
            temperatureC: temperatureC,
            humidityPercent: humidityPercent,
            description: description,
            symbolName: symbolName,
            cityName: cityName,
            maxTemperatureC: maxTemperatureC,
            minTemperatureC: minTemperatureC,
            timestamp: timestamp
        )
    }
}

struct CitySearchResult: Codable, Equatable, Identifiable {
    var id: Int
    var name: String
    var admin1: String?
    var country: String?
    var latitude: Double
    var longitude: Double
    var displayName: String

    init(id: Int, name: String, admin1: String? = nil, country: String? = nil,
         latitude: Double, longitude: Double, displayName: String? = nil) {
        self.id = id
        self.name = name
        self.admin1 = admin1
        self.country = country
        self.latitude = latitude
        self.longitude = longitude
        self.displayName = displayName ?? Self.makeDisplayName(name: name, admin1: admin1, country: country)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        let admin1 = try container.decodeIfPresent(String.self, forKey: .admin1)
        let country = try container.decodeIfPresent(String.self, forKey: .country)
        self.init(
            id: try container.decode(Int.self, forKey: .id),
            name: name,
            admin1: admin1,
            country: country,
            latitude: try container.decode(Double.self, forKey: .latitude),
            longitude: try container.decode(Double.self, forKey: .longitude),
            displayName: try container.decodeIfPresent(String.self, forKey: .displayName)
        )
    }

    static func makeDisplayName(name: String, admin1: String?, country: String?) -> String {
        var parts: [String] = []
        for value in [name, admin1, country].compactMap({ $0 }) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !parts.contains(trimmed) else { continue }
            parts.append(trimmed)
        }
        return parts.joined(separator: ", ")
    }
}

protocol WeatherProvider {
    func fetchWeather(latitude: Double, longitude: Double, cityName: String) async throws -> OutdoorWeather
    func searchCities(query: String) async throws -> [CitySearchResult]
}

enum WeatherLocationMode: String, Codable {
    case gps
    case manual
}

struct SavedCoordinate: Codable, Equatable {
    var latitude: Double
    var longitude: Double
}

struct WeatherSettings: Codable, Equatable {
    var mode: WeatherLocationMode
    var manualCity: CitySearchResult?
    var lastGPSCoordinate: SavedCoordinate?
    var lastGPSName: String?
    var refreshIntervalMinutes: Int
    var customWeatherURL: String
    var cachedWeather: OutdoorWeather?

    init(mode: WeatherLocationMode = .gps, manualCity: CitySearchResult? = nil,
         lastGPSCoordinate: SavedCoordinate? = nil, lastGPSName: String? = nil,
         refreshIntervalMinutes: Int = 15, customWeatherURL: String = "",
         cachedWeather: OutdoorWeather? = nil) {
        self.mode = mode
        self.manualCity = manualCity
        self.lastGPSCoordinate = lastGPSCoordinate
        self.lastGPSName = lastGPSName
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.customWeatherURL = customWeatherURL
        self.cachedWeather = cachedWeather
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            mode: try c.decodeIfPresent(WeatherLocationMode.self, forKey: .mode) ?? .gps,
            manualCity: try c.decodeIfPresent(CitySearchResult.self, forKey: .manualCity),
            lastGPSCoordinate: try c.decodeIfPresent(SavedCoordinate.self, forKey: .lastGPSCoordinate),
            lastGPSName: try c.decodeIfPresent(String.self, forKey: .lastGPSName),
            refreshIntervalMinutes: max(1, try c.decodeIfPresent(Int.self, forKey: .refreshIntervalMinutes) ?? 15),
            customWeatherURL: try c.decodeIfPresent(String.self, forKey: .customWeatherURL) ?? "",
            cachedWeather: try c.decodeIfPresent(OutdoorWeather.self, forKey: .cachedWeather)
        )
    }
}

enum WeatherError: LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case invalidResponse
    case missingField(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "天气服务地址无效"
        case .httpStatus(let code): return "天气服务返回错误（HTTP \(code)）"
        case .invalidResponse: return "天气服务响应无效"
        case .missingField(let field): return "天气数据缺少字段：\(field)"
        }
    }
}
