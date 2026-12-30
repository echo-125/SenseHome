import XCTest
@testable import SenseHome

final class BTHomeSplitPacketMergeTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "SenseHomeTests.BTHomeSplit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testRealSplitPacketsMergeWithoutZeroOrDirtyHistory() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let packetA = try XCTUnwrap(HexCodec.data(from: "40 00 E7 01 64 02 BF 06 03 F3 1E"))
        let packetB = try XCTUnwrap(HexCodec.data(from: "40 00 E8 0C C7 12"))
        let decoder = BTHomeV2Decoder()

        let readingA = try decoder.decode(data: packetA, serviceUUID: "FCD2", fallbackID: "CB-SPLIT")
        let tempA = try XCTUnwrap(readingA.temperatureC)
        let humA = try XCTUnwrap(readingA.humidityPercent)
        XCTAssertEqual(tempA, 17.27, accuracy: 0.0001)
        XCTAssertEqual(humA, 79.23, accuracy: 0.0001)
        XCTAssertEqual(readingA.batteryPercent, 100)
        XCTAssertNil(readingA.batteryMv)
        XCTAssertEqual(readingA.counter, 231)

        let readingB = try decoder.decode(data: packetB, serviceUUID: "FCD2", fallbackID: "CB-SPLIT")
        XCTAssertEqual(readingB.batteryMv, 4807)
        XCTAssertNil(readingB.temperatureC)
        XCTAssertNil(readingB.humidityPercent)
        XCTAssertNil(readingB.batteryPercent)
        XCTAssertEqual(readingB.counter, 232)

        let store = DeviceStore(defaults: defaults)
        let key = store.upsert(reading: readingA, rssi: -55)
        XCTAssertEqual(key, "CB-SPLIT")
        XCTAssertEqual(store.history[key]?.count, 1)

        store.upsert(reading: readingB, rssi: -50)
        let device = try XCTUnwrap(store.device(withKey: key))
        let merged = try XCTUnwrap(device.lastReading)
        XCTAssertEqual(merged.temperatureC ?? .nan, 17.27, accuracy: 0.0001)
        XCTAssertEqual(merged.humidityPercent ?? .nan, 79.23, accuracy: 0.0001)
        XCTAssertEqual(merged.batteryPercent, 100)
        XCTAssertEqual(merged.batteryMv, 4807)
        XCTAssertEqual(merged.rssi, -50)
        XCTAssertEqual(store.history[key]?.count, 1, "Voltage-only packet must not append history")

        let samples = try XCTUnwrap(store.history[key])
        XCTAssertFalse(samples.contains { $0.temperatureC == 0.0 && $0.humidityPercent == 0.0 })
        XCTAssertEqual(samples[0].temperatureC, 17.27, accuracy: 0.0001)
        XCTAssertEqual(samples[0].humidityPercent, 79.23, accuracy: 0.0001)
        XCTAssertNil(samples[0].batteryMv)
    }

    func testVoltagePacketFirstThenEnvironmentPacket() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let packetA = try XCTUnwrap(HexCodec.data(from: "4000E7016402BF0603F31E"))
        let packetB = try XCTUnwrap(HexCodec.data(from: "4000E80CC712"))
        let decoder = BTHomeV2Decoder()
        let readingA = try decoder.decode(data: packetA, serviceUUID: "FCD2", fallbackID: "CB-ORDER")
        let readingB = try decoder.decode(data: packetB, serviceUUID: "FCD2", fallbackID: "CB-ORDER")

        let store = DeviceStore(defaults: defaults)
        store.upsert(reading: readingB, rssi: -60)
        XCTAssertNil(store.device(withKey: "CB-ORDER")?.lastReading?.temperatureC)
        XCTAssertNil(store.device(withKey: "CB-ORDER")?.lastReading?.humidityPercent)
        XCTAssertTrue((store.history["CB-ORDER"] ?? []).isEmpty, "Voltage-only first packet must not create 0/0 history")

        store.upsert(reading: readingA, rssi: -54)
        let merged = try XCTUnwrap(store.device(withKey: "CB-ORDER")?.lastReading)
        XCTAssertEqual(merged.temperatureC ?? .nan, 17.27, accuracy: 0.0001)
        XCTAssertEqual(merged.humidityPercent ?? .nan, 79.23, accuracy: 0.0001)
        XCTAssertEqual(merged.batteryPercent, 100)
        XCTAssertEqual(merged.batteryMv, 4807)
        let samples = try XCTUnwrap(store.history["CB-ORDER"])
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples[0].temperatureC, 17.27, accuracy: 0.0001)
        XCTAssertEqual(samples[0].humidityPercent, 79.23, accuracy: 0.0001)
        XCTAssertFalse(samples.contains { $0.temperatureC == 0.0 && $0.humidityPercent == 0.0 })
    }

    func testFieldLevelMergePreservesExtendedFields() {
        let base = SensorReading(deviceKey: "k", macAddress: "", name: "BTHome", protocolName: "BTHome",
                                 temperatureC: 23.45, humidityPercent: 56.2, batteryPercent: 85,
                                 batteryMv: nil, pressureHpa: 1013.2, co2Ppm: 420,
                                 motionDetected: true, windowOpen: false, counter: 10, flags: 0x40,
                                 rawHex: "A", timestamp: Date(timeIntervalSince1970: 100), rssi: -50)
        let voltageOnly = SensorReading(deviceKey: "k", macAddress: "", name: "BTHome", protocolName: "BTHome",
                                        temperatureC: nil, humidityPercent: nil, batteryPercent: nil,
                                        batteryMv: 4807, counter: 11, flags: 0x40, rawHex: "B",
                                        timestamp: Date(timeIntervalSince1970: 110), rssi: -49)
        let merged = base.merging(voltageOnly)
        XCTAssertEqual(merged.temperatureC ?? .nan, 23.45, accuracy: 0.0001)
        XCTAssertEqual(merged.humidityPercent ?? .nan, 56.2, accuracy: 0.0001)
        XCTAssertEqual(merged.batteryPercent, 85)
        XCTAssertEqual(merged.batteryMv, 4807)
        XCTAssertEqual(merged.pressureHpa ?? .nan, 1013.2, accuracy: 0.0001)
        XCTAssertEqual(merged.co2Ppm, 420)
        XCTAssertEqual(merged.motionDetected, true)
        XCTAssertEqual(merged.windowOpen, false)
        XCTAssertEqual(merged.rssi, -49)
        XCTAssertEqual(merged.timestamp, Date(timeIntervalSince1970: 110))
    }
}
