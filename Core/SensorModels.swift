import Foundation

enum SensorProtocolName {
    static let pvvx = "PVVX"
    static let atc = "ATC"
    static let bthome = "BTHome"
    static let miBeacon = "MiBeacon"
    static let qingping = "Qingping"
    static let switchBot = "SwitchBot"
    static let custom = "自定义"
}

struct SensorReading: Codable, Equatable, Identifiable {
    var id: String { deviceKey }
    var deviceKey: String
    var macAddress: String
    var name: String
    var protocolName: String
    var temperatureC: Double?
    var humidityPercent: Double?
    var batteryPercent: Int?
    var batteryMv: Int?
    var pressureHpa: Double?
    var illuminanceLux: Double?
    var co2Ppm: Int?
    var tvocUgM3: Int?
    var pm25UgM3: Int?
    var motionDetected: Bool?
    var windowOpen: Bool?
    var counter: Int
    var flags: Int
    var rawHex: String
    var timestamp: Date
    var rssi: Int
    var isEncrypted: Bool

    init(deviceKey: String, macAddress: String, name: String, protocolName: String,
         temperatureC: Double? = nil, humidityPercent: Double? = nil,
         batteryPercent: Int? = nil, batteryMv: Int? = nil,
         pressureHpa: Double? = nil, illuminanceLux: Double? = nil,
         co2Ppm: Int? = nil, tvocUgM3: Int? = nil, pm25UgM3: Int? = nil,
         motionDetected: Bool? = nil, windowOpen: Bool? = nil,
         counter: Int = 0, flags: Int = 0, rawHex: String,
         timestamp: Date = Date(), rssi: Int = 0, isEncrypted: Bool = false) {
        self.deviceKey = deviceKey
        self.macAddress = macAddress
        self.name = name
        self.protocolName = protocolName
        self.temperatureC = temperatureC
        self.humidityPercent = humidityPercent
        self.batteryPercent = batteryPercent
        self.batteryMv = batteryMv
        self.pressureHpa = pressureHpa
        self.illuminanceLux = illuminanceLux
        self.co2Ppm = co2Ppm
        self.tvocUgM3 = tvocUgM3
        self.pm25UgM3 = pm25UgM3
        self.motionDetected = motionDetected
        self.windowOpen = windowOpen
        self.counter = counter
        self.flags = flags
        self.rawHex = rawHex
        self.timestamp = timestamp
        self.rssi = rssi
        self.isEncrypted = isEncrypted
    }

    var hasEnvironmentalMetrics: Bool {
        temperatureC != nil || humidityPercent != nil
    }

    var hasExtendedMetrics: Bool {
        pressureHpa != nil || illuminanceLux != nil || co2Ppm != nil || tvocUgM3 != nil ||
            pm25UgM3 != nil || motionDetected != nil || windowOpen != nil
    }

    /// Field-level merge: only non-nil incoming fields overwrite the existing state.
    func merging(_ incoming: SensorReading) -> SensorReading {
        guard !incoming.isEncrypted else {
            var result = self
            result.rawHex = incoming.rawHex
            result.rssi = incoming.rssi
            result.timestamp = incoming.timestamp
            return result
        }
        var result = self
        result.deviceKey = incoming.deviceKey.isEmpty ? result.deviceKey : incoming.deviceKey
        if !incoming.macAddress.isEmpty { result.macAddress = incoming.macAddress }
        if !incoming.name.isEmpty { result.name = incoming.name }
        if !incoming.protocolName.isEmpty { result.protocolName = incoming.protocolName }
        if let value = incoming.temperatureC { result.temperatureC = value }
        if let value = incoming.humidityPercent { result.humidityPercent = value }
        if let value = incoming.batteryPercent { result.batteryPercent = value }
        if let value = incoming.batteryMv { result.batteryMv = value }
        if let value = incoming.pressureHpa { result.pressureHpa = value }
        if let value = incoming.illuminanceLux { result.illuminanceLux = value }
        if let value = incoming.co2Ppm { result.co2Ppm = value }
        if let value = incoming.tvocUgM3 { result.tvocUgM3 = value }
        if let value = incoming.pm25UgM3 { result.pm25UgM3 = value }
        if let value = incoming.motionDetected { result.motionDetected = value }
        if let value = incoming.windowOpen { result.windowOpen = value }
        if incoming.counter != 0 || result.counter == 0 { result.counter = incoming.counter }
        if incoming.flags != 0 || result.flags == 0 { result.flags = incoming.flags }
        result.rawHex = incoming.rawHex
        result.timestamp = incoming.timestamp
        result.rssi = incoming.rssi
        result.isEncrypted = false
        return result
    }
}

struct HistorySample: Codable, Equatable, Identifiable {
    var id: UUID
    var timestamp: Date
    var temperatureC: Double
    var humidityPercent: Double
    var batteryMv: Int?

    init(id: UUID = UUID(), timestamp: Date, temperatureC: Double, humidityPercent: Double, batteryMv: Int? = nil) {
        self.id = id
        self.timestamp = timestamp
        self.temperatureC = temperatureC
        self.humidityPercent = humidityPercent
        self.batteryMv = batteryMv
    }
}

struct SensorDevice: Codable, Equatable, Identifiable {
    var id: String { deviceKey }
    var deviceKey: String
    var name: String
    var customName: String?
    var room: String
    var protocolName: String
    var peripheralID: String
    var macAddress: String
    var pinned: Bool
    var isPrimary: Bool
    var lastReading: SensorReading?
    var lastRawHex: String

    var displayName: String { customName?.isEmpty == false ? (customName ?? name) : name }
    var lastUpdatedAt: Date? { lastReading?.timestamp }
}

struct DeviceDirectoryItem: Codable, Equatable, Identifiable {
    var id: String { deviceKey }
    var deviceKey: String
    var displayName: String
    var room: String
    var protocolName: String
}

enum SensorError: LocalizedError, Equatable {
    case invalidLength(expected: String, actual: Int)
    case unsupportedVersion(Int)
    case missingField(String)
    case invalidPayload(String)

    var errorDescription: String? {
        switch self {
        case .invalidLength(let expected, let actual): return "数据长度不符（期望 \(expected)，实际 \(actual) 字节）"
        case .unsupportedVersion(let version): return "不支持的协议版本：\(version)"
        case .missingField(let field): return "缺少字段：\(field)"
        case .invalidPayload(let message): return "自定义字段解析失败：\(message)"
        }
    }
}

enum HexCodec {
    static func data(from hex: String) -> Data? {
        let clean = hex.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard clean.count % 2 == 0 else { return nil }
        var result = Data()
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }

    static func string(from data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func compactString(from data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }

    static func uint16LE(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    static func uint16BE(_ data: Data, _ offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    static func int16LE(_ data: Data, _ offset: Int) -> Int16 {
        Int16(bitPattern: uint16LE(data, offset))
    }

    static func int16BE(_ data: Data, _ offset: Int) -> Int16 {
        Int16(bitPattern: uint16BE(data, offset))
    }

    static func uint24LE(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16)
    }

    static func uint32LE(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) |
            (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    static func formatMAC(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}
