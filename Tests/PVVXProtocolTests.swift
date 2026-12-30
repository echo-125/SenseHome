import XCTest
import Foundation
@testable import SenseHome

final class PVVXProtocolTests: XCTestCase {
    private let gmt8 = TimeZone(secondsFromGMT: 8 * 3600)!
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let baseEpoch: TimeInterval = 1700000000

    func testTimeSyncCommandGMT8() {
        let date = Date(timeIntervalSince1970: baseEpoch)
        let command = PVVXProtocol.makeTimeSyncCommand(date: date, timeZone: gmt8)
        let expected = HexCodec.data(from: "23 80 61 54 65")
        XCTAssertEqual(command, expected)
        XCTAssertEqual(command.count, 5)
        XCTAssertEqual(command.first, 0x23)
        XCTAssertEqual(HexCodec.uint32LE(command, 1), 1700028800)
    }

    func testTimeSyncCommandUTC() {
        let date = Date(timeIntervalSince1970: baseEpoch)
        let command = PVVXProtocol.makeTimeSyncCommand(date: date, timeZone: utc)
        XCTAssertEqual(command, HexCodec.data(from: "23 00 F1 53 65"))
        XCTAssertEqual(HexCodec.uint32LE(command, 1), 1700000000)
    }

    func testFetchHistoryAndReadConfigCommands() {
        XCTAssertEqual(PVVXProtocol.makeFetchHistoryCommand(), HexCodec.data(from: "35 FF FF"))
        XCTAssertEqual(PVVXProtocol.makeFetchHistoryCommand(count: 42), HexCodec.data(from: "35 2A 00"))
        XCTAssertEqual(PVVXProtocol.readConfigCommand, Data([0x55]))
    }

    func testHistoryRecordParsingAndTimestampRoundTrip() throws {
        let bytes: [UInt8] = [
            0x35,
            0x2A, 0x00,
            0x80, 0x61, 0x54, 0x65,
            0x2E, 0xFB,
            0x2E, 0x16,
            0x90, 0x0B
        ]
        let packet = Data(bytes)
        XCTAssertEqual(packet, HexCodec.data(from: "35 2A 00 80 61 54 65 2E FB 2E 16 90 0B"))

        let record = try XCTUnwrap(PVVXProtocol.parseHistoryRecord(packet, timeZone: gmt8))
        XCTAssertEqual(record.count, 42)
        XCTAssertEqual(record.temperatureC, -12.34, accuracy: 1e-9)
        XCTAssertEqual(record.humidityPercent, 56.78, accuracy: 1e-9)
        XCTAssertEqual(record.batteryMv, 2960)
        XCTAssertEqual(record.timestamp.timeIntervalSince1970, baseEpoch, accuracy: 1e-6)
        XCTAssertEqual(PVVXProtocol.decodeDeviceTimestamp(1700028800, timeZone: gmt8), Date(timeIntervalSince1970: baseEpoch))
        XCTAssertFalse(PVVXProtocol.isHistoryEnd(packet))
    }

    func testHistoryEndAndInvalidPackets() {
        let endPacket = Data([0x35] + [UInt8](repeating: 0, count: 12))
        XCTAssertEqual(endPacket.count, 13)
        XCTAssertTrue(PVVXProtocol.isHistoryEnd(endPacket))
        XCTAssertNil(PVVXProtocol.parseHistoryRecord(endPacket))

        let shortPacket = Data([0x35, 0x2A, 0x00])
        XCTAssertFalse(PVVXProtocol.isHistoryEnd(shortPacket))
        XCTAssertNil(PVVXProtocol.parseHistoryRecord(shortPacket))

        let wrongHeader = Data([0x34, 0x2A, 0x00, 0x80, 0x61, 0x54, 0x65, 0x2E, 0xFB, 0x2E, 0x16, 0x90, 0x0B])
        XCTAssertFalse(PVVXProtocol.isHistoryEnd(wrongHeader))
        XCTAssertNil(PVVXProtocol.parseHistoryRecord(wrongHeader))
    }

    func testOffsetsParsingAndConfigUpdate() throws {
        let base = Data([0x55, 0x01, 0x02, 0x03, 0xF9, 0xF6, 0x04, 0x05, 0x06, 0xAA])
        let originalCopy = base
        XCTAssertEqual(base, HexCodec.data(from: "55 01 02 03 F9 F6 04 05 06 AA"))
        let offsets = try XCTUnwrap(PVVXProtocol.parseOffsets(base))
        XCTAssertEqual(offsets.tempOffsetSteps, -7)
        XCTAssertEqual(offsets.humiOffsetSteps, -10)
        XCTAssertEqual(offsets.tempOffsetC, -0.7, accuracy: 1e-9)
        XCTAssertEqual(offsets.humiOffsetPercent, -10.0, accuracy: 1e-9)

        let updated = try XCTUnwrap(PVVXProtocol.buildUpdatedConfig(base: base, tempOffsetSteps: 5, humiOffsetSteps: -3))
        XCTAssertEqual(updated, HexCodec.data(from: "55 01 02 03 05 FD 04 05 06 AA"))
        XCTAssertEqual(updated.count, base.count)
        XCTAssertEqual(updated[4], 5)
        XCTAssertEqual(updated[5], 0xFD)
        for index in [0, 1, 2, 3, 6, 7, 8, 9] {
            XCTAssertEqual(updated[index], base[index], "Byte at index \(index) must stay unchanged")
        }
        XCTAssertEqual(base, originalCopy, "Input base Data must not be mutated")

        let newOffsets = try XCTUnwrap(PVVXProtocol.parseOffsets(updated))
        XCTAssertEqual(newOffsets.tempOffsetC, 0.5, accuracy: 1e-9)
        XCTAssertEqual(newOffsets.humiOffsetPercent, -3.0, accuracy: 1e-9)
    }

    func testOffsetsInvalidInputAndCodable() throws {
        XCTAssertNil(PVVXProtocol.parseOffsets(Data([0x54, 0, 0, 0, 1, 2, 0, 0, 0])))
        XCTAssertNil(PVVXProtocol.parseOffsets(Data([0x55, 0, 0, 0, 1, 2, 0, 0])))
        XCTAssertNil(PVVXProtocol.buildUpdatedConfig(base: Data([0x54] + [UInt8](repeating: 0, count: 8)), tempOffsetSteps: 1, humiOffsetSteps: 1))
        XCTAssertNil(PVVXProtocol.buildUpdatedConfig(base: Data([0x55] + [UInt8](repeating: 0, count: 7)), tempOffsetSteps: 1, humiOffsetSteps: 1))

        let original = PVVXDeviceOffsets(tempOffsetSteps: -7, humiOffsetSteps: 12)
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(PVVXDeviceOffsets.self, from: encoded)
        XCTAssertEqual(decoded, original)
    }
}
