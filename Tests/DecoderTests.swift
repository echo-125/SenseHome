import XCTest
@testable import SenseHome

final class DecoderTests: XCTestCase {

    private func makeData(_ hex: String) -> Data {
        guard let data = HexCodec.data(from: hex) else {
            XCTFail("Invalid hex string: \(hex)")
            return Data()
        }
        return data
    }

    // MARK: - UUID normalization

    func testUUIDNormalizationFormats() {
        let decoder = PVVXDecoder()
        let data = makeData("FFEEDDCCBBAA2909F415A40B550701")
        for key in ["181A", "0x181a", "0X181A", "0000181A-0000-1000-8000-00805F9B34FB"] {
            XCTAssertTrue(decoder.canDecode(serviceData: [key: data], localName: nil), "key \(key) should match")
        }
        XCTAssertFalse(decoder.canDecode(serviceData: ["FCD2": data], localName: nil))
    }

    // MARK: - PVVX

    func testPVVXVector() throws {
        let data = makeData("FFEEDDCCBBAA2909F415A40B550701")
        let reading = try PVVXDecoder().decode(data: data, serviceUUID: "181A", fallbackID: "CB-UUID")
        XCTAssertEqual(reading.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(reading.deviceKey, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(try XCTUnwrap(reading.temperatureC), 23.45, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reading.humidityPercent), 56.2, accuracy: 0.0001)
        XCTAssertEqual(reading.batteryPercent, 85)
        XCTAssertEqual(reading.batteryMv, 2980)
        XCTAssertNil(reading.pressureHpa)
        XCTAssertNil(reading.illuminanceLux)
        XCTAssertNil(reading.co2Ppm)
        XCTAssertNil(reading.tvocUgM3)
        XCTAssertNil(reading.pm25UgM3)
        XCTAssertNil(reading.motionDetected)
        XCTAssertNil(reading.windowOpen)
        XCTAssertEqual(reading.counter, 7)
        XCTAssertEqual(reading.flags, 1)
        XCTAssertEqual(reading.protocolName, "PVVX")
        XCTAssertFalse(reading.rawHex.isEmpty)
    }

    func testPVVXNegativeTempAndShortLength() throws {
        var bytes = Array(makeData("FFEEDDCCBBAA2909F415A40B550701"))
        // -1250 * 0.01 = -12.50 C -> Int16 0xFB1E -> LE 1E FB
        bytes[6] = 0x1E
        bytes[7] = 0xFB
        let neg = try PVVXDecoder().decode(data: Data(bytes), serviceUUID: "0x181A", fallbackID: "X")
        XCTAssertEqual(try XCTUnwrap(neg.temperatureC), -12.5, accuracy: 0.0001)

        let decoder = PVVXDecoder()
        for length in [0, 10, 14] {
            let short = dataPrefix(bytes, length)
            XCTAssertThrowsError(try decoder.decode(data: short, serviceUUID: "181A", fallbackID: "X")) { error in
                guard case SensorError.invalidLength = error else {
                    return XCTFail("Expected invalidLength, got \(error)")
                }
            }
            XCTAssertFalse(decoder.canDecode(serviceData: ["181A": short], localName: nil))
        }
    }

    // MARK: - ATC

    func testATCVectorAndStrictLength() throws {
        let decoder = ATC1441Decoder()
        let data = makeData("A4C138AACC7800EA385C0BC409")
        let reading = try decoder.decode(data: data, serviceUUID: "181A", fallbackID: "CB-UUID")
        XCTAssertEqual(reading.macAddress, "A4:C1:38:AA:CC:78")
        XCTAssertEqual(reading.deviceKey, "A4:C1:38:AA:CC:78")
        XCTAssertEqual(try XCTUnwrap(reading.temperatureC), 23.4, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reading.humidityPercent), 56, accuracy: 0.0001)
        XCTAssertEqual(reading.batteryPercent, 92)
        XCTAssertEqual(reading.batteryMv, 3012)
        XCTAssertNil(reading.pressureHpa)
        XCTAssertNil(reading.co2Ppm)
        XCTAssertEqual(reading.counter, 9)
        XCTAssertEqual(reading.flags, 0)
        XCTAssertEqual(reading.protocolName, "ATC")

        let bytes = Array(data)
        for length in [12, 14] {
            let source = length == 14 ? bytes + [0x00] : bytes
            let payload = Data(source.prefix(length))
            XCTAssertEqual(payload.count, length)
            XCTAssertThrowsError(try decoder.decode(data: payload, serviceUUID: "181A", fallbackID: "X"))
        }
        XCTAssertFalse(decoder.canDecode(serviceData: ["181A": dataPrefix(bytes, 12)], localName: nil))
        XCTAssertFalse(decoder.canDecode(serviceData: ["181A": dataPrefix(bytes + [0x00], 14)], localName: nil))
        XCTAssertTrue(decoder.canDecode(serviceData: ["181A": data], localName: nil))

        var negBytes = bytes
        // -123 * 0.1 = -12.3 C -> Int16 -123 = 0xFF85 -> BE FF 85
        negBytes[6] = 0xFF
        negBytes[7] = 0x85
        let neg = try decoder.decode(data: Data(negBytes), serviceUUID: "181A", fallbackID: "X")
        XCTAssertEqual(try XCTUnwrap(neg.temperatureC), -12.3, accuracy: 0.0001)
    }

    // MARK: - BTHome v2

    func testBTHomeVector() throws {
        let data = makeData("400007015502290903F4150CB80B")
        let decoder = BTHomeV2Decoder()
        let reading = try decoder.decode(data: data, serviceUUID: "FCD2", fallbackID: "CB-UUID-1234")
        XCTAssertEqual(reading.counter, 7)
        XCTAssertEqual(reading.batteryPercent, 85)
        XCTAssertEqual(try XCTUnwrap(reading.temperatureC), 23.45, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reading.humidityPercent), 56.2, accuracy: 0.0001)
        XCTAssertEqual(reading.batteryMv, 3000)
        XCTAssertNil(reading.pressureHpa)
        XCTAssertNil(reading.illuminanceLux)
        XCTAssertNil(reading.co2Ppm)
        XCTAssertNil(reading.tvocUgM3)
        XCTAssertNil(reading.pm25UgM3)
        XCTAssertNil(reading.motionDetected)
        XCTAssertNil(reading.windowOpen)
        XCTAssertEqual(reading.deviceKey, "CB-UUID-1234")
        XCTAssertEqual(reading.protocolName, "BTHome")
        XCTAssertEqual(reading.name, "BTHome")
        XCTAssertFalse(reading.isEncrypted)
        XCTAssertTrue(decoder.canDecode(serviceData: ["FCD2": data], localName: nil))
        XCTAssertTrue(decoder.canDecode(serviceData: ["0xfcd2": data], localName: nil))

        let named = try decoder.decode(data: data, serviceUUID: "FCD2", fallbackID: "CB-UUID-1234", localName: "RoomSensor")
        XCTAssertEqual(named.name, "RoomSensor")
    }

    func testBTHomeAlternateScalesUnknownTruncatedVersionAndEncrypted() throws {
        let decoder = BTHomeV2Decoder()

        // 0x45 temp Int16LE * 0.1 (-12.3 C -> -123 = 0xFF85 -> LE 85 FF), 0x2E humidity UInt8 (42)
        let alt = try decoder.decode(data: makeData("404585FF2E2A"), serviceUUID: "FCD2", fallbackID: "F1")
        XCTAssertEqual(try XCTUnwrap(alt.temperatureC), -12.3, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(alt.humidityPercent), 42, accuracy: 0.0001)
        XCTAssertNil(alt.batteryPercent)
        XCTAssertNil(alt.batteryMv)
        XCTAssertEqual(alt.counter, 0)
        XCTAssertNil(alt.pressureHpa)

        // Known counter followed by unknown object ID 0xEE (not in dictionary) -> safe break
        let unknown = try decoder.decode(data: makeData("400007EE0102"), serviceUUID: "FCD2", fallbackID: "F1")
        XCTAssertEqual(unknown.counter, 7)
        XCTAssertNil(unknown.batteryPercent)
        XCTAssertNil(unknown.temperatureC)
        XCTAssertNil(unknown.humidityPercent)
        XCTAssertNil(unknown.batteryMv)

        // Battery 7 followed by unknown object 0x29 -> safe break, nothing defaulted to zero
        let truncated = try decoder.decode(data: makeData("40010729"), serviceUUID: "FCD2", fallbackID: "F1")
        XCTAssertEqual(truncated.batteryPercent, 7)
        XCTAssertNil(truncated.temperatureC)
        XCTAssertNil(truncated.humidityPercent)
        XCTAssertNil(truncated.batteryMv)
        XCTAssertNil(truncated.pressureHpa)

        // Known temperature object 0x02 claims 2 bytes but only 1 remains -> safe break
        let truncatedTemp = try decoder.decode(data: makeData("40010702BF"), serviceUUID: "FCD2", fallbackID: "F1")
        XCTAssertEqual(truncatedTemp.batteryPercent, 7)
        XCTAssertNil(truncatedTemp.temperatureC)
        XCTAssertNil(truncatedTemp.humidityPercent)
        XCTAssertNil(truncatedTemp.batteryMv)

        // Non-v2 header throws unsupportedVersion
        XCTAssertThrowsError(try decoder.decode(data: makeData("00070155"), serviceUUID: "FCD2", fallbackID: "F1")) { error in
            guard case SensorError.unsupportedVersion = error else {
                return XCTFail("Expected unsupportedVersion, got \(error)")
            }
        }
        XCTAssertThrowsError(try decoder.decode(data: makeData("20070155"), serviceUUID: "FCD2", fallbackID: "F1"))

        // Encrypted header 0x41 returns isEncrypted with every metric nil
        let encrypted = try decoder.decode(data: makeData("41DEADBEEF"), serviceUUID: "FCD2", fallbackID: "CB-ENC")
        XCTAssertTrue(encrypted.isEncrypted)
        XCTAssertEqual(encrypted.flags, 0x41)
        XCTAssertEqual(encrypted.deviceKey, "CB-ENC")
        XCTAssertEqual(encrypted.macAddress, "")
        XCTAssertEqual(encrypted.name, "BTHome")
        XCTAssertEqual(encrypted.counter, 0)
        XCTAssertNil(encrypted.temperatureC)
        XCTAssertNil(encrypted.humidityPercent)
        XCTAssertNil(encrypted.batteryPercent)
        XCTAssertNil(encrypted.batteryMv)
        XCTAssertNil(encrypted.pressureHpa)
        XCTAssertNil(encrypted.illuminanceLux)
        XCTAssertNil(encrypted.co2Ppm)
        XCTAssertNil(encrypted.tvocUgM3)
        XCTAssertNil(encrypted.pm25UgM3)
        XCTAssertNil(encrypted.motionDetected)
        XCTAssertNil(encrypted.windowOpen)

        // Encrypted payload with localName keeps the advertised name
        let encryptedNamed = try decoder.decode(data: makeData("41DEADBEEF"), serviceUUID: "FCD2", fallbackID: "CB-ENC", localName: "EncSensor")
        XCTAssertEqual(encryptedNamed.name, "EncSensor")
        XCTAssertTrue(encryptedNamed.isEncrypted)
    }

    // MARK: - Custom field types and rules

    func testCustomFieldTypesAndByteCounts() {
        let data = makeData("80FF018501")
        XCTAssertEqual(CustomFieldType.allCases.count, 6)
        XCTAssertEqual(CustomFieldType.Int8.byteCount, 1)
        XCTAssertEqual(CustomFieldType.UInt8.byteCount, 1)
        XCTAssertEqual(CustomFieldType.Int16LE.byteCount, 2)
        XCTAssertEqual(CustomFieldType.Int16BE.byteCount, 2)
        XCTAssertEqual(CustomFieldType.UInt16LE.byteCount, 2)
        XCTAssertEqual(CustomFieldType.UInt16BE.byteCount, 2)

        XCTAssertEqual(CustomFieldType.Int8.read(data: data, offset: 0), -128)
        XCTAssertEqual(CustomFieldType.Int8.read(data: data, offset: 2), 1)
        XCTAssertEqual(CustomFieldType.UInt8.read(data: data, offset: 1), 255)
        XCTAssertEqual(CustomFieldType.Int16BE.read(data: data, offset: 2), 0x0185)
        XCTAssertEqual(CustomFieldType.Int16LE.read(data: data, offset: 3), 0x0185)
        XCTAssertEqual(CustomFieldType.UInt16LE.read(data: data, offset: 1), 0x01FF)
        XCTAssertEqual(CustomFieldType.UInt16BE.read(data: data, offset: 2), 0x0185)

        XCTAssertNil(CustomFieldType.Int16BE.read(data: data, offset: 4))
        XCTAssertNil(CustomFieldType.Int16LE.read(data: data, offset: -1))
        XCTAssertNil(CustomFieldType.UInt8.read(data: data, offset: 5))
        XCTAssertNil(CustomFieldType.UInt8.read(data: Data(), offset: 0))
    }

    func testCustomRuleDecoderScalesBiasAndMatchers() throws {
        // Layout: temp Int16BE @0 (00 FA = 250), humidity UInt16LE @2 (64 00 = 100), battery UInt8 @4 (58 = 88), voltage UInt16LE @5 (C2 0B = 3010)
        var rule = CustomDecoderRule(
            name: "温室计",
            serviceUUID: "0xFFF0",
            namePrefix: "GreenHouse",
            minLength: 7,
            temperature: CustomFieldRule(offset: 0, type: .Int16BE, scale: 0.1, bias: 1.0),
            humidity: CustomFieldRule(offset: 2, type: .UInt16LE, scale: 0.5, bias: 2.0),
            battery: CustomFieldRule(offset: 4, type: .UInt8, scale: 1.0, bias: 0),
            voltage: CustomFieldRule(offset: 5, type: .UInt16LE, scale: 1.0, bias: -10)
        )
        let payload = makeData("00FA640058C20B")
        let decoder = CustomRuleDecoder(rule: rule)
        let reading = try decoder.decode(data: payload, serviceUUID: "FFF0", fallbackID: "DEV-1")
        XCTAssertEqual(try XCTUnwrap(reading.temperatureC), 26, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reading.humidityPercent), 52, accuracy: 0.0001)
        XCTAssertEqual(reading.batteryPercent, 88)
        XCTAssertEqual(reading.batteryMv, 3000)
        XCTAssertNil(reading.co2Ppm)
        XCTAssertNil(reading.motionDetected)
        XCTAssertEqual(reading.deviceKey, "DEV-1")
        XCTAssertEqual(reading.macAddress, "")
        XCTAssertEqual(reading.protocolName, "自定义")
        XCTAssertEqual(reading.counter, 0)

        XCTAssertTrue(decoder.canDecode(serviceData: ["FFF0": payload], localName: nil))
        XCTAssertTrue(decoder.canDecode(serviceData: ["0xfff0": payload], localName: nil))
        XCTAssertTrue(decoder.canDecode(serviceData: ["0000FFF0-0000-1000-8000-00805F9B34FB": payload], localName: nil))
        XCTAssertTrue(decoder.canDecode(serviceData: [:], localName: "greenhouse-01"))
        XCTAssertFalse(decoder.canDecode(serviceData: ["1234": payload], localName: "OtherSensor"))

        // Empty matchers never match
        rule.serviceUUID = ""
        rule.namePrefix = "  "
        let emptyMatcher = CustomRuleDecoder(rule: rule)
        XCTAssertFalse(emptyMatcher.canDecode(serviceData: ["FFF0": payload], localName: "GreenHouse-1"))

        // minLength enforcement and out-of-range field offsets
        let activeRule = CustomDecoderRule(
            serviceUUID: "FFF0",
            minLength: 8,
            temperature: CustomFieldRule(offset: 0, type: .Int16BE, scale: 1),
            humidity: CustomFieldRule(offset: 2, type: .UInt16LE, scale: 1),
            battery: CustomFieldRule(offset: 4, type: .UInt8, scale: 1),
            voltage: CustomFieldRule(offset: 7, type: .UInt16LE, scale: 1)
        )
        let strictDecoder = CustomRuleDecoder(rule: activeRule)
        XCTAssertThrowsError(try strictDecoder.decode(data: dataPrefix(Array(payload), 7), serviceUUID: "FFF0", fallbackID: "D"))
        let eightBytes = payload + Data([0x00])
        XCTAssertEqual(eightBytes.count, 8)
        XCTAssertThrowsError(try strictDecoder.decode(data: eightBytes, serviceUUID: "FFF0", fallbackID: "D")) { error in
            guard case SensorError.invalidPayload = error else {
                return XCTFail("Expected invalidPayload, got \(error)")
            }
        }
        XCTAssertNoThrow(try strictDecoder.decode(data: eightBytes + Data([0x00]), serviceUUID: "FFF0", fallbackID: "D"))
    }

    // MARK: - Registry

    func testRegistryHotUpdatePersistenceAndRouting() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: "customDecoderRules.v1")
        defer {
            if let saved {
                defaults.set(saved, forKey: "customDecoderRules.v1")
            } else {
                defaults.removeObject(forKey: "customDecoderRules.v1")
            }
        }

        let registry = DecoderRegistry()

        // Builtin PVVX via "181A" key -> MAC deviceKey, rssi applied
        let pvvxData = makeData("FFEEDDCCBBAA2909F415A40B550701")
        let pvvx = try XCTUnwrap(registry.decode(serviceData: ["181A": pvvxData], localName: nil, peripheralID: "CB-PVVX", rssi: -58))
        XCTAssertEqual(pvvx.protocolName, "PVVX")
        XCTAssertEqual(pvvx.deviceKey, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(pvvx.rssi, -58)

        // Builtin ATC via "181A"
        let atcData = makeData("A4C138AACC7800EA385C0BC409")
        let atc = try XCTUnwrap(registry.decode(serviceData: ["181A": atcData], localName: "ATC_78", peripheralID: "CB-ATC"))
        XCTAssertEqual(atc.protocolName, "ATC")
        XCTAssertEqual(atc.deviceKey, "A4:C1:38:AA:CC:78")

        // Builtin BTHome via "FCD2" -> fallbackID deviceKey
        let bthData = makeData("400007015502290903F4150CB80B")
        let bth = try XCTUnwrap(registry.decode(serviceData: ["FCD2": bthData], localName: "BTHome_01", peripheralID: "CB-BTH"))
        XCTAssertEqual(bth.protocolName, "BTHome")
        XCTAssertEqual(bth.deviceKey, "CB-BTH")
        XCTAssertEqual(bth.name, "BTHome_01")

        // Builtin MiBeacon via "FE95" and normalized "0xfe95" -> MAC deviceKey, rssi applied
        let miData = makeData("70005B050A33221138C1A4201234041002EB00")
        for key in ["FE95", "0xfe95", "0000FE95-0000-1000-8000-00805F9B34FB"] {
            let mi = try XCTUnwrap(registry.decode(serviceData: [key: miData], localName: nil, peripheralID: "CB-MI", rssi: -61))
            XCTAssertEqual(mi.protocolName, "MiBeacon")
            XCTAssertEqual(mi.deviceKey, "A4:C1:38:11:22:33")
            XCTAssertEqual(mi.macAddress, "A4:C1:38:11:22:33")
            XCTAssertEqual(try XCTUnwrap(mi.temperatureC), 23.5, accuracy: 0.0001)
            XCTAssertNil(mi.humidityPercent)
            XCTAssertEqual(mi.rssi, -61)
        }

        // Builtin MiBeacon encrypted -> reading returned (not dropped), all metrics nil, rssi applied
        let miEncrypted = try XCTUnwrap(registry.decode(serviceData: ["FE95": makeData("0800DEADBEEF")], localName: nil, peripheralID: "CB-MI-ENC", rssi: -77))
        XCTAssertTrue(miEncrypted.isEncrypted)
        XCTAssertEqual(miEncrypted.protocolName, "MiBeacon")
        XCTAssertEqual(miEncrypted.deviceKey, "CB-MI-ENC")
        XCTAssertEqual(miEncrypted.rssi, -77)
        XCTAssertNil(miEncrypted.temperatureC)
        XCTAssertNil(miEncrypted.humidityPercent)
        XCTAssertNil(miEncrypted.batteryPercent)

        // Builtin Qingping via "FDCD"
        let qpData = makeData("0000FFEEDDCCBBAA0104EA00320202015C070294271302A401")
        let qp = try XCTUnwrap(registry.decode(serviceData: ["FDCD": qpData], localName: nil, peripheralID: "CB-QP", rssi: -63))
        XCTAssertEqual(qp.protocolName, "Qingping")
        XCTAssertEqual(qp.deviceKey, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(try XCTUnwrap(qp.temperatureC), 23.4, accuracy: 0.0001)
        XCTAssertEqual(qp.co2Ppm, 420)
        XCTAssertEqual(qp.rssi, -63)

        // Builtin SwitchBot via "FD3D"
        let sbData = makeData("54005A05993C")
        let sb = try XCTUnwrap(registry.decode(serviceData: ["FD3D": sbData], localName: nil, peripheralID: "CB-SB", rssi: -67))
        XCTAssertEqual(sb.protocolName, "SwitchBot")
        XCTAssertEqual(sb.deviceKey, "CB-SB")
        XCTAssertEqual(sb.macAddress, "")
        XCTAssertEqual(try XCTUnwrap(sb.temperatureC), 25.5, accuracy: 0.0001)
        XCTAssertEqual(sb.humidityPercent, 60)
        XCTAssertEqual(sb.batteryPercent, 90)
        XCTAssertEqual(sb.rssi, -67)

        // Builtin BTHome encrypted -> reading returned with localName preserved, rssi applied
        let bthEncrypted = try XCTUnwrap(registry.decode(serviceData: ["FCD2": makeData("41DEADBEEF")], localName: "EncBTH", peripheralID: "CB-BTH-ENC", rssi: -80))
        XCTAssertTrue(bthEncrypted.isEncrypted)
        XCTAssertEqual(bthEncrypted.protocolName, "BTHome")
        XCTAssertEqual(bthEncrypted.name, "EncBTH")
        XCTAssertEqual(bthEncrypted.deviceKey, "CB-BTH-ENC")
        XCTAssertEqual(bthEncrypted.rssi, -80)
        XCTAssertNil(bthEncrypted.temperatureC)
        XCTAssertNil(bthEncrypted.humidityPercent)
        XCTAssertNil(bthEncrypted.batteryPercent)
        XCTAssertNil(bthEncrypted.batteryMv)

        // Unmatched service data yields nil
        XCTAssertNil(registry.decode(serviceData: ["1234": pvvxData], localName: nil, peripheralID: "CB-NONE"))

        // Custom rule hot register
        let rule = CustomDecoderRule(
            name: "CustomHot",
            serviceUUID: "FFF5",
            namePrefix: "HotSense",
            minLength: 7,
            temperature: CustomFieldRule(offset: 0, type: .UInt16LE, scale: 0.1, bias: 0),
            humidity: CustomFieldRule(offset: 2, type: .UInt8, scale: 1),
            battery: CustomFieldRule(offset: 3, type: .UInt8, scale: 1),
            voltage: CustomFieldRule(offset: 4, type: .UInt16LE, scale: 1)
        )
        registry.register(rule: rule)
        XCTAssertTrue(registry.allRules().contains(where: { $0.id == rule.id }))

        // Persisted in a fresh instance sharing UserDefaults
        let reloaded = DecoderRegistry()
        XCTAssertTrue(reloaded.allRules().contains(where: { $0.id == rule.id }))

        let customPayload = makeData("E803322D0B0B00") // temp 1000*0.1=100, hum 50, batt 45, mv 2827
        let custom = try XCTUnwrap(reloaded.decode(
            serviceData: ["FFF5": customPayload],
            localName: "HotSense_01",
            peripheralID: "CB-CUSTOM-9",
            rssi: -71
        ))
        XCTAssertEqual(custom.protocolName, "自定义")
        XCTAssertEqual(custom.deviceKey, "CB-CUSTOM-9")
        XCTAssertEqual(try XCTUnwrap(custom.temperatureC), 100, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(custom.humidityPercent), 50, accuracy: 0.0001)
        XCTAssertEqual(custom.batteryPercent, 45)
        XCTAssertEqual(custom.batteryMv, 2827)
        XCTAssertEqual(custom.rssi, -71)

        // Replace same id updates in place (no duplicate) and persists
        var updatedRule = rule
        updatedRule.name = "CustomHotUpdated"
        reloaded.register(rule: updatedRule)
        XCTAssertEqual(reloaded.allRules().filter { $0.id == rule.id }.count, 1)
        XCTAssertEqual(DecoderRegistry().allRules().first(where: { $0.id == rule.id })?.name, "CustomHotUpdated")

        // Remove hot-updates and persists
        reloaded.remove(ruleID: rule.id)
        XCTAssertFalse(reloaded.allRules().contains(where: { $0.id == rule.id }))
        XCTAssertFalse(DecoderRegistry().allRules().contains(where: { $0.id == rule.id }))
    }

    func testRegistryReplaceAllReplacesAndPersists() throws {
        let suiteName = "DecoderTests.replaceAll.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let registry = DecoderRegistry(defaults: defaults)
        let ruleA = CustomDecoderRule(name: "RuleA", serviceUUID: "FFF1", namePrefix: "A", minLength: 7)
        let ruleB = CustomDecoderRule(name: "RuleB", serviceUUID: "FFF2", namePrefix: "B", minLength: 7)
        registry.register(rule: ruleA)
        XCTAssertEqual(registry.allRules().map(\.id), [ruleA.id])

        registry.replaceAll([ruleB])
        XCTAssertEqual(registry.allRules(), [ruleB])
        XCTAssertEqual(DecoderRegistry(defaults: defaults).allRules(), [ruleB])

        // Rule installed through replaceAll is routable
        let payload = makeData("E803322D0B0B00")
        let decoded = try XCTUnwrap(DecoderRegistry(defaults: defaults).decode(
            serviceData: ["FFF2": payload],
            localName: nil,
            peripheralID: "CB-B",
            rssi: -70
        ))
        XCTAssertEqual(decoded.protocolName, "自定义")
        XCTAssertEqual(decoded.name, "RuleB")
        XCTAssertEqual(decoded.rssi, -70)
        XCTAssertEqual(try XCTUnwrap(decoded.temperatureC), 10, accuracy: 0.0001)

        // Replacing with multiple rules swaps the whole set; empty clears everything
        let ruleC = CustomDecoderRule(name: "RuleC", serviceUUID: "FFF3", namePrefix: "C", minLength: 7)
        registry.replaceAll([ruleB, ruleC])
        XCTAssertEqual(registry.allRules(), [ruleB, ruleC])
        registry.replaceAll([])
        XCTAssertTrue(registry.allRules().isEmpty)
        XCTAssertTrue(DecoderRegistry(defaults: defaults).allRules().isEmpty)
    }

    private func dataPrefix(_ bytes: [UInt8], _ length: Int) -> Data {
        Data(bytes.prefix(length))
    }
}
