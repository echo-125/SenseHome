import Foundation
import Combine

final class DeviceStore: ObservableObject {
    enum Keys {
        static let devices = "sensehome.devices.v1"
        static let history = "sensehome.history.v1"
        static let rooms = "sensehome.rooms.v1"
    }

    @Published var devices: [SensorDevice] = [] {
        didSet { scheduleSaveDevices() }
    }
    @Published var history: [String: [HistorySample]] = [:] {
        didSet { scheduleSaveHistory() }
    }
    @Published var rooms: [String] = ["客厅", "卧室", "书房"] {
        didSet { scheduleSaveRooms() }
    }

    var onDeviceUpdated: ((SensorDevice) -> Void)?

    private let defaults: UserDefaults
    private var demoActive = false
    private var demoTimer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.devices),
           let decoded = try? JSONDecoder().decode([SensorDevice].self, from: data) {
            self.devices = decoded
        }
        var didCleanHistory = false
        if let data = defaults.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([String: [HistorySample]].self, from: data) {
            let cleaned = Self.cleanedHistory(decoded)
            self.history = cleaned
            didCleanHistory = cleaned != decoded
        }
        if let savedRooms = defaults.stringArray(forKey: Keys.rooms), !savedRooms.isEmpty {
            self.rooms = savedRooms
        }
        if didCleanHistory {
            saveHistoryImmediate()
        }
    }

    deinit {
        demoTimer?.invalidate()
    }

    private static func cleanedHistory(_ raw: [String: [HistorySample]]) -> [String: [HistorySample]] {
        var result: [String: [HistorySample]] = [:]
        for (key, samples) in raw {
            let filtered = samples.filter { !($0.temperatureC == 0.0 && $0.humidityPercent == 0.0) }
            if !filtered.isEmpty { result[key] = filtered }
        }
        return result
    }

    var sortedDevices: [SensorDevice] {
        devices.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.displayName.localizedCompare(rhs.displayName) == .orderedAscending
        }
    }

    var primaryDevice: SensorDevice? {
        devices.first(where: { $0.isPrimary && $0.lastReading != nil }) ??
            devices.first(where: { $0.isPrimary }) ??
            devices.first(where: { $0.lastReading != nil }) ?? devices.first
    }

    func device(withKey key: String) -> SensorDevice? {
        devices.first(where: { $0.deviceKey == key })
    }

    @discardableResult
    func upsert(reading: SensorReading, rssi: Int) -> String {
        if demoActive && !reading.deviceKey.hasPrefix("DEMO-") { return "" }
        var incoming = reading
        incoming.rssi = rssi
        let index = devices.firstIndex(where: {
            $0.deviceKey == incoming.deviceKey ||
                (!incoming.macAddress.isEmpty && $0.macAddress == incoming.macAddress)
        })
        if let index {
            var device = devices[index]
            device.lastRawHex = incoming.rawHex
            if !incoming.macAddress.isEmpty { device.macAddress = incoming.macAddress }
            if device.customName == nil || device.customName?.isEmpty == true {
                if !incoming.name.isEmpty { device.name = incoming.name }
            }
            device.protocolName = incoming.protocolName
            if incoming.isEncrypted {
                if device.lastReading == nil { device.lastReading = incoming }
            } else {
                let merged: SensorReading
                if let existing = device.lastReading {
                    merged = existing.merging(incoming)
                } else {
                    merged = incoming
                }
                device.lastReading = merged
                appendSampleIfNeeded(for: device.deviceKey, incoming: incoming, merged: merged)
            }
            devices[index] = device
            let updated = device
            onDeviceUpdated?(updated)
            return updated.deviceKey
        }

        let initialRoom = rooms.first ?? "客厅"
        let device = SensorDevice(deviceKey: incoming.deviceKey, name: incoming.name, customName: nil,
                                  room: initialRoom, protocolName: incoming.protocolName,
                                  peripheralID: incoming.deviceKey, macAddress: incoming.macAddress,
                                  pinned: false, isPrimary: devices.isEmpty, lastReading: incoming,
                                  lastRawHex: incoming.rawHex)
        devices.append(device)
        if !incoming.isEncrypted {
            appendSampleIfNeeded(for: incoming.deviceKey, incoming: incoming, merged: incoming)
            let updated = device
            onDeviceUpdated?(updated)
        }
        return incoming.deviceKey
    }

    func updateExisting(reading: SensorReading, rssi: Int) {
        let matchesExisting = devices.contains {
            $0.deviceKey == reading.deviceKey ||
                (!reading.macAddress.isEmpty && $0.macAddress == reading.macAddress)
        }
        guard matchesExisting else { return }
        _ = upsert(reading: reading, rssi: rssi)
    }

    func addDiscovered(_ discovered: DiscoveredPeripheral, name: String, room: String) {
        guard let reading = discovered.reading else { return }
        var named = reading
        named.name = name.isEmpty ? reading.name : name
        let key = upsert(reading: named, rssi: discovered.rssi)
        if let index = devices.firstIndex(where: { $0.deviceKey == key }) {
            devices[index].room = room
            devices[index].customName = name.isEmpty ? nil : name
            devices[index].peripheralID = discovered.peripheralID
        }
        if !rooms.contains(room) { rooms.append(room) }
    }

    func updateMetadata(deviceKey: String, name: String, room: String) {
        guard let index = devices.firstIndex(where: { $0.deviceKey == deviceKey }) else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        devices[index].customName = trimmedName.isEmpty ? nil : trimmedName
        let trimmedRoom = room.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRoom.isEmpty {
            devices[index].room = trimmedRoom
            if !rooms.contains(trimmedRoom) { rooms.append(trimmedRoom) }
        }
    }

    func setPrimary(deviceKey: String) {
        for index in devices.indices {
            devices[index].isPrimary = devices[index].deviceKey == deviceKey
        }
    }

    func togglePin(deviceKey: String) {
        guard let index = devices.firstIndex(where: { $0.deviceKey == deviceKey }) else { return }
        devices[index].pinned.toggle()
    }

    func delete(deviceKey: String) {
        devices.removeAll { $0.deviceKey == deviceKey }
        history.removeValue(forKey: deviceKey)
    }

    func addRoom(_ room: String) {
        let trimmed = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !rooms.contains(trimmed) else { return }
        rooms.append(trimmed)
    }

    func importHistory(deviceKey: String, records: [PVVXHistoryRecord]) {
        var combined = history[deviceKey] ?? []
        for record in records {
            if let idx = combined.firstIndex(where: { abs($0.timestamp.timeIntervalSince(record.timestamp)) < 1 }) {
                combined[idx].temperatureC = record.temperatureC
                combined[idx].humidityPercent = record.humidityPercent
                combined[idx].batteryMv = record.batteryMv
            } else if !(record.temperatureC == 0.0 && record.humidityPercent == 0.0) {
                combined.append(HistorySample(timestamp: record.timestamp, temperatureC: record.temperatureC,
                                              humidityPercent: record.humidityPercent, batteryMv: record.batteryMv))
            }
        }
        combined.sort { $0.timestamp < $1.timestamp }
        if combined.count > 5000 { combined.removeFirst(combined.count - 5000) }
        history[deviceKey] = combined
    }

    func restore(devices: [SensorDevice], rooms: [String], history: [String: [HistorySample]]) {
        self.devices = devices
        self.rooms = rooms.isEmpty ? ["客厅", "卧室", "书房"] : rooms
        self.history = Self.cleanedHistory(history)
        for device in self.devices {
            if let reading = device.lastReading {
                onDeviceUpdated?(device)
            }
        }
    }

    func samples(for deviceKey: String, range: DetailRange) -> [HistorySample] {
        let cutoff = Date().addingTimeInterval(-range.timeInterval)
        let filtered = (history[deviceKey] ?? []).filter {
            $0.timestamp >= cutoff && !($0.temperatureC == 0.0 && $0.humidityPercent == 0.0)
        }
        let maxPoints = range == .month ? 420 : (range == .week ? 320 : 400)
        guard filtered.count > maxPoints else { return filtered }
        let stride = Double(filtered.count - 1) / Double(maxPoints - 1)
        return (0..<maxPoints).compactMap { filtered[Int(Double($0) * stride)] }
    }

    func historySamples(for deviceKey: String) -> [HistorySample] {
        history[deviceKey] ?? []
    }

    func exportCSV(device: SensorDevice, samples: [HistorySample]) -> URL? {
        var text = "timestamp,temperature_c,humidity_percent,battery_mv\n"
        let formatter = ISO8601DateFormatter()
        for sample in samples {
            let mv = sample.batteryMv.map { String($0) } ?? ""
            text += "\(formatter.string(from: sample.timestamp)),\(String(format: "%.2f", sample.temperatureC)),\(String(format: "%.2f", sample.humidityPercent)),\(mv)\n"
        }
        let safeID = device.deviceKey.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SenseHome-\(safeID).csv")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch { return nil }
    }

    func updateWidgetSnapshot(weather: OutdoorWeather?) {
        let primary = primaryDevice
        func summary(for device: SensorDevice) -> WidgetSensorSummary? {
            guard let reading = device.lastReading else { return nil }
            return WidgetSensorSummary(deviceKey: device.deviceKey, name: device.displayName, room: device.room,
                                       temperatureC: reading.temperatureC, humidityPercent: reading.humidityPercent,
                                       batteryPercent: reading.batteryPercent)
        }
        let primarySummary = primary.flatMap { summary(for: $0) }
        let roomsSummary = sortedDevices.compactMap { device -> WidgetSensorSummary? in
            guard device.deviceKey != primary?.deviceKey else { return nil }
            return summary(for: device)
        }.prefix(3)
        let snapshot = WidgetSnapshot(updatedAt: Date(), primary: primarySummary, rooms: Array(roomsSummary), weather: weather?.snapshot)
        StorageQueue.async { _ = SnapshotStore.save(snapshot) }
    }

    func setDemoMode(_ enabled: Bool) {
        demoTimer?.invalidate()
        demoTimer = nil
        if enabled {
            removeDemoDevices()
            demoActive = true
            injectDemoDevices()
            demoTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                self?.tickDemo()
            }
        } else {
            removeDemoDevices()
        }
    }

    func removeDemoDevices() {
        demoTimer?.invalidate()
        demoTimer = nil
        demoActive = false
        devices.removeAll { $0.deviceKey.hasPrefix("DEMO-") }
        let demoKeys = history.keys.filter { $0.hasPrefix("DEMO-") }
        for key in demoKeys { history.removeValue(forKey: key) }
    }

    private func injectDemoDevices() {
        let now = Date()
        let specs: [(String, String, String, String, Double, Double, Int)] = [
            ("DEMO-LIVING-ATC", "ATC_AACC78", "客厅", SensorProtocolName.atc, 23.6, 48.0, 91),
            ("DEMO-BED-BTHOME", "BTHome_卧室", "卧室", SensorProtocolName.bthome, 21.8, 53.0, 86),
            ("DEMO-STUDY-ATC", "ATC_书房", "书房", SensorProtocolName.atc, 24.9, 45.0, 95)
        ]
        for (offset, spec) in specs.enumerated() {
            let (key, name, room, proto, baseT, baseH, battery) = spec
            let currentT = baseT + sin(Double(offset))
            let currentH = baseH + cos(Double(offset))
            let reading = SensorReading(deviceKey: key, macAddress: "A4:C1:38:AA:CC:\(70 + offset)",
                                        name: name, protocolName: proto, temperatureC: currentT,
                                        humidityPercent: currentH, batteryPercent: battery,
                                        batteryMv: 2920 - offset * 40, counter: 10, flags: 0,
                                        rawHex: "DEMO \(name)", timestamp: now, rssi: -48 - offset * 9)
            let device = SensorDevice(deviceKey: key, name: name, customName: nil, room: room, protocolName: proto,
                                      peripheralID: UUID().uuidString, macAddress: reading.macAddress,
                                      pinned: offset == 0, isPrimary: offset == 0, lastReading: reading,
                                      lastRawHex: reading.rawHex)
            devices.append(device)
            var points: [HistorySample] = []
            for i in (0..<1440).reversed() {
                let t = now.addingTimeInterval(-Double(i) * 30 * 60)
                let phase = Double(i) / 12.0 + Double(offset)
                let temp = baseT + 2.4 * sin(phase / 2.0) + Double.random(in: -0.12...0.12)
                let hum = baseH + 5.0 * cos(phase / 2.0) + Double.random(in: -0.3...0.3)
                points.append(HistorySample(timestamp: t, temperatureC: temp, humidityPercent: hum,
                                            batteryMv: 2920 - offset * 40))
            }
            history[key] = points
            onDeviceUpdated?(device)
        }
    }

    private func tickDemo() {
        let now = Date()
        for index in devices.indices where devices[index].deviceKey.hasPrefix("DEMO-") {
            guard var reading = devices[index].lastReading else { continue }
            let phase = now.timeIntervalSince1970 / 600
            if let current = reading.temperatureC {
                reading.temperatureC = (current + 0.03 * sin(phase)).rounded(toPlaces: 2)
            }
            if let current = reading.humidityPercent {
                reading.humidityPercent = min(85, max(25, current + 0.08 * cos(phase))).rounded(toPlaces: 1)
            }
            reading.timestamp = now
            reading.rssi = max(-85, reading.rssi + Int.random(in: -1...1))
            devices[index].lastReading = reading
            if let temp = reading.temperatureC, let hum = reading.humidityPercent {
                appendSampleDirect(for: reading.deviceKey, timestamp: now, temperature: temp, humidity: hum, mv: reading.batteryMv)
            }
            onDeviceUpdated?(devices[index])
        }
    }

    private func appendSampleIfNeeded(for key: String, incoming: SensorReading, merged: SensorReading) {
        guard !incoming.isEncrypted, incoming.hasEnvironmentalMetrics else { return }
        guard let temp = merged.temperatureC, let hum = merged.humidityPercent,
              temp.isFinite, hum.isFinite, !(temp == 0.0 && hum == 0.0) else { return }
        appendSampleDirect(for: key, timestamp: incoming.timestamp, temperature: temp, humidity: hum, mv: merged.batteryMv)
    }

    private func appendSampleDirect(for key: String, timestamp: Date, temperature: Double, humidity: Double, mv: Int?) {
        var samples = history[key] ?? []
        let sample = HistorySample(timestamp: timestamp, temperatureC: temperature, humidityPercent: humidity, batteryMv: mv)
        if let last = samples.last, abs(last.timestamp.timeIntervalSince(timestamp)) < 5 {
            samples[samples.count - 1] = sample
        } else if let last = samples.last, timestamp < last.timestamp {
            if abs(last.timestamp.timeIntervalSince(timestamp)) < 1 {
                samples[samples.count - 1] = sample
            } else {
                samples.append(sample)
                samples.sort { $0.timestamp < $1.timestamp }
            }
        } else {
            samples.append(sample)
        }
        let cutoff = Date().addingTimeInterval(-31 * 24 * 3600)
        samples = samples.filter { $0.timestamp >= cutoff }
        if samples.count > 5000 { samples.removeFirst(samples.count - 5000) }
        history[key] = samples
    }

    func flush() {
        let defaults = self.defaults
        let devices = self.devices
        let history = self.history
        let rooms = self.rooms
        StorageQueue.immediate(key: "devices") {
            if let data = try? JSONEncoder().encode(devices) { defaults.set(data, forKey: Keys.devices) }
        }
        StorageQueue.immediate(key: "history") {
            if let data = try? JSONEncoder().encode(history) { defaults.set(data, forKey: Keys.history) }
        }
        StorageQueue.immediate(key: "rooms") {
            defaults.set(rooms, forKey: Keys.rooms)
        }
    }

    private func scheduleSaveDevices() {
        let snapshot = devices
        let defaults = self.defaults
        StorageQueue.debounce(key: "devices", delay: 3.5) {
            if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: Keys.devices) }
        }
    }

    private func scheduleSaveHistory() {
        let snapshot = history
        let defaults = self.defaults
        StorageQueue.debounce(key: "history", delay: 4.0) {
            if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: Keys.history) }
        }
    }

    private func saveHistoryImmediate() {
        let snapshot = history
        let defaults = self.defaults
        StorageQueue.immediate(key: "history") {
            if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: Keys.history) }
        }
    }

    private func scheduleSaveRooms() {
        let snapshot = rooms
        let defaults = self.defaults
        StorageQueue.debounce(key: "rooms", delay: 0.5) {
            defaults.set(snapshot, forKey: Keys.rooms)
        }
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}
