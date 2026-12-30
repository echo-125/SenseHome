import Foundation

enum CustomFieldType: String, Codable, CaseIterable, Identifiable {
    case Int8
    case UInt8
    case Int16LE
    case Int16BE
    case UInt16LE
    case UInt16BE

    var id: String { rawValue }

    var byteCount: Int {
        switch self {
        case .Int8, .UInt8: return 1
        case .Int16LE, .Int16BE, .UInt16LE, .UInt16BE: return 2
        }
    }

    func read(data: Data, offset: Int) -> Double? {
        guard offset >= 0, data.count >= byteCount, offset <= data.count - byteCount else { return nil }
        switch self {
        case .Int8:
            return Double(Swift.Int8(bitPattern: data[offset]))
        case .UInt8:
            return Double(data[offset])
        case .Int16LE:
            return Double(HexCodec.int16LE(data, offset))
        case .Int16BE:
            return Double(HexCodec.int16BE(data, offset))
        case .UInt16LE:
            return Double(HexCodec.uint16LE(data, offset))
        case .UInt16BE:
            return Double(HexCodec.uint16BE(data, offset))
        }
    }
}

struct CustomFieldRule: Codable, Equatable {
    var offset: Int
    var type: CustomFieldType
    var scale: Double
    var bias: Double

    init(offset: Int, type: CustomFieldType, scale: Double = 1, bias: Double = 0) {
        self.offset = offset
        self.type = type
        self.scale = scale
        self.bias = bias
    }
}

struct CustomDecoderRule: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var serviceUUID: String
    var namePrefix: String
    var minLength: Int
    var temperature: CustomFieldRule
    var humidity: CustomFieldRule
    var battery: CustomFieldRule
    var voltage: CustomFieldRule

    init(
        id: UUID = UUID(),
        name: String = "自定义规则",
        serviceUUID: String = "",
        namePrefix: String = "",
        minLength: Int = 7,
        temperature: CustomFieldRule = CustomFieldRule(offset: 0, type: .Int16LE, scale: 0.01),
        humidity: CustomFieldRule = CustomFieldRule(offset: 2, type: .UInt16LE, scale: 0.01),
        battery: CustomFieldRule = CustomFieldRule(offset: 4, type: .UInt8, scale: 1),
        voltage: CustomFieldRule = CustomFieldRule(offset: 5, type: .UInt16LE, scale: 1)
    ) {
        self.id = id
        self.name = name
        self.serviceUUID = serviceUUID
        self.namePrefix = namePrefix
        self.minLength = minLength
        self.temperature = temperature
        self.humidity = humidity
        self.battery = battery
        self.voltage = voltage
    }
}

struct CustomRuleDecoder: SensorDecoder {
    let rule: CustomDecoderRule
    var protocolName: String { SensorProtocolName.custom }

    init(rule: CustomDecoderRule) {
        self.rule = rule
    }

    func canDecode(serviceData: [String: Data], localName: String?) -> Bool {
        let uuid = rule.serviceUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = rule.namePrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uuid.isEmpty || !prefix.isEmpty else { return false }

        var matched = false
        if !uuid.isEmpty, BluetoothUUID.serviceData(serviceData, matches: uuid) != nil {
            matched = true
        }
        if !prefix.isEmpty,
           let name = localName?.lowercased(),
           name.hasPrefix(prefix.lowercased()) {
            matched = true
        }
        return matched
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading {
        guard data.count >= rule.minLength else {
            throw SensorError.invalidLength(expected: ">= \(rule.minLength)", actual: data.count)
        }
        guard let tempRaw = rule.temperature.type.read(data: data, offset: rule.temperature.offset),
              let humRaw = rule.humidity.type.read(data: data, offset: rule.humidity.offset),
              let battRaw = rule.battery.type.read(data: data, offset: rule.battery.offset),
              let voltRaw = rule.voltage.type.read(data: data, offset: rule.voltage.offset) else {
            throw SensorError.invalidPayload("自定义字段偏移超出数据范围")
        }

        let temperature = tempRaw * rule.temperature.scale + rule.temperature.bias
        let humidity = humRaw * rule.humidity.scale + rule.humidity.bias
        let battery = battRaw * rule.battery.scale + rule.battery.bias
        let voltage = voltRaw * rule.voltage.scale + rule.voltage.bias

        return SensorReading(
            deviceKey: fallbackID,
            macAddress: "",
            name: rule.name.isEmpty ? SensorProtocolName.custom : rule.name,
            protocolName: protocolName,
            temperatureC: temperature,
            humidityPercent: humidity,
            batteryPercent: Int(battery.rounded()),
            batteryMv: Int(voltage.rounded()),
            counter: 0,
            flags: 0,
            rawHex: HexCodec.compactString(from: data)
        )
    }
}
