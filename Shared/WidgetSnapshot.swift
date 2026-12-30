import Foundation

struct OutdoorWeatherSnapshot: Codable, Equatable {
    var temperatureC: Double
    var humidityPercent: Double
    var description: String
    var symbolName: String
    var cityName: String
    var maxTemperatureC: Double
    var minTemperatureC: Double
    var timestamp: Date
}

struct WidgetSensorSummary: Codable, Equatable, Identifiable {
    var id: String { deviceKey }
    var deviceKey: String
    var name: String
    var room: String
    var temperatureC: Double?
    var humidityPercent: Double?
    var batteryPercent: Int?

    init(deviceKey: String, name: String, room: String,
         temperatureC: Double? = nil, humidityPercent: Double? = nil, batteryPercent: Int? = nil) {
        self.deviceKey = deviceKey
        self.name = name
        self.room = room
        self.temperatureC = temperatureC
        self.humidityPercent = humidityPercent
        self.batteryPercent = batteryPercent
    }
}

struct WidgetSnapshot: Codable, Equatable {
    var updatedAt: Date
    var primary: WidgetSensorSummary?
    var rooms: [WidgetSensorSummary]
    var weather: OutdoorWeatherSnapshot?
}

enum SnapshotStore {
    static let appGroupID = "group.com.sensehome.app"
    static let fileName = "widget-snapshot.json"

    static func directoryURL() -> URL {
        if let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return shared
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return documents.appendingPathComponent("SenseHomeSharedFallback", isDirectory: true)
    }

    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        do {
            let directory = directoryURL()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: directory.appendingPathComponent(fileName), options: .atomic)
            UserDefaults(suiteName: appGroupID)?.set(data, forKey: fileName)
            return true
        } catch {
            return false
        }
    }

    static func load() -> WidgetSnapshot? {
        let decoder = JSONDecoder()
        let fileURL = directoryURL().appendingPathComponent(fileName)
        if let data = try? Data(contentsOf: fileURL), let value = try? decoder.decode(WidgetSnapshot.self, from: data) {
            return value
        }
        if let data = UserDefaults(suiteName: appGroupID)?.data(forKey: fileName) {
            return try? decoder.decode(WidgetSnapshot.self, from: data)
        }
        return nil
    }
}
