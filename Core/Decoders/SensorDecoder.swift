import Foundation

protocol SensorDecoder {
    var protocolName: String { get }
    func canDecode(serviceData: [String: Data], localName: String?) -> Bool
    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading
}

enum BluetoothUUID {
    static func normalize(_ uuid: String) -> String {
        var value = uuid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if value.hasPrefix("0X") {
            value = String(value.dropFirst(2))
        }
        value = value
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .replacingOccurrences(of: " ", with: "")
        if value.count == 4 {
            return "0000\(value)00001000800000805F9B34FB"
        } else if value.count == 8 {
            return "\(value)00001000800000805F9B34FB"
        }
        return value
    }

    static func serviceData(_ serviceData: [String: Data], matches uuid: String) -> (key: String, data: Data)? {
        let target = normalize(uuid)
        guard !target.isEmpty else { return nil }
        for (key, value) in serviceData where normalize(key) == target {
            return (key, value)
        }
        return nil
    }
}

extension SensorDecoder {
    func findServiceData(in serviceData: [String: Data], uuid: String) -> Data? {
        BluetoothUUID.serviceData(serviceData, matches: uuid)?.data
    }
}

extension HexCodec {
    static func uint16LE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    static func int16LE(_ bytes: [UInt8], _ offset: Int) -> Int16 {
        Int16(bitPattern: uint16LE(bytes, offset))
    }

    static func uint24LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16)
    }
}
