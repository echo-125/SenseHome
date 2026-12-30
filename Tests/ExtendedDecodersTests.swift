import XCTest
@testable import SenseHome

final class ExtendedDecodersTests: XCTestCase {
    private func data(_ hex: String) -> Data {
        guard let value = HexCodec.data(from: hex) else {
            XCTFail("Invalid hex \(hex)")
            return Data()
        }
        return value
    }

    func testBTHomeExtendedFields() throws {
        let packet = data("4002290903F4150155000704CD8B01053930000D120012A40113230021012D000CB80B")
        let reading = try BTHomeV2Decoder().decode(data: packet, serviceUUID: "FCD2", fallbackID: "CB-EXT")
        XCTAssertEqual(reading.deviceKey, "CB-EXT")
        XCTAssertEqual(reading.batteryPercent, 85)
        XCTAssertEqual(reading.counter, 7)
        XCTAssertEqual(reading.temperatureC ?? .nan, 23.45, accuracy: 0.0001)
        XCTAssertEqual(reading.humidityPercent ?? .nan, 56.2, accuracy: 0.0001)
        XCTAssertEqual(reading.batteryMv, 3000)
        XCTAssertEqual(reading.pressureHpa ?? .nan, 1013.25, accuracy: 0.001)
        XCTAssertEqual(reading.illuminanceLux ?? .nan, 123.45, accuracy: 0.001)
        XCTAssertEqual(reading.pm25UgM3, 18)
        XCTAssertEqual(reading.co2Ppm, 420)
        XCTAssertEqual(reading.tvocUgM3, 35)
        XCTAssertEqual(reading.motionDetected, true)
        XCTAssertEqual(reading.windowOpen, false)

        let plain = try BTHomeV2Decoder().decode(data: data("400007015502290903F4150CB80B"), serviceUUID: "FCD2", fallbackID: "CB-PLAIN")
        XCTAssertNil(plain.pressureHpa)
        XCTAssertNil(plain.illuminanceLux)
        XCTAssertNil(plain.co2Ppm)
        XCTAssertNil(plain.tvocUgM3)
        XCTAssertNil(plain.pm25UgM3)
        XCTAssertNil(plain.motionDetected)
        XCTAssertNil(plain.windowOpen)

        let registry = DecoderRegistry(defaults: UserDefaults(suiteName: "SenseHomeTests.Ext.\(UUID().uuidString)")!)
        let routed = try XCTUnwrap(registry.decode(serviceData: ["FCD2": packet], localName: nil, peripheralID: "CB-EXT", rssi: -60))
        XCTAssertEqual(routed.protocolName, "BTHome")
        XCTAssertEqual(routed.co2Ppm, 420)
        XCTAssertEqual(routed.rssi, -60)
    }

    func testMiBeaconUnencryptedAndEncrypted() throws {
        let decoder = MiBeaconDecoder()
        let packet = data("70005B050166554433221120AABB041002EA0006100237020A1001580D100485FF2B02")
        let reading = try decoder.decode(data: packet, serviceUUID: "FE95", fallbackID: "CB-MI")
        XCTAssertEqual(reading.macAddress, "11:22:33:44:55:66")
        XCTAssertEqual(reading.deviceKey, "11:22:33:44:55:66")
        XCTAssertEqual(reading.protocolName, "MiBeacon")
        XCTAssertEqual(reading.counter, 1)
        XCTAssertEqual(reading.temperatureC ?? .nan, -12.3, accuracy: 0.0001)
        XCTAssertEqual(reading.humidityPercent ?? .nan, 55.5, accuracy: 0.0001)
        XCTAssertEqual(reading.batteryPercent, 88)
        XCTAssertNil(reading.batteryMv)

        let noMac = try decoder.decode(data: data("40005B0502041002EA000A10014D"), serviceUUID: "FE95", fallbackID: "CB-MI-NOMAC")
        XCTAssertEqual(noMac.macAddress, "")
        XCTAssertEqual(noMac.deviceKey, "CB-MI-NOMAC")
        XCTAssertEqual(noMac.temperatureC ?? .nan, 23.4, accuracy: 0.0001)
        XCTAssertEqual(noMac.batteryPercent, 77)
        XCTAssertNil(noMac.humidityPercent)

        let encrypted = try decoder.decode(data: data("080001020304"), serviceUUID: "FE95", fallbackID: "CB-MI-ENC")
        XCTAssertTrue(encrypted.isEncrypted)
        XCTAssertEqual(encrypted.deviceKey, "CB-MI-ENC")
        XCTAssertNil(encrypted.temperatureC)
        XCTAssertNil(encrypted.humidityPercent)
        XCTAssertNil(encrypted.batteryPercent)
        XCTAssertNil(encrypted.batteryMv)

        XCTAssertTrue(decoder.canDecode(serviceData: ["0xfe95": packet], localName: nil))
        XCTAssertFalse(decoder.canDecode(serviceData: ["FE95": Data([0x00])], localName: nil))
    }

    func testQingpingDecodingAndTruncatedSafety() throws {
        let decoder = QingpingDecoder()
        let packet = data("AABBFFEEDDCCBBAA0104EA003702020158070294271302E001")
        let reading = try decoder.decode(data: packet, serviceUUID: "FDCD", fallbackID: "CB-QP")
        XCTAssertEqual(reading.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(reading.deviceKey, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(reading.protocolName, "Qingping")
        XCTAssertEqual(reading.temperatureC ?? .nan, 23.4, accuracy: 0.0001)
        XCTAssertEqual(reading.humidityPercent ?? .nan, 56.7, accuracy: 0.0001)
        XCTAssertEqual(reading.batteryPercent, 88)
        XCTAssertEqual(reading.pressureHpa ?? .nan, 1013.2, accuracy: 0.001)
        XCTAssertEqual(reading.co2Ppm, 480)
        XCTAssertNil(reading.batteryMv)

        let partial = try decoder.decode(data: data("AABBFFEEDDCCBBAA0201570702FF"), serviceUUID: "FDCD", fallbackID: "CB-QP")
        XCTAssertEqual(partial.batteryPercent, 87)
        XCTAssertNil(partial.temperatureC)
        XCTAssertNil(partial.humidityPercent)
        XCTAssertNil(partial.pressureHpa)
        XCTAssertTrue(decoder.canDecode(serviceData: ["fdcd": packet], localName: nil))
        XCTAssertThrowsError(try decoder.decode(data: Data([0xAA, 0xBB]), serviceUUID: "FDCD", fallbackID: "X"))
    }

    func testSwitchBotDecoding() throws {
        let decoder = SwitchBotDecoder()
        let positive = try decoder.decode(data: data("540064359737"), serviceUUID: "FD3D", fallbackID: "CB-SW")
        XCTAssertEqual(positive.protocolName, "SwitchBot")
        XCTAssertEqual(positive.deviceKey, "CB-SW")
        XCTAssertEqual(positive.batteryPercent, 100)
        XCTAssertEqual(positive.temperatureC ?? .nan, 23.5, accuracy: 0.0001)
        XCTAssertEqual(positive.humidityPercent ?? .nan, 55, accuracy: 0.0001)

        let negative = try decoder.decode(data: data("540064351737"), serviceUUID: "FD3D", fallbackID: "CB-SW")
        XCTAssertEqual(negative.temperatureC ?? .nan, -23.5, accuracy: 0.0001)
        XCTAssertEqual(negative.humidityPercent ?? .nan, 55, accuracy: 0.0001)

        XCTAssertTrue(decoder.canDecode(serviceData: ["FD3D": data("69005012812D")], localName: nil))
        XCTAssertTrue(decoder.canDecode(serviceData: ["FD3D": data("77005012812D")], localName: nil))
        XCTAssertFalse(decoder.canDecode(serviceData: ["FD3D": data("55005012812D")], localName: nil))
        XCTAssertFalse(decoder.canDecode(serviceData: ["FD3D": data("54006435")], localName: nil))
        XCTAssertThrowsError(try decoder.decode(data: data("55005012812D"), serviceUUID: "FD3D", fallbackID: "X"))
    }

    func testRegistryContainsAllBuiltinProtocols() throws {
        let defaults = UserDefaults(suiteName: "SenseHomeTests.RegistryAll.\(UUID().uuidString)")!
        let registry = DecoderRegistry(defaults: defaults)
        let samples: [(String, String, String)] = [
            ("181A", "FFEEDDCCBBAA2909F415A40B550701", "PVVX"),
            ("181A", "A4C138AACC7800EA385C0BC409", "ATC"),
            ("FCD2", "400007015502290903F4150CB80B", "BTHome"),
            ("FE95", "70005B050166554433221120AABB041002EA0006100237020A1001580D100485FF2B02", "MiBeacon"),
            ("FDCD", "AABBFFEEDDCCBBAA0104EA003702020158070294271302E001", "Qingping"),
            ("FD3D", "540064359737", "SwitchBot")
        ]
        for (uuid, hex, expected) in samples {
            let reading = try XCTUnwrap(registry.decode(serviceData: [uuid: data(hex)], localName: nil, peripheralID: "CB-ALL", rssi: -70))
            XCTAssertEqual(reading.protocolName, expected)
            XCTAssertEqual(reading.rssi, -70)
        }
    }
}
