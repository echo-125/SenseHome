import Foundation

struct BTHomeV2Decoder: SensorDecoder {
    let protocolName: String = SensorProtocolName.bthome
    private let serviceUUID = "FCD2"

    private static let objectLengths: [UInt8: Int] = [
        0x00: 1, 0x01: 1, 0x02: 2, 0x03: 2, 0x04: 3, 0x05: 4,
        0x06: 2, 0x07: 2, 0x08: 1, 0x09: 4, 0x0A: 4, 0x0B: 2,
        0x0C: 2, 0x0D: 1, 0x0E: 1, 0x0F: 4, 0x10: 4, 0x12: 4,
        0x13: 4, 0x14: 4, 0x15: 4, 0x16: 2, 0x17: 2, 0x18: 2,
        0x19: 2, 0x1A: 1, 0x1F: 1, 0x20: 4, 0x21: 2, 0x2D: 4,
        0x2E: 1, 0x2F: 1, 0x30: 1, 0x3A: 1, 0x3F: 1, 0x40: 1,
        0x41: 1, 0x42: 1, 0x43: 1, 0x44: 2, 0x45: 2, 0x46: 2,
        0x4C: 4, 0x4D: 2, 0x4E: 2, 0x50: 4, 0x51: 2, 0x53: 1,
        0x54: 1, 0x58: 1, 0x59: 2, 0x5A: 2
    ]

    func canDecode(serviceData: [String: Data], localName: String?) -> Bool {
        guard let data = findServiceData(in: serviceData, uuid: serviceUUID) else { return false }
        return data.count >= 1
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading {
        try decode(data: data, serviceUUID: serviceUUID, fallbackID: fallbackID, localName: nil)
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String, localName: String?) throws -> SensorReading {
        guard data.count >= 1 else {
            throw SensorError.invalidLength(expected: ">= 1", actual: data.count)
        }
        let info = data[0]
        guard (info & 0xE0) == 0x40 else {
            throw SensorError.unsupportedVersion(Int((info & 0xE0) >> 5))
        }

        let resolvedName = (localName?.isEmpty == false ? localName! : "BTHome")
        let rawHex = HexCodec.compactString(from: data)

        if (info & 0x01) == 1 {
            return SensorReading(
                deviceKey: fallbackID,
                macAddress: "",
                name: resolvedName,
                protocolName: protocolName,
                temperatureC: 0,
                humidityPercent: 0,
                batteryPercent: 0,
                batteryMv: 0,
                counter: 0,
                flags: Int(info),
                rawHex: rawHex,
                isEncrypted: true
            )
        }

        var counter = 0
        var battery = 0
        var temperature = 0.0
        var humidity = 0.0
        var voltage = 0

        var index = 1
        while index < data.count {
            let objectID = data[index]
            guard let length = Self.objectLengths[objectID] else { break }
            guard index + 1 + length <= data.count else { break }
            let payloadStart = index + 1
            switch objectID {
            case 0x00:
                counter = Int(data[payloadStart])
            case 0x01:
                battery = Int(data[payloadStart])
            case 0x02:
                temperature = Double(HexCodec.int16LE(data, payloadStart)) * 0.01
            case 0x03:
                humidity = Double(HexCodec.uint16LE(data, payloadStart)) * 0.01
            case 0x0C:
                voltage = Int(HexCodec.uint16LE(data, payloadStart))
            case 0x2E:
                humidity = Double(data[payloadStart])
            case 0x45:
                temperature = Double(HexCodec.int16LE(data, payloadStart)) * 0.1
            default:
                break
            }
            index += 1 + length
        }

        return SensorReading(
            deviceKey: fallbackID,
            macAddress: "",
            name: resolvedName,
            protocolName: protocolName,
            temperatureC: temperature,
            humidityPercent: humidity,
            batteryPercent: battery,
            batteryMv: voltage,
            counter: counter,
            flags: Int(info),
            rawHex: rawHex,
            isEncrypted: false
        )
    }
}
