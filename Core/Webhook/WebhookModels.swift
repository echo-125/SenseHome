import Foundation

struct WebhookHeader: Codable, Equatable, Identifiable {
    var id: UUID
    var key: String
    var value: String

    init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }
}

struct WebhookConfig: Codable, Equatable {
    var enabled: Bool
    var urlString: String
    var headers: [WebhookHeader]
    var intervalSeconds: TimeInterval
    var includeWeather: Bool
    var keepScreenOn: Bool

    init(enabled: Bool = false, urlString: String = "", headers: [WebhookHeader] = [],
         intervalSeconds: TimeInterval = 60, includeWeather: Bool = true, keepScreenOn: Bool = false) {
        self.enabled = enabled
        self.urlString = urlString
        self.headers = headers
        self.intervalSeconds = intervalSeconds
        self.includeWeather = includeWeather
        self.keepScreenOn = keepScreenOn
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
            urlString: try container.decodeIfPresent(String.self, forKey: .urlString) ?? "",
            headers: try container.decodeIfPresent([WebhookHeader].self, forKey: .headers) ?? [],
            intervalSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .intervalSeconds) ?? 60,
            includeWeather: try container.decodeIfPresent(Bool.self, forKey: .includeWeather) ?? true,
            keepScreenOn: try container.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? false
        )
    }
}

struct WebhookLog: Codable, Equatable, Identifiable {
    var id: UUID
    var date: Date
    var statusCode: Int
    var durationMs: Int
    var summary: String
    var success: Bool
    var urlString: String

    init(id: UUID = UUID(), date: Date = Date(), statusCode: Int = 0, durationMs: Int = 0,
         summary: String = "", success: Bool = false, urlString: String = "") {
        self.id = id
        self.date = date
        self.statusCode = statusCode
        self.durationMs = durationMs
        self.summary = summary
        self.success = success
        self.urlString = urlString
    }
}

enum WebhookPayloadBuilder {
    static func makeJSON(devices: [SensorDevice], weather: OutdoorWeather?, now: Date = Date()) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        let deviceObjects: [[String: Any]] = devices.map { device in
            let mac: String
            if !device.macAddress.isEmpty {
                mac = device.macAddress
            } else if !device.peripheralID.isEmpty {
                mac = device.peripheralID
            } else {
                mac = device.deviceKey
            }
            let reading = device.lastReading
            return [
                "name": device.displayName,
                "room": device.room,
                "mac": mac,
                "deviceKey": device.deviceKey,
                "temperatureC": finiteNumber(reading?.temperatureC),
                "humidityPercent": finiteNumber(reading?.humidityPercent),
                "batteryPercent": optionalInt(reading?.batteryPercent),
                "batteryMv": optionalInt(reading?.batteryMv),
                "rssi": optionalInt(reading?.rssi),
                "protocol": device.protocolName,
                "updatedAt": optionalString(reading.map { formatter.string(from: $0.timestamp) })
            ]
        }

        var root: [String: Any] = [
            "timestamp": formatter.string(from: now),
            "deviceCount": devices.count,
            "devices": deviceObjects
        ]

        if let weather {
            root["outdoorWeather"] = [
                "cityName": weather.cityName,
                "temperatureC": finiteNumber(weather.temperatureC),
                "humidityPercent": finiteNumber(weather.humidityPercent),
                "apparentTemperatureC": finiteNumber(weather.apparentTemperatureC),
                "description": weather.description,
                "symbolName": weather.symbolName,
                "maxTemperatureC": finiteNumber(weather.maxTemperatureC),
                "minTemperatureC": finiteNumber(weather.minTemperatureC),
                "latitude": finiteNumber(weather.latitude),
                "longitude": finiteNumber(weather.longitude),
                "timestamp": formatter.string(from: weather.timestamp)
            ]
        }

        return try JSONSerialization.data(withJSONObject: root, options: [])
    }

    private static func finiteNumber(_ value: Double?) -> Any {
        guard let value, value.isFinite else { return NSNull() }
        return value
    }

    private static func optionalInt(_ value: Int?) -> Any {
        if let value { return value }
        return NSNull()
    }

    private static func optionalString(_ value: String?) -> Any {
        if let value { return value }
        return NSNull()
    }
}
