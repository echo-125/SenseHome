import Foundation

struct QingpingDecoder: SensorDecoder {
    let protocolName: String = SensorProtocolName.qingping
    private let serviceUUID = "FDCD"

    func canDecode(serviceData: [String: Data], localName: String?) -> Bool {
        guard let data = findServiceData(in: serviceData, uuid: serviceUUID) else { return false }
        return data.count >= 8
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading {
        guard data.count >= 8 else {
            throw SensorError.invalidLength(expected: ">= 8", actual: data.count)
        }
        let macBytes = Array(Array(data[2..<8]).reversed())
        let mac = HexCodec.formatMAC(macBytes)
        let rawHex = HexCodec.compactString(from: data)

        var temperature: Double?
        var humidity: Double?
        var battery: Int?
        var pressureHpa: Double?
        var co2Ppm: Int?

        var offset = 8
        while offset + 2 <= data.count {
            let type = data[offset]
            let length = Int(data[offset + 1])
            offset += 2
            guard offset + length <= data.count else { break }
            switch type {
            case 0x01 where length == 4:
                temperature = Double(HexCodec.int16LE(data, offset)) * 0.1
                humidity = Double(HexCodec.uint16LE(data, offset + 2)) * 0.1
            case 0x02 where length == 1:
                battery = Int(data[offset])
            case 0x07 where length == 2:
                pressureHpa = Double(HexCodec.uint16LE(data, offset)) * 0.01 * 10.0
            case 0x13 where length == 2:
                co2Ppm = Int(HexCodec.uint16LE(data, offset))
            default:
                break
            }
            offset += length
        }

        let compactMAC = mac.replacingOccurrences(of: ":", with: "")
        return SensorReading(
            deviceKey: mac, macAddress: mac, name: "Qingping_\(compactMAC.suffix(6))",
            protocolName: protocolName, temperatureC: temperature, humidityPercent: humidity,
            batteryPercent: battery, pressureHpa: pressureHpa, co2Ppm: co2Ppm, rawHex: rawHex
        )
    }
}
