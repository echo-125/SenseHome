import Foundation

struct MiBeaconDecoder: SensorDecoder {
    let protocolName: String = SensorProtocolName.miBeacon
    private let serviceUUID = "FE95"

    func canDecode(serviceData: [String: Data], localName: String?) -> Bool {
        guard let data = findServiceData(in: serviceData, uuid: serviceUUID) else { return false }
        return data.count >= 2
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading {
        guard data.count >= 2 else {
            throw SensorError.invalidLength(expected: ">= 2", actual: data.count)
        }
        let frameControl = HexCodec.uint16LE(data, 0)
        let isEncrypted = (frameControl & 0x0008) != 0
        let hasMAC = (frameControl & 0x0010) != 0
        let hasCapability = (frameControl & 0x0020) != 0
        let hasObject = (frameControl & 0x0040) != 0
        let rawHex = HexCodec.compactString(from: data)

        if isEncrypted {
            return SensorReading(
                deviceKey: fallbackID, macAddress: "", name: "MiBeacon", protocolName: protocolName,
                counter: 0, flags: Int(frameControl), rawHex: rawHex, isEncrypted: true
            )
        }

        var offset = 2
        guard data.count >= offset + 3 else {
            throw SensorError.invalidLength(expected: ">= 5 (productID+frameCounter)", actual: data.count)
        }
        offset += 2
        let frameCounter = Int(data[offset])
        offset += 1

        var mac = ""
        if hasMAC {
            guard data.count >= offset + 6 else {
                throw SensorError.invalidLength(expected: "MAC 6 bytes", actual: data.count)
            }
            let bytes = Array(data[offset..<(offset + 6)].reversed())
            mac = HexCodec.formatMAC(bytes)
            offset += 6
        }

        if hasCapability {
            guard data.count >= offset + 1 else {
                throw SensorError.invalidLength(expected: "capability 1 byte", actual: data.count)
            }
            let capability = data[offset]
            offset += 1
            if (capability & 0x20) != 0 {
                guard data.count >= offset + 2 else {
                    throw SensorError.invalidLength(expected: "capability extra 2 bytes", actual: data.count)
                }
                offset += 2
            }
        }

        var temperature: Double?
        var humidity: Double?
        var battery: Int?

        if hasObject {
            while offset + 3 <= data.count {
                let objectID = HexCodec.uint16LE(data, offset)
                let length = Int(data[offset + 2])
                offset += 3
                guard offset + length <= data.count else { break }
                switch objectID {
                case 0x1004 where length == 2:
                    temperature = Double(HexCodec.int16LE(data, offset)) * 0.1
                case 0x1006 where length == 2:
                    humidity = Double(HexCodec.uint16LE(data, offset)) * 0.1
                case 0x100A where length == 1:
                    battery = Int(data[offset])
                case 0x100D where length == 4:
                    temperature = Double(HexCodec.int16LE(data, offset)) * 0.1
                    humidity = Double(HexCodec.uint16LE(data, offset + 2)) * 0.1
                default:
                    break
                }
                offset += length
            }
        }

        let deviceKey = mac.isEmpty ? fallbackID : mac
        let compactMAC = mac.replacingOccurrences(of: ":", with: "")
        let name = mac.isEmpty ? "MiBeacon" : "MiBeacon_\(compactMAC.suffix(6))"
        return SensorReading(
            deviceKey: deviceKey, macAddress: mac, name: name, protocolName: protocolName,
            temperatureC: temperature, humidityPercent: humidity, batteryPercent: battery,
            counter: frameCounter, flags: Int(frameControl), rawHex: rawHex
        )
    }
}
