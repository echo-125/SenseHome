import XCTest
@testable import SenseHome

final class WeatherWebhookTests: XCTestCase {

    func testWeatherCodeInfoCoversAllDocumentedWMOCodes() {
        let codes = [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67,
                     71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99]
        for code in codes {
            let info = OpenMeteoWeatherProvider.weatherCodeInfo(code)
            XCTAssertFalse(info.description.isEmpty, "Missing description for \(code)")
            XCTAssertFalse(info.symbolName.isEmpty, "Missing symbol for \(code)")
            XCTAssertNotEqual(info.description, "未知天气", "Code \(code) fell through to fallback")
        }
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(0).description, "晴")
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(0).symbolName, "sun.max.fill")
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(3).symbolName, "cloud.fill")
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(45).symbolName, "cloud.fog.fill")
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(53).symbolName, "cloud.drizzle.fill")
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(61).description, "小雨")
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(71).symbolName, "cloud.snow.fill")
        XCTAssertEqual(OpenMeteoWeatherProvider.weatherCodeInfo(95).symbolName, "cloud.bolt.rain.fill")
        let unknown = OpenMeteoWeatherProvider.weatherCodeInfo(12345)
        XCTAssertFalse(unknown.symbolName.isEmpty)
        XCTAssertFalse(unknown.description.isEmpty)
    }

    func testParseWeatherDecodesFixtureAndBuildsSnapshot() throws {
        let json = """
        {
          "latitude": 39.9,
          "longitude": 116.4,
          "current": {
            "temperature_2m": 18.6,
            "relative_humidity_2m": 42,
            "apparent_temperature": 19.1,
            "weather_code": 2
          },
          "daily": {
            "temperature_2m_max": [24.0, 23.0],
            "temperature_2m_min": [11.5, 10.0]
          },
          "hourly": {
            "temperature_2m": [12.0, 13.5],
            "relative_humidity_2m": [50, 48]
          }
        }
        """
        let weather = try OpenMeteoWeatherProvider.parseWeather(
            data: Data(json.utf8), cityName: "北京", latitude: 39.9042, longitude: 116.4074
        )
        XCTAssertEqual(weather.cityName, "北京")
        XCTAssertEqual(weather.temperatureC, 18.6, accuracy: 0.001)
        XCTAssertEqual(weather.humidityPercent, 42, accuracy: 0.001)
        XCTAssertEqual(weather.apparentTemperatureC, 19.1, accuracy: 0.001)
        XCTAssertEqual(weather.maxTemperatureC, 24.0, accuracy: 0.001)
        XCTAssertEqual(weather.minTemperatureC, 11.5, accuracy: 0.001)
        XCTAssertEqual(weather.symbolName, "cloud.sun.fill")
        XCTAssertEqual(weather.description, "局部多云")

        let snapshot = weather.snapshot
        XCTAssertEqual(snapshot.cityName, "北京")
        XCTAssertEqual(snapshot.temperatureC, 18.6, accuracy: 0.001)
        XCTAssertEqual(snapshot.maxTemperatureC, 24.0, accuracy: 0.001)
        XCTAssertEqual(snapshot.minTemperatureC, 11.5, accuracy: 0.001)
        XCTAssertEqual(snapshot.symbolName, "cloud.sun.fill")
        XCTAssertEqual(snapshot.timestamp, weather.timestamp)
    }

    func testParseCitiesHandlesResultsAndMissingResults() throws {
        let fixture = """
        {
          "results": [
            {
              "id": 1816670,
              "name": "北京",
              "admin1": "北京市",
              "country": "中国",
              "latitude": 39.9042,
              "longitude": 116.4074
            },
            {
              "id": 1816671,
              "name": "测试城",
              "country": "中国",
              "latitude": 30.5,
              "longitude": 120.1
            }
          ]
        }
        """
        let cities = try OpenMeteoWeatherProvider.parseCities(data: Data(fixture.utf8))
        XCTAssertEqual(cities.count, 2)
        XCTAssertEqual(cities[0].id, 1816670)
        XCTAssertEqual(cities[0].name, "北京")
        XCTAssertEqual(cities[0].admin1, "北京市")
        XCTAssertEqual(cities[0].country, "中国")
        XCTAssertTrue(cities[0].displayName.contains("北京"))
        XCTAssertEqual(cities[1].displayName, "测试城, 中国")

        let empty = try OpenMeteoWeatherProvider.parseCities(data: Data(#"{"generationtime_ms":0.1}"#.utf8))
        XCTAssertEqual(empty, [])
    }

    func testGeocodingAndCustomURLs() throws {
        let url = try XCTUnwrap(OpenMeteoWeatherProvider.geocodingURL(query: "上海&浦东"))
        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = comps.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "name" })?.value, "上海&浦东")
        XCTAssertEqual(items.first(where: { $0.name == "count" })?.value, "8")
        XCTAssertEqual(items.first(where: { $0.name == "language" })?.value, "zh")

        let templateURL = try XCTUnwrap(WeatherService.buildCustomWeatherURL(
            template: "https://example.com/weather?lat={lat}&lon={lon}", latitude: 31.23, longitude: 121.47
        ))
        XCTAssertEqual(templateURL.query, "lat=31.23&lon=121.47")

        let appendedURL = try XCTUnwrap(WeatherService.buildCustomWeatherURL(
            template: "https://example.com/weather?token=abc", latitude: 31.23, longitude: 121.47
        ))
        let appendedItems = URLComponents(url: appendedURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(appendedItems.first(where: { $0.name == "token" })?.value, "abc")
        XCTAssertEqual(appendedItems.first(where: { $0.name == "latitude" })?.value, "31.23")
        XCTAssertEqual(appendedItems.first(where: { $0.name == "longitude" })?.value, "121.47")
    }

    func testWebhookModelsDefaultsAndCodable() throws {
        let header = WebhookHeader(key: "Authorization", value: "Bearer token")
        XCTAssertFalse(header.id.uuidString.isEmpty)

        let defaultsConfig = WebhookConfig()
        XCTAssertFalse(defaultsConfig.enabled)
        XCTAssertEqual(defaultsConfig.urlString, "")
        XCTAssertEqual(defaultsConfig.headers, [])
        XCTAssertEqual(defaultsConfig.intervalSeconds, 60)
        XCTAssertTrue(defaultsConfig.includeWeather)
        XCTAssertFalse(defaultsConfig.keepScreenOn)

        var config = defaultsConfig
        config.enabled = true
        config.urlString = "https://example.com/hook"
        config.headers = [header]
        let data = try JSONEncoder().encode(config)
        let roundTrip = try JSONDecoder().decode(WebhookConfig.self, from: data)
        XCTAssertEqual(config, roundTrip)

        let log = WebhookLog(statusCode: 200, durationMs: 123, summary: "ok", success: true, urlString: "https://example.com/hook")
        let logData = try JSONEncoder().encode(log)
        XCTAssertEqual(try JSONDecoder().decode(WebhookLog.self, from: logData), log)
    }

    func testWebhookPayloadWithAndWithoutWeather() throws {
        let reading = SensorReading(
            deviceKey: "A4:C1:38:00:00:01", macAddress: "A4:C1:38:00:00:01",
            name: "客厅传感器", protocolName: "PVVX",
            temperatureC: 23.5, humidityPercent: 48.2, batteryPercent: 88, batteryMv: 2950,
            counter: 1, flags: 0, rawHex: "AABB", timestamp: Date(timeIntervalSince1970: 1_700_000_000), rssi: -62
        )
        let device = SensorDevice(
            deviceKey: "A4:C1:38:00:00:01", name: "客厅传感器", customName: "客厅温度",
            room: "客厅", protocolName: "PVVX", peripheralID: "UUID-1",
            macAddress: "A4:C1:38:00:00:01", pinned: true, isPrimary: true,
            lastReading: reading, lastRawHex: ""
        )
        let now = Date(timeIntervalSince1970: 1_700_000_100)
        let data = try WebhookPayloadBuilder.makeJSON(devices: [device], weather: nil, now: now)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(root["deviceCount"] as? Int, 1)
        XCTAssertEqual(root["timestamp"] as? String, ISO8601DateFormatter().string(from: now))
        XCTAssertNil(root["outdoorWeather"])

        let devices = try XCTUnwrap(root["devices"] as? [[String: Any]])
        let first = try XCTUnwrap(devices.first)
        XCTAssertEqual(first["name"] as? String, "客厅温度")
        XCTAssertEqual(first["room"] as? String, "客厅")
        XCTAssertEqual(first["mac"] as? String, "A4:C1:38:00:00:01")
        XCTAssertEqual(first["deviceKey"] as? String, "A4:C1:38:00:00:01")
        XCTAssertEqual(first["protocol"] as? String, "PVVX")
        XCTAssertEqual(try XCTUnwrap(first["temperatureC"] as? Double), 23.5, accuracy: 0.001)
        XCTAssertEqual(first["batteryPercent"] as? Int, 88)
        XCTAssertEqual(first["rssi"] as? Int, -62)
        XCTAssertNotNil(first["updatedAt"] as? String)

        let weather = OutdoorWeather(
            cityName: "演示城市", temperatureC: 18.6, humidityPercent: 42, apparentTemperatureC: 19.2,
            description: "晴", symbolName: "sun.max.fill", maxTemperatureC: 24, minTemperatureC: 11.5,
            latitude: 39.9, longitude: 116.4, timestamp: now
        )
        let withWeather = try WebhookPayloadBuilder.makeJSON(devices: [device], weather: weather, now: now)
        let weatherRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: withWeather) as? [String: Any])
        let weatherDict = try XCTUnwrap(weatherRoot["outdoorWeather"] as? [String: Any])
        XCTAssertEqual(weatherDict["cityName"] as? String, "演示城市")
        XCTAssertEqual(try XCTUnwrap(weatherDict["temperatureC"] as? Double), 18.6, accuracy: 0.001)
        XCTAssertEqual(weatherDict["description"] as? String, "晴")
        XCTAssertNotNil(weatherDict["timestamp"] as? String)
    }

    func testWebhookPayloadNonfiniteAndMissingReadingAreSafe() throws {
        let reading = SensorReading(
            deviceKey: "key1", macAddress: "", name: "无MAC设备", protocolName: "ATC",
            temperatureC: Double.nan, humidityPercent: Double.infinity, batteryPercent: 50, batteryMv: 2600,
            counter: 0, flags: 0, rawHex: "", rssi: -80
        )
        let device = SensorDevice(
            deviceKey: "key1", name: "无MAC设备", customName: nil,
            room: "卧室", protocolName: "ATC", peripheralID: "PERIPH-1",
            macAddress: "", pinned: false, isPrimary: false,
            lastReading: reading, lastRawHex: ""
        )
        let weather = OutdoorWeather(
            cityName: "异常", temperatureC: Double.infinity, humidityPercent: 30,
            apparentTemperatureC: 10, description: "晴", symbolName: "sun.max.fill",
            maxTemperatureC: 20, minTemperatureC: 5, latitude: 0, longitude: 0
        )
        let data = try WebhookPayloadBuilder.makeJSON(devices: [device], weather: weather)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let first = try XCTUnwrap((root["devices"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["mac"] as? String, "PERIPH-1")
        XCTAssertTrue(first["temperatureC"] is NSNull)
        XCTAssertTrue(first["humidityPercent"] is NSNull)
        XCTAssertEqual(first["batteryPercent"] as? Int, 50)

        let weatherDict = try XCTUnwrap(root["outdoorWeather"] as? [String: Any])
        XCTAssertTrue(weatherDict["temperatureC"] is NSNull)

        let noReading = SensorDevice(
            deviceKey: "key2", name: "未上报", customName: nil, room: "书房", protocolName: "BTHome",
            peripheralID: "", macAddress: "", pinned: false, isPrimary: false,
            lastReading: nil, lastRawHex: ""
        )
        let noReadingData = try WebhookPayloadBuilder.makeJSON(devices: [noReading], weather: nil)
        let noReadingRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: noReadingData) as? [String: Any])
        let item = try XCTUnwrap((noReadingRoot["devices"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["mac"] as? String, "key2")
        XCTAssertTrue(item["temperatureC"] is NSNull)
        XCTAssertTrue(item["updatedAt"] is NSNull)
    }
}
