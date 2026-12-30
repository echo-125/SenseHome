import Foundation

final class DecoderRegistry {
    static let shared = DecoderRegistry()

    private static let storageKey = "customDecoderRules.v1"
    private let lock = NSLock()
    private let defaults: UserDefaults
    private var customRules: [CustomDecoderRule]
    private let builtinDecoders: [SensorDecoder] = [
        PVVXDecoder(),
        ATC1441Decoder(),
        BTHomeV2Decoder()
    ]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let rules = try? JSONDecoder().decode([CustomDecoderRule].self, from: data) {
            self.customRules = rules
        } else {
            self.customRules = []
        }
    }

    func decode(serviceData: [String: Data], localName: String?, peripheralID: String, rssi: Int = 0) -> SensorReading? {
        lock.lock()
        let rulesSnapshot = customRules
        lock.unlock()

        for rule in rulesSnapshot {
            let decoder = CustomRuleDecoder(rule: rule)
            guard decoder.canDecode(serviceData: serviceData, localName: localName) else { continue }
            if let reading = try? decoder.decode(dataForCustom: serviceData, fallbackID: peripheralID) {
                var result = reading
                result.rssi = rssi
                return result
            }
        }

        for decoder in builtinDecoders {
            guard decoder.canDecode(serviceData: serviceData, localName: localName) else { continue }
            if let btDecoder = decoder as? BTHomeV2Decoder {
                guard let entry = BluetoothUUID.serviceData(serviceData, matches: "FCD2"),
                      let reading = try? btDecoder.decode(
                        data: entry.data,
                        serviceUUID: entry.key,
                        fallbackID: peripheralID,
                        localName: localName
                      ) else { continue }
                var result = reading
                result.rssi = rssi
                return result
            }
            if let reading = try? decoder.decode(dataFor: serviceData, fallbackID: peripheralID) {
                var result = reading
                result.rssi = rssi
                return result
            }
        }
        return nil
    }

    func register(rule: CustomDecoderRule) {
        lock.lock()
        defer { lock.unlock() }
        if let index = customRules.firstIndex(where: { $0.id == rule.id }) {
            customRules[index] = rule
        } else {
            customRules.append(rule)
        }
        persistLocked()
    }

    func remove(ruleID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        customRules.removeAll { $0.id == ruleID }
        persistLocked()
    }

    func allRules() -> [CustomDecoderRule] {
        lock.lock()
        defer { lock.unlock() }
        return customRules
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(customRules) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

private extension SensorDecoder {
    func decode(dataForCustom serviceData: [String: Data], fallbackID: String) throws -> SensorReading {
        guard let customDecoder = self as? CustomRuleDecoder else {
            throw SensorError.invalidPayload("非自定义解码器")
        }
        let rule = customDecoder.rule
        let uuid = rule.serviceUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !uuid.isEmpty, let entry = BluetoothUUID.serviceData(serviceData, matches: uuid) {
            return try decode(data: entry.data, serviceUUID: entry.key, fallbackID: fallbackID)
        }
        if let first = serviceData.values.first {
            return try decode(data: first, serviceUUID: rule.serviceUUID, fallbackID: fallbackID)
        }
        throw SensorError.invalidPayload("无可用服务数据")
    }

    func decode(dataFor serviceData: [String: Data], fallbackID: String) throws -> SensorReading {
        if let entry = BluetoothUUID.serviceData(serviceData, matches: "181A") {
            return try decode(data: entry.data, serviceUUID: entry.key, fallbackID: fallbackID)
        }
        if let entry = BluetoothUUID.serviceData(serviceData, matches: "FCD2") {
            return try decode(data: entry.data, serviceUUID: entry.key, fallbackID: fallbackID)
        }
        throw SensorError.missingField("serviceData")
    }
}
