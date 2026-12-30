import Foundation

struct SwitchBotDecoder: SensorDecoder {
    let protocolName: String = SensorProtocolName.switchBot
    private let serviceUUID = "FD3D"
    private static let supportedTypes: Set<Int> = [0x54, 0x69, 0x77]

    func canDecode(serviceData: [String: Data], localName: String?) -> Bool {
        guard let data = findServiceData(in: serviceData, uuid: serviceUUID), data.count >= 6 else { return false }
        return Self.supportedTypes.contains(Int(data[0] & 0x7F))
    }

    func decode(data: Data, serviceUUID: String, fallbackID: String) throws -> SensorReading {
        guard data.count >= 6 else {
            throw SensorError.invalidLength(expected: ">= 6", actual: data.count)
        }
        let type = Int(data[0] & 0x7F)
        guard Self.supportedTypes.contains(type) else {
            throw SensorError.invalidPayload("不支持的 SwitchBot 设备类型 0x\(String(type, radix: 16))")
        }
        let battery = Int(data[2] & 0x7F)
        let fraction = Double(data[3] & 0x0F) * 0.1
        let integer = Double(data[4] & 0x7F)
        let sign = (data[4] & 0x80) != 0 ? 1.0 : -1.0
        let temperature = sign * (integer + fraction)
        let humidity = Double(data[5] & 0x7F)
        return SensorReading(
            deviceKey: fallbackID, macAddress: "", name: "SwitchBot", protocolName: protocolName,
            temperatureC: temperature, humidityPercent: humidity, batteryPercent: battery,
            flags: type, rawHex: HexCodec.compactString(from: data)
        )
    }
}
