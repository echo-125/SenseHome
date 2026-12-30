import Foundation

struct PVVXHistoryRecord: Codable, Equatable, Identifiable {
    var id: UUID
    var count: UInt16
    var timestamp: Date
    var temperatureC: Double
    var humidityPercent: Double
    var batteryMv: Int

    init(id: UUID = UUID(), count: UInt16, timestamp: Date, temperatureC: Double, humidityPercent: Double, batteryMv: Int) {
        self.id = id
        self.count = count
        self.timestamp = timestamp
        self.temperatureC = temperatureC
        self.humidityPercent = humidityPercent
        self.batteryMv = batteryMv
    }
}

struct PVVXDeviceOffsets: Codable, Equatable {
    var tempOffsetSteps: Int8
    var humiOffsetSteps: Int8

    var tempOffsetC: Double { Double(tempOffsetSteps) * 0.1 }
    var humiOffsetPercent: Double { Double(humiOffsetSteps) }

    init(tempOffsetSteps: Int8, humiOffsetSteps: Int8) {
        self.tempOffsetSteps = tempOffsetSteps
        self.humiOffsetSteps = humiOffsetSteps
    }
}

enum PVVXProtocol {
    static let readConfigCommand = Data([0x55])

    static func makeTimeSyncCommand(date: Date = Date(), timeZone: TimeZone = .current) -> Data {
        let localEpoch = Int64(date.timeIntervalSince1970) + Int64(timeZone.secondsFromGMT())
        let t = UInt32(truncatingIfNeeded: localEpoch)
        var data = Data([0x23])
        data.append(UInt8(t & 0xFF))
        data.append(UInt8((t >> 8) & 0xFF))
        data.append(UInt8((t >> 16) & 0xFF))
        data.append(UInt8((t >> 24) & 0xFF))
        return data
    }

    static func makeFetchHistoryCommand(count: UInt16 = 0xFFFF) -> Data {
        Data([0x35, UInt8(count & 0xFF), UInt8((count >> 8) & 0xFF)])
    }

    static func decodeDeviceTimestamp(_ ts: UInt32, timeZone: TimeZone = .current) -> Date {
        Date(timeIntervalSince1970: TimeInterval(Int64(ts) - Int64(timeZone.secondsFromGMT())))
    }

    static func isHistoryEnd(_ data: Data) -> Bool {
        guard data.count >= 13, data[0] == 0x35 else { return false }
        return HexCodec.uint16LE(data, 1) == 0 && HexCodec.uint32LE(data, 3) == 0
    }

    static func parseHistoryRecord(_ data: Data, timeZone: TimeZone = .current) -> PVVXHistoryRecord? {
        guard data.count >= 13, data[0] == 0x35, !isHistoryEnd(data) else { return nil }
        let count = HexCodec.uint16LE(data, 1)
        let ts = HexCodec.uint32LE(data, 3)
        let temp = Double(HexCodec.int16LE(data, 7)) / 100.0
        let humi = Double(HexCodec.uint16LE(data, 9)) / 100.0
        let vbat = Int(HexCodec.uint16LE(data, 11))
        return PVVXHistoryRecord(
            count: count,
            timestamp: decodeDeviceTimestamp(ts, timeZone: timeZone),
            temperatureC: temp,
            humidityPercent: humi,
            batteryMv: vbat
        )
    }

    static func parseOffsets(_ data: Data) -> PVVXDeviceOffsets? {
        guard data.count >= 9, data[0] == 0x55 else { return nil }
        return PVVXDeviceOffsets(
            tempOffsetSteps: Int8(bitPattern: data[4]),
            humiOffsetSteps: Int8(bitPattern: data[5])
        )
    }

    static func buildUpdatedConfig(base: Data, tempOffsetSteps: Int8, humiOffsetSteps: Int8) -> Data? {
        guard base.count >= 9, base[0] == 0x55 else { return nil }
        var updated = base
        updated[4] = UInt8(bitPattern: tempOffsetSteps)
        updated[5] = UInt8(bitPattern: humiOffsetSteps)
        return updated
    }
}
