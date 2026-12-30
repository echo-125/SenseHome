import Foundation

struct ATC1441Decoder: SensorDecoder {
    let protocolName: String = SensorProtocolName.atc
    private let serviceUUID = "181A"

    func canDecode(serviceData: [String: Data], localName: String?) -> Bool {
        guard let data = findServiceData(in: serviceData, uuid: serviceUUID) else { return false }
        return data.count == 13
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading {
        guard data.count == 13 else {
            throw SensorError.invalidLength(expected: "13", actual: data.count)
        }
        let mac = HexCodec.formatMAC(Array(data[0..<6]))
        let compactMAC = mac.replacingOccurrences(of: ":", with: "")
        return SensorReading(
            deviceKey: mac,
            macAddress: mac,
            name: "ATC_\(compactMAC.suffix(6))",
            protocolName: protocolName,
            temperatureC: Double(HexCodec.int16BE(data, 6)) * 0.1,
            humidityPercent: Double(data[8]),
            batteryPercent: Int(data[9]),
            batteryMv: Int(HexCodec.uint16BE(data, 10)),
            counter: Int(data[12]),
            flags: 0,
            rawHex: HexCodec.compactString(from: data)
        )
    }
}
