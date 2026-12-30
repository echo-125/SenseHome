import XCTest
@testable import SenseHome

final class CoreIntegrationTests: XCTestCase {
    func testSnapshotStoreRoundTripWithFallback() throws {
        let snapshot = WidgetSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            primary: WidgetSensorSummary(deviceKey: "primary", name: "主传感器", room: "客厅", temperatureC: 23.4, humidityPercent: 56.2, batteryPercent: 88),
            rooms: [WidgetSensorSummary(deviceKey: "room2", name: "卧室传感器", room: "卧室", temperatureC: 21.1, humidityPercent: 50.0, batteryPercent: 80)],
            weather: OutdoorWeatherSnapshot(temperatureC: 18.5, humidityPercent: 40, description: "晴", symbolName: "sun.max.fill", cityName: "测试市", maxTemperatureC: 25, minTemperatureC: 10, timestamp: Date(timeIntervalSince1970: 1_700_000_000))
        )
        XCTAssertTrue(SnapshotStore.save(snapshot))
        let loaded = try XCTUnwrap(SnapshotStore.load())
        XCTAssertEqual(loaded.primary?.temperatureC ?? 0, 23.4, accuracy: 0.001)
        XCTAssertEqual(loaded.primary?.humidityPercent ?? 0, 56.2, accuracy: 0.001)
        XCTAssertEqual(loaded.rooms.first?.room, "卧室")
        XCTAssertEqual(loaded.weather?.description, "晴")
    }

    func testHexCodecAndDeviceCSV() throws {
        XCTAssertEqual(HexCodec.data(from: "AA BB:CC-01")?.count, 4)
        XCTAssertNil(HexCodec.data(from: "ABC"))
        XCTAssertNil(HexCodec.data(from: "GG"))

        let device = SensorDevice(deviceKey: "A4:C1:38:00:00:78", name: "测试", customName: nil, room: "书房",
                                  protocolName: "ATC", peripheralID: "UUID-TEST", macAddress: "A4:C1:38:00:00:78",
                                  pinned: false, isPrimary: false, lastReading: nil, lastRawHex: "")
        let samples = [HistorySample(timestamp: Date(timeIntervalSince1970: 1_700_000_000), temperatureC: 23.45, humidityPercent: 56.2, batteryMv: 2999)]
        let store = DeviceStore()
        let url = try XCTUnwrap(store.exportCSV(device: device, samples: samples))
        defer { try? FileManager.default.removeItem(at: url) }
        let csv = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(csv.hasPrefix("timestamp,temperature_c,humidity_percent,battery_mv"))
        XCTAssertTrue(csv.contains("23.45,56.20,2999"))
    }

    func testHighVoltageBoundaryAndComfortLabels() {
        XCTAssertEqual(ComfortStatus.evaluate(temp: 16, humidity: 50).word, "偏冷")
        XCTAssertEqual(ComfortStatus.evaluate(temp: 23, humidity: 50).word, "舒适")
        XCTAssertEqual(ComfortStatus.evaluate(temp: 31, humidity: 50).word, "偏热")
        XCTAssertEqual(ComfortStatus.evaluate(temp: 23, humidity: 20).word, "偏干")
        XCTAssertEqual(ComfortStatus.evaluate(temp: 23, humidity: 80).word, "偏湿")
        XCTAssertTrue(deltaSummary(indoor: 23.6, outdoor: 19.4).contains("4.2"))
    }
}
