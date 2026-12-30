import Foundation
import Combine

final class DeviceStore: ObservableObject {
    @Published var devices: [SensorDevice] = [] { didSet { saveDevices() } }
    @Published var history: [String: [HistorySample]] = [:] { didSet { saveHistory() } }
    @Published var rooms: [String] = ["客厅", "卧室", "书房"] { didSet { UserDefaults.standard.set(rooms, forKey: Keys.rooms) } }
    @Published var isDemoMode = false

    private enum Keys {
        static let devices = "sensehome.devices.v1"
        static let history = "sensehome.history.v1"
        static let rooms = "sensehome.rooms.v1"
    }

    private var demoTimer: Timer?
    private var saveWorkItem: DispatchWorkItem?

    init() {
        if let data = UserDefaults.standard.data(forKey: Keys.devices),
           let decoded = try? JSONDecoder().decode([SensorDevice].self, from: data) {
            devices = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([String: [HistorySample]].self, from: data) {
            history = decoded
        }
        if let savedRooms = UserDefaults.standard.stringArray(forKey: Keys.rooms), !savedRooms.isEmpty {
            rooms = savedRooms
        }
    }

    deinit { demoTimer?.invalidate() }

    var sortedDevices: [SensorDevice] {
        devices.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.displayName.localizedCompare(rhs.displayName) == .orderedAscending
        }
    }

    var primaryDevice: SensorDevice? {
        devices.first(where: { $0.isPrimary && $0.lastReading != nil }) ?? devices.first(where: { $0.lastReading != nil })
    }

    func device(withKey key: String) -> SensorDevice? {
        devices.first(where: { $0.deviceKey == key })
    }

    @discardableResult
    func upsert(reading: SensorReading, rssi: Int) -> String {
        if isDemoMode && !reading.deviceKey.hasPrefix("DEMO-") { return "" }
        let index = devices.firstIndex(where: { $0.deviceKey == reading.deviceKey || (!reading.macAddress.isEmpty && $0.macAddress == reading.macAddress) })
        var updated = reading
        updated.rssi = rssi
        if let index {
            var device = devices[index]
            if device.customName == nil || device.customName?.isEmpty == true { device.name = reading.name }
            device.protocolName = reading.protocolName
            if !reading.macAddress.isEmpty { device.macAddress = reading.macAddress }
            device.lastRawHex = reading.rawHex
            if !reading.isEncrypted {
                device.lastReading = updated
                appendSample(for: device.deviceKey, timestamp: reading.timestamp, temperature: reading.temperatureC, humidity: reading.humidityPercent, mv: reading.batteryMv)
            }
            devices[index] = device
        } else {
            let initialRoom = rooms.first ?? "客厅"
            let device = SensorDevice(deviceKey: reading.deviceKey, name: reading.name, customName: nil, room: initialRoom,
                                      protocolName: reading.protocolName, peripheralID: reading.deviceKey, macAddress: reading.macAddress,
                                      pinned: false, isPrimary: devices.isEmpty, lastReading: reading.isEncrypted ? nil : updated, lastRawHex: reading.rawHex)
            devices.append(device)
            if !reading.isEncrypted {
                appendSample(for: reading.deviceKey, timestamp: reading.timestamp, temperature: reading.temperatureC, humidity: reading.humidityPercent, mv: reading.batteryMv)
            }
        }
        return updated.deviceKey
    }

    func updateExisting(reading: SensorReading, rssi: Int) {
        let matchesExisting = devices.contains { $0.deviceKey == reading.deviceKey || (!reading.macAddress.isEmpty && $0.macAddress == reading.macAddress) }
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
        devices[index].customName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            devices[index].room = room
            if !rooms.contains(room) { rooms.append(room) }
        }
    }

    func setPrimary(deviceKey: String) {
        for index in devices.indices { devices[index].isPrimary = devices[index].deviceKey == deviceKey }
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
            } else {
                combined.append(HistorySample(timestamp: record.timestamp, temperatureC: record.temperatureC, humidityPercent: record.humidityPercent, batteryMv: record.batteryMv))
            }
        }
        combined.sort { $0.timestamp < $1.timestamp }
        if combined.count > 5000 { combined.removeFirst(combined.count - 5000) }
        history[deviceKey] = combined
    }

    func samples(for deviceKey: String, range: DetailRange) -> [HistorySample] {
        let cutoff = Date().addingTimeInterval(-range.timeInterval)
        let filtered = (history[deviceKey] ?? []).filter { $0.timestamp >= cutoff }
        let maxPoints = range == .month ? 420 : (range == .week ? 320 : 400)
        guard filtered.count > maxPoints else { return filtered }
        let stride = Double(filtered.count - 1) / Double(maxPoints - 1)
        return (0..<maxPoints).compactMap { filtered[Int(Double($0) * stride)] }
    }

    func exportCSV(device: SensorDevice, samples: [HistorySample]) -> URL? {
        var text = "timestamp,temperature_c,humidity_percent,battery_mv\n"
        let formatter = ISO8601DateFormatter()
        for sample in samples {
            text += "\(formatter.string(from: sample.timestamp)),\(String(format: "%.2f", sample.temperatureC)),\(String(format: "%.2f", sample.humidityPercent)),\(sample.batteryMv)\n"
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
        let summaries = sortedDevices.prefix(4).compactMap { device -> WidgetSensorSummary? in
            guard let reading = device.lastReading else { return nil }
            return WidgetSensorSummary(deviceKey: device.deviceKey, name: device.displayName, room: device.room,
                                       temperatureC: reading.temperatureC, humidityPercent: reading.humidityPercent,
                                       batteryPercent: reading.batteryPercent)
        }
        let primarySummary = primary.flatMap { p -> WidgetSensorSummary? in
            guard let r = p.lastReading else { return nil }
            return WidgetSensorSummary(deviceKey: p.deviceKey, name: p.displayName, room: p.room,
                                       temperatureC: r.temperatureC, humidityPercent: r.humidityPercent, batteryPercent: r.batteryPercent)
        }
        let roomsSummary = summaries.filter { $0.id != primarySummary?.id }.prefix(3)
        _ = SnapshotStore.save(WidgetSnapshot(updatedAt: Date(), primary: primarySummary, rooms: Array(roomsSummary), weather: weather?.snapshot))
    }

    func setDemoMode(_ enabled: Bool) {
        demoTimer?.invalidate()
        demoTimer = nil
        isDemoMode = enabled
        if enabled {
            devices.removeAll { $0.deviceKey.hasPrefix("DEMO-") }
            injectDemoDevices()
            demoTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                self?.tickDemo()
            }
        } else {
            devices.removeAll { $0.deviceKey.hasPrefix("DEMO-") }
        }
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
            let reading = SensorReading(deviceKey: key, macAddress: "A4:C1:38:AA:CC:\(70 + offset)", name: name,
                                        protocolName: proto, temperatureC: currentT, humidityPercent: currentH,
                                        batteryPercent: battery, batteryMv: 2920 - offset * 40, counter: 10, flags: 0,
                                        rawHex: "DEMO \(spec.1)", timestamp: now, rssi: -48 - offset * 9)
            let device = SensorDevice(deviceKey: key, name: name, customName: nil, room: room, protocolName: proto,
                                      peripheralID: UUID().uuidString, macAddress: reading.macAddress, pinned: offset == 0,
                                      isPrimary: offset == 0, lastReading: reading, lastRawHex: reading.rawHex)
            devices.append(device)
            var points: [HistorySample] = []
            for i in (0..<1440).reversed() {
                let t = now.addingTimeInterval(-Double(i) * 30 * 60)
                let phase = Double(i) / 12.0 + Double(offset)
                let temp = baseT + 2.4 * sin(phase / 2.0) + Double.random(in: -0.12...0.12)
                let hum = baseH + 5.0 * cos(phase / 2.0) + Double.random(in: -0.3...0.3)
                points.append(HistorySample(timestamp: t, temperatureC: temp, humidityPercent: hum, batteryMv: 2920 - offset * 40))
            }
            history[key] = points
        }
    }

    private func tickDemo() {
        let now = Date()
        for index in devices.indices where devices[index].deviceKey.hasPrefix("DEMO-") {
            guard var reading = devices[index].lastReading else { continue }
            let phase = now.timeIntervalSince1970 / 600
            reading.temperatureC = (reading.temperatureC + 0.03 * sin(phase)).rounded(toPlaces: 2)
            reading.humidityPercent = min(85, max(25, reading.humidityPercent + 0.08 * cos(phase))).rounded(toPlaces: 1)
            reading.timestamp = now
            reading.rssi = max(-85, reading.rssi + Int.random(in: -1...1))
            devices[index].lastReading = reading
            appendSample(for: reading.deviceKey, timestamp: now, temperature: reading.temperatureC, humidity: reading.humidityPercent, mv: reading.batteryMv)
        }
    }

    private func appendSample(for key: String, timestamp: Date, temperature: Double, humidity: Double, mv: Int) {
        var samples = history[key] ?? []
        if let last = samples.last, abs(last.timestamp.timeIntervalSince(timestamp)) < 20 {
            samples[samples.count - 1] = HistorySample(timestamp: timestamp, temperatureC: temperature, humidityPercent: humidity, batteryMv: mv)
        } else {
            samples.append(HistorySample(timestamp: timestamp, temperatureC: temperature, humidityPercent: humidity, batteryMv: mv))
        }
        let cutoff = Date().addingTimeInterval(-31 * 24 * 3600)
        samples = samples.filter { $0.timestamp >= cutoff }
        history[key] = samples
    }

    private func saveDevices() {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        UserDefaults.standard.set(data, forKey: Keys.devices)
    }

    private func saveHistory() {
        let snapshot = history
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let data = try? JSONEncoder().encode(snapshot) else { return }
            UserDefaults.standard.set(data, forKey: Keys.history)
        }
        saveWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0, execute: item)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}
