import Foundation

struct PVVXDecoder: SensorDecoder {
    let protocolName: String = SensorProtocolName.pvvx
    private let serviceUUID = "181A"

    func canDecode(serviceData: [String: Data], localName: String?) -> Bool {
        guard let data = findServiceData(in: serviceData, uuid: serviceUUID) else { return false }
        return data.count >= 15
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading {
        guard data.count >= 15 else {
            throw SensorError.invalidLength(expected: ">= 15", actual: data.count)
        }
        let mac = HexCodec.formatMAC(Array(data[0..<6].reversed()))
        let compactMAC = mac.replacingOccurrences(of: ":", with: "")
        let temperature = Double(HexCodec.int16LE(data, 6)) * 0.01
        let humidity = Double(HexCodec.uint16LE(data, 8)) * 0.01
        let voltage = Int(HexCodec.uint16LE(data, 10))
        return SensorReading(
            deviceKey: mac,
            macAddress: mac,
            name: "PVVX_\(compactMAC.suffix(6))",
            protocolName: protocolName,
            temperatureC: temperature,
            humidityPercent: humidity,
            batteryPercent: Int(data[12]),
            batteryMv: voltage,
            counter: Int(data[13]),
            flags: Int(data[14]),
            rawHex: HexCodec.compactString(from: data)
        )
    }
}
