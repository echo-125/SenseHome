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

    private let bleQueue = DispatchQueue(label: "com.sensehome.ble", qos: .utility)
    private let stateLock = NSLock()
    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var wantScanning = false
    private var discoveryOwners = Set<String>()
    private var boundKeys = Set<String>()
    private var nearbyCache: [String: DiscoveredPeripheral] = [:]
    private var pendingReadings: [String: SensorReading] = [:]
    private var flushScheduled = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: bleQueue)
    }

    var isDiscoveryActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !discoveryOwners.isEmpty
    }

    func updateBoundDevices(_ devices: [SensorDevice]) {
        var keys = Set<String>()
        for device in devices {
            keys.insert(device.deviceKey.uppercased())
            if !device.macAddress.isEmpty { keys.insert(device.macAddress.uppercased()) }
            if !device.peripheralID.isEmpty { keys.insert(device.peripheralID.uppercased()) }
        }
        stateLock.lock()
        boundKeys = keys
        stateLock.unlock()
    }

    func beginDiscovery(owner: String) {
        stateLock.lock()
        discoveryOwners.insert(owner)
        stateLock.unlock()
        startScanning()
    }

    func endDiscovery(owner: String) {
        stateLock.lock()
        discoveryOwners.remove(owner)
        let stillActive = !discoveryOwners.isEmpty
        stateLock.unlock()
        if !stillActive {
            bleQueue.async { [weak self] in
                self?.nearbyCache.removeAll()
                DispatchQueue.main.async { self?.nearby = [] }
            }
        }
    }

    func startScanning() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.wantScanning = true
            self.startScanOnQueue()
        }
    }

    func stopScanning() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.wantScanning = false
            if self.central.state == .poweredOn {
                self.central.stopScan()
            }
            DispatchQueue.main.async {
                self.isScanning = false
                if self.central.state == .poweredOn {
                    self.bluetoothStateText = "已停止扫描"
                }
            }
        }
    }

    func restartScanning() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.wantScanning = true
            if self.central.state == .poweredOn {
                self.central.stopScan()
                self.bleQueue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, self.wantScanning else { return }
                    self.startScanOnQueue()
                }
            } else {
                self.startScanOnQueue()
            }
        }
    }

    func clearNearby() {
        bleQueue.async { [weak self] in
            self?.nearbyCache.removeAll()
            DispatchQueue.main.async { self?.nearby = [] }
        }
    }

    private func startScanOnQueue() {
        guard central.state == .poweredOn else {
            publishState(for: central.state)
            return
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        DispatchQueue.main.async {
            self.isScanning = true
            self.bluetoothStateText = "正在扫描附近蓝牙设备"
            self.errorMessage = nil
        }
    }

    private func publishState(for state: CBManagerState, message: String? = nil) {
        let text: String
        let error: String?
        switch state {
        case .poweredOn:
            text = "蓝牙已就绪"
            error = nil
        case .poweredOff:
            text = "蓝牙已关闭"
            error = message ?? "请开启手机蓝牙后再扫描"
        case .unauthorized:
            text = "蓝牙权限未授权"
            error = message ?? "请在系统“设置”中允许 SenseHome 访问蓝牙"
        case .unsupported:
            text = "不支持蓝牙 BLE"
            error = message ?? "当前设备不支持低功耗蓝牙（BLE）"
        case .resetting:
            text = "蓝牙服务正在重置…"
            error = message
        case .unknown:
            text = "正在等待蓝牙就绪…"
            error = message
        @unknown default:
            text = "蓝牙状态异常"
            error = message
        }
        DispatchQueue.main.async {
            self.isScanning = false
            self.bluetoothStateText = text
            self.errorMessage = error
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if wantScanning {
                startScanOnQueue()
            } else {
                publishState(for: .poweredOn)
            }
        } else {
            publishState(for: central.state)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        peripherals[peripheral.identifier] = peripheral
        let peripheralID = peripheral.identifier.uuidString
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let rawServiceData = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]) ?? [:]
        let rssiValue = RSSI.intValue

        var serviceDataHex: [String: String] = [:]
        var serviceDataByString: [String: Data] = [:]
        for (uuid, data) in rawServiceData {
            serviceDataHex[uuid.uuidString] = HexCodec.string(from: data)
            serviceDataByString[uuid.uuidString] = data
        }
        let manufacturerHex = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
            .map { HexCodec.compactString(from: $0) } ?? ""

        let decoded = DecoderRegistry.shared.decode(
            serviceData: serviceDataByString,
            localName: localName.isEmpty ? nil : localName,
            peripheralID: peripheralID,
            rssi: rssiValue
        )
        let discoveryActive = isDiscoveryActive
        let isBound: Bool
        if let decoded {
            stateLock.lock()
            let keys = boundKeys
            stateLock.unlock()
            let candidates = [decoded.deviceKey, decoded.macAddress, peripheralID].filter { !$0.isEmpty }.map { $0.uppercased() }
            isBound = candidates.contains(where: { keys.contains($0) })
        } else {
            isBound = false
        }
        guard isBound || discoveryActive else { return }

        if var decoded {
            decoded.rssi = rssiValue
            let existingPending = pendingReadings[decoded.deviceKey]
            let mergedPending: SensorReading
            if let existingPending {
                mergedPending = existingPending.merging(decoded)
            } else {
                mergedPending = decoded
            }
            pendingReadings[decoded.deviceKey] = mergedPending
        }

        if discoveryActive {
            let now = Date()
            if var entry = nearbyCache[peripheralID] {
                if !localName.isEmpty { entry.localName = localName }
                entry.serviceData = serviceDataHex
                entry.manufacturerData = manufacturerHex
                entry.rssi = rssiValue
                entry.lastSeen = now
                if let decoded {
                    entry.reading = entry.reading?.merging(decoded) ?? decoded
                }
                nearbyCache[peripheralID] = entry
            } else {
                nearbyCache[peripheralID] = DiscoveredPeripheral(
                    peripheralID: peripheralID,
                    localName: localName,
                    serviceData: serviceDataHex,
                    manufacturerData: manufacturerHex,
                    rssi: rssiValue,
                    reading: decoded,
                    lastSeen: now
                )
            }
        }

        scheduleFlushIfNeeded()
    }

    private func scheduleFlushIfNeeded() {
        guard !flushScheduled else { return }
        flushScheduled = true
        bleQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.flushBatch()
        }
    }

    private func flushBatch() {
        flushScheduled = false
        let readings = Array(pendingReadings.values)
        pendingReadings.removeAll()
        let now = Date()
        nearbyCache = nearbyCache.filter { now.timeIntervalSince($0.value.lastSeen) < 10 }
        let known = nearbyCache.values.filter { $0.reading != nil }.sorted { lhs, rhs in
            if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
            return lhs.lastSeen > rhs.lastSeen
        }
        let unknown = nearbyCache.values.filter { $0.reading == nil }.sorted { lhs, rhs in
            if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
            return lhs.lastSeen > rhs.lastSeen
        }
        let nearbySnapshot = Array((known + unknown).prefix(200))
        let discoveryActive = isDiscoveryActive

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let store = self.store {
                for reading in readings {
                    store.updateExisting(reading: reading, rssi: reading.rssi)
                }
            }
            if discoveryActive {
                self.nearby = nearbySnapshot
            }
        }
    }
}
