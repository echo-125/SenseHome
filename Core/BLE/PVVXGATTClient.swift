import Foundation
import CoreBluetooth
import Combine

final class PVVXGATTClient: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var statusText: String = "未连接"
    @Published var progressText: String = ""
    @Published var isConnected: Bool = false
    @Published var isBusy: Bool = false
    @Published var history: [PVVXHistoryRecord] = []
    @Published var offsets: PVVXDeviceOffsets?
    @Published var errorMessage: String?
    @Published var lastResponseHex: String = ""
    @Published var firmwareVersion: String?
    @Published var hardwareVersion: String?
    @Published var lastHistorySyncDate: Date?
    @Published var fetchedHistoryCount: Int = 0

    var onHistoryImported: (([PVVXHistoryRecord]) -> Void)?

    private static let lastHistorySyncKey = "pvvx.lastHistorySyncDate.v1"

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var isCharacteristicReady = false

    private let serviceUUID = CBUUID(string: "1F10")
    private let characteristicUUID = CBUUID(string: "1F1F")
    private let deviceInfoServiceUUID = CBUUID(string: "180A")
    private let firmwareCharacteristicUUID = CBUUID(string: "2A26")
    private let hardwareCharacteristicUUID = CBUUID(string: "2A27")

    private var requestedIdentifier: String = ""
    private var requestedMAC: String = ""
    private var shouldConnectWhenReady = false
    private var isScanningForDevice = false

    private var rawConfigData: Data?
    private var pendingCommands: [Data] = []
    private var pendingCalibration: (temp: Int8, humi: Int8)?
    private var pendingWrittenOffsets: PVVXDeviceOffsets?

    private var sessionRecords: [PVVXHistoryRecord] = []
    private var isFetchingHistory = false

    private var connectTimeoutWorkItem: DispatchWorkItem?
    private var historyTimeoutWorkItem: DispatchWorkItem?
    private var configTimeoutWorkItem: DispatchWorkItem?

    override init() {
        super.init()
        if let saved = UserDefaults.standard.object(forKey: Self.lastHistorySyncKey) as? Date {
            lastHistorySyncDate = saved
        }
        central = CBCentralManager(delegate: self, queue: DispatchQueue.main)
    }

    deinit {
        connectTimeoutWorkItem?.cancel()
        historyTimeoutWorkItem?.cancel()
        configTimeoutWorkItem?.cancel()
    }

    // MARK: - Connection

    func connect(identifier: String, macAddress: String = "") {
        requestedIdentifier = identifier
        requestedMAC = macAddress
        errorMessage = nil
        progressText = ""
        shouldConnectWhenReady = true

        if let existing = peripheral, existing.state == .connected || existing.state == .connecting {
            central.cancelPeripheralConnection(existing)
        }
        peripheral = nil
        characteristic = nil
        isCharacteristicReady = false
        isConnected = false
        isFetchingHistory = false
        firmwareVersion = nil
        hardwareVersion = nil
        fetchedHistoryCount = 0
        historyTimeoutWorkItem?.cancel()
        configTimeoutWorkItem?.cancel()

        guard central.state == .poweredOn else {
            statusText = central.state == .poweredOff ? "蓝牙未开启，等待开启…" : "等待蓝牙就绪…"
            return
        }
        beginPeripheralLookup()
    }

    func disconnect() {
        shouldConnectWhenReady = false
        connectTimeoutWorkItem?.cancel()
        historyTimeoutWorkItem?.cancel()
        configTimeoutWorkItem?.cancel()
        isFetchingHistory = false
        pendingCommands.removeAll()
        pendingCalibration = nil
        central.stopScan()
        isScanningForDevice = false
        if let p = peripheral, p.state == .connected || p.state == .connecting {
            central.cancelPeripheralConnection(p)
        }
        peripheral = nil
        characteristic = nil
        isCharacteristicReady = false
        isConnected = false
        isBusy = false
        statusText = "未连接"
        progressText = ""
    }

    private func beginPeripheralLookup() {
        guard central.state == .poweredOn else { return }
        if let uuid = UUID(uuidString: requestedIdentifier) {
            let matches = central.retrievePeripherals(withIdentifiers: [uuid])
            if let first = matches.first {
                connectToPeripheral(first)
                return
            }
        }
        statusText = "正在搜索设备 \(requestedIdentifier)…"
        isScanningForDevice = true
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scheduleConnectTimeout(seconds: 15) { [weak self] in
            guard let self, self.shouldConnectWhenReady, !self.isConnected else { return }
            self.central.stopScan()
            self.isScanningForDevice = false
            self.shouldConnectWhenReady = false
            self.statusText = "未连接"
            self.errorMessage = "搜索设备超时，请确认设备在附近且未被其他设备占用"
        }
    }

    private func connectToPeripheral(_ target: CBPeripheral) {
        central.stopScan()
        isScanningForDevice = false
        peripheral = target
        target.delegate = self
        statusText = "正在连接…"
        central.connect(target, options: nil)
        scheduleConnectTimeout(seconds: 10) { [weak self] in
            guard let self, let p = self.peripheral, !self.isConnected else { return }
            if p.state == .connecting || p.state == .connected {
                self.central.cancelPeripheralConnection(p)
            }
            self.isConnected = false
            self.statusText = "连接超时"
            self.errorMessage = "连接设备超时"
        }
    }

    private func scheduleConnectTimeout(seconds: TimeInterval, work: @escaping () -> Void) {
        connectTimeoutWorkItem?.cancel()
        let item = DispatchWorkItem { work() }
        connectTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    // MARK: - Commands

    func syncTime() {
        guard ensureConnectedForCommand() else { return }
        writeCommand(PVVXProtocol.makeTimeSyncCommand())
        progressText = "已发送本地时间同步指令"
    }

    func fetchHistory(count: UInt16 = 0xFFFF) {
        guard ensureConnectedForCommand() else { return }
        sessionRecords = []
        fetchedHistoryCount = 0
        isFetchingHistory = true
        isBusy = true
        errorMessage = nil
        progressText = "正在拉取离线记录… 已拉取 0 条"
        writeCommand(PVVXProtocol.makeFetchHistoryCommand(count: count))
        scheduleHistoryTimeout(seconds: 15)
    }

    func stopHistoryFetchAndImport() {
        finishHistoryImport(reason: "手动停止")
    }

    func readOffsets() {
        guard ensureConnectedForCommand() else { return }
        isBusy = true
        progressText = "正在读取设备配置…"
        writeCommand(PVVXProtocol.readConfigCommand)
        configTimeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.pendingCalibration == nil {
                self.isBusy = false
            }
            self.progressText = "读取设备配置超时"
        }
        configTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: item)
    }

    func saveOffsets(tempSteps: Int8, humiSteps: Int8) {
        guard ensureConnectedForCommand() else { return }
        pendingCalibration = (tempSteps, humiSteps)
        if let base = rawConfigData {
            applyPendingCalibrationIfPossible(base: base)
        } else {
            progressText = "正在读取设备配置以校准…"
            readOffsets()
        }
    }

    private func applyPendingCalibrationIfPossible(base: Data) {
        guard let pending = pendingCalibration,
              let updated = PVVXProtocol.buildUpdatedConfig(base: base, tempOffsetSteps: pending.temp, humiOffsetSteps: pending.humi) else {
            return
        }
        pendingCalibration = nil
        let optimistic = PVVXDeviceOffsets(tempOffsetSteps: pending.temp, humiOffsetSteps: pending.humi)
        let usesResponse = characteristic?.properties.contains(.write) ?? true
        pendingWrittenOffsets = usesResponse ? optimistic : nil
        writeCommand(updated)
        if !usesResponse {
            offsets = optimistic
        }
        progressText = String(format: "正在写入校准（温度 %+.1f°C，湿度 %+.0f%%）…", optimistic.tempOffsetC, optimistic.humiOffsetPercent)
    }

    private func ensureConnectedForCommand() -> Bool {
        guard isConnected, peripheral?.state == .connected else {
            errorMessage = "设备未连接，请先连接设备"
            return false
        }
        return true
    }

    private func writeCommand(_ data: Data) {
        guard let p = peripheral, p.state == .connected, isCharacteristicReady, let char = characteristic else {
            pendingCommands.append(data)
            return
        }
        let type: CBCharacteristicWriteType = char.properties.contains(.write) ? .withResponse : .withoutResponse
        p.writeValue(data, for: char, type: type)
    }

    private func flushPendingCommands() {
        guard isCharacteristicReady, !pendingCommands.isEmpty else { return }
        let queued = pendingCommands
        pendingCommands.removeAll()
        for command in queued {
            writeCommand(command)
        }
    }

    private func scheduleHistoryTimeout(seconds: TimeInterval) {
        historyTimeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.finishHistoryImport(reason: "接收结束（超时收尾）")
        }
        historyTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func finishHistoryImport(reason: String) {
        guard isFetchingHistory else { return }
        isFetchingHistory = false
        historyTimeoutWorkItem?.cancel()
        historyTimeoutWorkItem = nil
        isBusy = false

        let sortedSession = sessionRecords.sorted { $0.timestamp < $1.timestamp }
        let existingKeys = Set(history.map { HistoryKey(count: $0.count, timestamp: $0.timestamp) })
        let newUniqueCount = sortedSession.filter { !existingKeys.contains(HistoryKey(count: $0.count, timestamp: $0.timestamp)) }.count

        var merged = history
        for record in sortedSession {
            mergeIntoHistory(&merged, record: record)
        }
        history = merged.sorted { $0.timestamp < $1.timestamp }
        fetchedHistoryCount = sortedSession.count
        let syncDate = Date()
        lastHistorySyncDate = syncDate
        UserDefaults.standard.set(syncDate, forKey: Self.lastHistorySyncKey)
        progressText = "导入完成：新增/合并 \(newUniqueCount) 条记录（本次共 \(sortedSession.count) 条）"
        if !reason.contains("设备") && reason != "已取消" {
            progressText += " · \(reason)"
        }
        onHistoryImported?(sortedSession)
    }

    private struct HistoryKey: Hashable {
        let count: UInt16
        let timestamp: Date
    }

    private func mergeIntoHistory(_ target: inout [PVVXHistoryRecord], record: PVVXHistoryRecord) {
        if let idx = target.firstIndex(where: { $0.count == record.count && $0.timestamp == record.timestamp }) {
            target[idx] = record
        } else {
            target.append(record)
        }
    }

    private func normalizedHex(_ text: String) -> String {
        String(text.uppercased().filter { $0.isHexDigit })
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if shouldConnectWhenReady, !isConnected, peripheral == nil || peripheral?.state != .connected {
                beginPeripheralLookup()
            }
        case .poweredOff:
            isConnected = false
            isCharacteristicReady = false
            statusText = "蓝牙已关闭"
            errorMessage = "请开启手机蓝牙后重试"
        case .unauthorized:
            statusText = "蓝牙权限未授权"
            errorMessage = "请在系统设置中允许 SenseHome 使用蓝牙"
        case .unsupported:
            statusText = "不支持蓝牙"
            errorMessage = "当前设备不支持 BLE"
        default:
            statusText = "蓝牙状态初始化中…"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard shouldConnectWhenReady, self.peripheral == nil || self.peripheral?.state != .connected else { return }
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let idString = peripheral.identifier.uuidString
        let normalizedRequested = normalizedHex(requestedIdentifier)
        let normalizedMAC = normalizedHex(requestedMAC)

        var advertisementHex = ""
        if let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
            advertisementHex += HexCodec.compactString(from: mfg)
        }
        if let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
            for value in serviceData.values {
                advertisementHex += HexCodec.compactString(from: value)
            }
        }
        let normalizedAdv = normalizedHex(advertisementHex)

        var matched = false
        if !requestedIdentifier.isEmpty {
            if idString.caseInsensitiveCompare(requestedIdentifier) == .orderedSame {
                matched = true
            } else if (!localName.isEmpty && localName.caseInsensitiveCompare(requestedIdentifier) == .orderedSame)
                        || (peripheral.name?.caseInsensitiveCompare(requestedIdentifier) == .orderedSame) {
                matched = true
            } else if normalizedRequested.count == 12 && normalizedAdv.contains(normalizedRequested) {
                matched = true
            } else if !localName.isEmpty && normalizedHex(localName) == normalizedRequested && normalizedRequested.count >= 6 {
                matched = true
            }
        }
        if !matched, normalizedMAC.count == 12 {
            if normalizedAdv.contains(normalizedMAC) || (localName.contains(":") && normalizedHex(localName) == normalizedMAC) {
                matched = true
            }
        }
        guard matched else { return }
        connectToPeripheral(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectTimeoutWorkItem?.cancel()
        self.peripheral = peripheral
        peripheral.delegate = self
        isConnected = true
        statusText = "已连接，正在发现服务…"
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectTimeoutWorkItem?.cancel()
        isConnected = false
        isCharacteristicReady = false
        isBusy = false
        shouldConnectWhenReady = false
        statusText = "连接失败"
        errorMessage = error?.localizedDescription ?? "无法连接设备"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        historyTimeoutWorkItem?.cancel()
        configTimeoutWorkItem?.cancel()
        connectTimeoutWorkItem?.cancel()
        isConnected = false
        isCharacteristicReady = false
        isBusy = false
        isFetchingHistory = false
        characteristic = nil
        if shouldConnectWhenReady {
            shouldConnectWhenReady = false
            statusText = "连接已断开"
            if let error { errorMessage = error.localizedDescription }
        } else if error != nil {
            statusText = "连接已断开"
        } else {
            statusText = "未连接"
        }
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            errorMessage = "发现服务失败：\(error.localizedDescription)"
            statusText = "服务发现失败"
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            errorMessage = "未检测到 PVVX 专用服务 (0x1F10)。该设备可能是纯广播固件（ATC1441 / BTHome 等），无法使用校时、离线历史和偏移校准。"
            statusText = "非 PVVX 固件"
            isConnected = false
            isCharacteristicReady = false
            isBusy = false
            shouldConnectWhenReady = false
            return
        }
        statusText = "正在查找特征值…"
        peripheral.discoverCharacteristics([characteristicUUID], for: service)
        if let infoService = peripheral.services?.first(where: { $0.uuid == deviceInfoServiceUUID }) {
            peripheral.discoverCharacteristics([firmwareCharacteristicUUID, hardwareCharacteristicUUID], for: infoService)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if service.uuid == deviceInfoServiceUUID {
            guard error == nil, let chars = service.characteristics else { return }
            for char in chars where char.uuid == firmwareCharacteristicUUID || char.uuid == hardwareCharacteristicUUID {
                peripheral.readValue(for: char)
            }
            return
        }
        if let error {
            errorMessage = "发现特征值失败：\(error.localizedDescription)"
            statusText = "特征值发现失败"
            return
        }
        guard service.uuid == serviceUUID,
              let char = service.characteristics?.first(where: { $0.uuid == characteristicUUID }) else {
            errorMessage = "未找到 PVVX 数据特征值 (0x1F1F)"
            statusText = "未找到特征值"
            return
        }
        characteristic = char
        peripheral.setNotifyValue(true, for: char)
        isCharacteristicReady = true
        statusText = "已连接 · 就绪"
        flushPendingCommands()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            errorMessage = "通知订阅失败：\(error.localizedDescription)"
        }
        if characteristic.uuid == characteristicUUID, characteristic.isNotifying {
            isCharacteristicReady = true
            if isConnected { statusText = "已连接 · 就绪" }
            flushPendingCommands()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            errorMessage = "写入失败：\(error.localizedDescription)"
            progressText = "写入指令失败"
            pendingWrittenOffsets = nil
            isBusy = false
            return
        }
        if let written = pendingWrittenOffsets {
            offsets = written
            pendingWrittenOffsets = nil
            progressText = String(format: "校准已保存（温度 %+.1f°C，湿度 %+.0f%%）", written.tempOffsetC, written.humiOffsetPercent)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            errorMessage = "接收数据错误：\(error.localizedDescription)"
            return
        }
        guard let data = characteristic.value, !data.isEmpty else { return }

        if characteristic.uuid == firmwareCharacteristicUUID {
            firmwareVersion = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"))
            return
        }
        if characteristic.uuid == hardwareCharacteristicUUID {
            hardwareVersion = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"))
            return
        }
        guard characteristic.uuid == characteristicUUID else { return }
        lastResponseHex = HexCodec.string(from: data)

        switch data[0] {
        case 0x35:
            if PVVXProtocol.isHistoryEnd(data) {
                finishHistoryImport(reason: "设备结束包")
                return
            }
            if let record = PVVXProtocol.parseHistoryRecord(data) {
                if let existingIdx = sessionRecords.firstIndex(where: { $0.count == record.count && $0.timestamp == record.timestamp }) {
                    sessionRecords[existingIdx] = record
                } else {
                    sessionRecords.append(record)
                }
                mergeIntoHistory(&history, record: record)
                fetchedHistoryCount = sessionRecords.count
                progressText = "已拉取 \(sessionRecords.count) 条离线记录…"
                if isFetchingHistory {
                    scheduleHistoryTimeout(seconds: 6)
                }
            }
        case 0x55:
            guard data.count >= 9, let parsed = PVVXProtocol.parseOffsets(data) else { return }
            configTimeoutWorkItem?.cancel()
            configTimeoutWorkItem = nil
            rawConfigData = data
            offsets = parsed
            if pendingCalibration != nil {
                applyPendingCalibrationIfPossible(base: data)
            } else {
                isBusy = false
                progressText = String(format: "当前校准：温度 %+.1f°C，湿度 %+.0f%%", parsed.tempOffsetC, parsed.humiOffsetPercent)
            }
        default:
            break
        }
    }
}
