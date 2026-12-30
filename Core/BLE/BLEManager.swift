import Foundation
import CoreBluetooth
import Combine

struct DiscoveredPeripheral: Identifiable, Equatable {
    var id: String { peripheralID }
    var peripheralID: String
    var localName: String
    var serviceData: [String: String]
    var manufacturerData: String
    var rssi: Int
    var reading: SensorReading?
    var lastSeen: Date

    var displayIdentifier: String {
        if !localName.isEmpty { return localName }
        if let mac = reading?.macAddress, !mac.isEmpty { return mac }
        return peripheralID
    }
}

final class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var nearby: [DiscoveredPeripheral] = []
    @Published var isScanning: Bool = false
    @Published var bluetoothStateText: String = "正在初始化蓝牙…"
    @Published var errorMessage: String?

    weak var store: DeviceStore?

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var wantScanning = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: DispatchQueue.main)
    }

    func startScanning() {
        wantScanning = true
        switch central.state {
        case .poweredOn:
            errorMessage = nil
            central.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
            isScanning = true
            bluetoothStateText = "正在扫描附近蓝牙设备"
        case .unauthorized:
            isScanning = false
            bluetoothStateText = "蓝牙权限未授权"
            errorMessage = "请在系统“设置”中允许 SenseHome 访问蓝牙"
        case .unsupported:
            isScanning = false
            bluetoothStateText = "不支持蓝牙 BLE"
            errorMessage = "当前设备不支持低功耗蓝牙（BLE）"
        case .poweredOff:
            isScanning = false
            bluetoothStateText = "蓝牙已关闭"
            errorMessage = "请开启手机蓝牙后再扫描"
        case .resetting:
            isScanning = false
            bluetoothStateText = "蓝牙服务正在重置…"
        case .unknown:
            isScanning = false
            bluetoothStateText = "正在等待蓝牙就绪…"
        @unknown default:
            isScanning = false
            bluetoothStateText = "蓝牙状态未知"
        }
    }

    func stopScanning() {
        wantScanning = false
        if central.state == .poweredOn {
            central.stopScan()
        }
        isScanning = false
        if central.state == .poweredOn {
            bluetoothStateText = "已停止扫描"
        }
    }

    func restartScanning() {
        stopScanning()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.startScanning()
        }
    }

    func clearNearby() {
        nearby.removeAll()
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            errorMessage = nil
            if wantScanning {
                startScanning()
            } else {
                bluetoothStateText = "蓝牙已就绪"
            }
        case .poweredOff:
            isScanning = false
            bluetoothStateText = "蓝牙已关闭"
            errorMessage = "请开启手机蓝牙后再扫描"
        case .unauthorized:
            isScanning = false
            bluetoothStateText = "蓝牙权限未授权"
            errorMessage = "请在系统“设置”中允许 SenseHome 访问蓝牙"
        case .unsupported:
            isScanning = false
            bluetoothStateText = "不支持蓝牙 BLE"
            errorMessage = "当前设备不支持低功耗蓝牙（BLE）"
        case .resetting:
            isScanning = false
            bluetoothStateText = "蓝牙服务正在重置…"
        case .unknown:
            isScanning = false
            bluetoothStateText = "蓝牙状态未知"
        @unknown default:
            isScanning = false
            bluetoothStateText = "蓝牙状态异常"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        peripherals[peripheral.identifier] = peripheral
        let peripheralID = peripheral.identifier.uuidString
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let rawServiceData = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]) ?? [:]
        let rssiValue = RSSI.intValue

        var serviceDataHex: [String: String] = [:]
        for (uuid, data) in rawServiceData {
            serviceDataHex[uuid.uuidString] = HexCodec.string(from: data)
        }
        let manufacturerHex = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
            .map { HexCodec.compactString(from: $0) } ?? ""

        var serviceDataByString: [String: Data] = [:]
        for (uuid, data) in rawServiceData {
            serviceDataByString[uuid.uuidString] = data
        }
        var decoded = DecoderRegistry.shared.decode(
            serviceData: serviceDataByString,
            localName: localName.isEmpty ? nil : localName,
            peripheralID: peripheralID,
            rssi: rssiValue
        )
        if decoded != nil {
            decoded?.rssi = rssiValue
            if let reading = decoded {
                store?.updateExisting(reading: reading, rssi: rssiValue)
            }
        }

        let now = Date()
        if let index = nearby.firstIndex(where: { $0.peripheralID == peripheralID }) {
            var entry = nearby[index]
            if !localName.isEmpty { entry.localName = localName }
            entry.serviceData = serviceDataHex
            if !manufacturerHex.isEmpty { entry.manufacturerData = manufacturerHex }
            entry.rssi = rssiValue
            if let decoded { entry.reading = decoded }
            entry.lastSeen = now
            nearby[index] = entry
        } else {
            nearby.append(DiscoveredPeripheral(
                peripheralID: peripheralID,
                localName: localName,
                serviceData: serviceDataHex,
                manufacturerData: manufacturerHex,
                rssi: rssiValue,
                reading: decoded,
                lastSeen: now
            ))
        }

        nearby.sort { lhs, rhs in
            let lhsKnown = lhs.reading != nil
            let rhsKnown = rhs.reading != nil
            if lhsKnown != rhsKnown { return lhsKnown && !rhsKnown }
            if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
            return lhs.lastSeen > rhs.lastSeen
        }
        if nearby.count > 200 {
            nearby = Array(nearby.prefix(200))
        }
    }
}

