import Foundation
import Combine

struct SenseHomeBackup: Codable, Equatable {
    var format: String
    var version: Int
    var exportedAt: Date
    var devices: [SensorDevice]
    var rooms: [String]
    var history: [String: [HistorySample]]
    var customRules: [CustomDecoderRule]
    var alertRules: [String: DeviceAlertConfig]
    var alertHistory: [AlertEvent]?
    var weatherSettings: WeatherSettings
    var webhookConfig: WebhookConfig?

    init(format: String = "SenseHomeBackup", version: Int = 1, exportedAt: Date = Date(),
         devices: [SensorDevice], rooms: [String], history: [String: [HistorySample]],
         customRules: [CustomDecoderRule], alertRules: [String: DeviceAlertConfig],
         alertHistory: [AlertEvent]? = nil, weatherSettings: WeatherSettings,
         webhookConfig: WebhookConfig? = nil) {
        self.format = format
        self.version = version
        self.exportedAt = exportedAt
        self.devices = devices
        self.rooms = rooms
        self.history = history
        self.customRules = customRules
        self.alertRules = alertRules
        self.alertHistory = alertHistory
        self.weatherSettings = weatherSettings
        self.webhookConfig = webhookConfig
    }
}

enum BackupError: LocalizedError, Equatable {
    case invalidFormat
    case unsupportedVersion(Int)
    case corrupt(String)

    var errorDescription: String? {
        switch self {
        case .invalidFormat: return "不是有效的 SenseHome 备份文件"
        case .unsupportedVersion(let version): return "不支持的备份版本：\(version)"
        case .corrupt(let reason): return "备份文件校验失败：\(reason)"
        }
    }
}

final class BackupService: ObservableObject {
    let store: DeviceStore
    let settings: SettingsStore

    init(store: DeviceStore, settings: SettingsStore) {
        self.store = store
        self.settings = settings
    }

    func makeBackupData(now: Date = Date()) throws -> Data {
        let backup = SenseHomeBackup(
            exportedAt: now, devices: store.devices, rooms: store.rooms, history: store.history,
            customRules: settings.customRules, alertRules: settings.alertRules,
            alertHistory: settings.alertHistory, weatherSettings: settings.weatherSettings,
            webhookConfig: settings.webhookConfig
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(backup)
    }

    func validateBackup(_ data: Data) throws -> SenseHomeBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: SenseHomeBackup
        do {
            backup = try decoder.decode(SenseHomeBackup.self, from: data)
        } catch {
            throw BackupError.corrupt(error.localizedDescription)
        }
        guard backup.format == "SenseHomeBackup" else { throw BackupError.invalidFormat }
        guard backup.version == 1 else { throw BackupError.unsupportedVersion(backup.version) }
        guard backup.devices.count <= 500, backup.rooms.count <= 100 else {
            throw BackupError.corrupt("设备或房间数量超出限制")
        }
        guard Set(backup.devices.map { $0.deviceKey }).count == backup.devices.count else {
            throw BackupError.corrupt("设备标识重复")
        }
        for samples in backup.history.values {
            guard samples.allSatisfy({ $0.temperatureC.isFinite && $0.humidityPercent.isFinite }) else {
                throw BackupError.corrupt("历史记录包含非法数值")
            }
        }
        return backup
    }

    func applyBackup(_ backup: SenseHomeBackup) {
        store.restore(devices: backup.devices, rooms: backup.rooms, history: backup.history)
        settings.weatherSettings = backup.weatherSettings
        if let webhook = backup.webhookConfig { settings.webhookConfig = webhook }
        settings.alertRules = backup.alertRules
        settings.alertHistory = Array((backup.alertHistory ?? []).prefix(100))
        settings.replaceCustomRules(backup.customRules)
        let sampleCount = backup.history.values.reduce(0) { $0 + $1.count }
        settings.backupStatus = "已还原 \(backup.devices.count) 台设备、\(sampleCount) 条历史记录"
        store.updateWidgetSnapshot(weather: backup.weatherSettings.cachedWeather)
    }

    @discardableResult
    func importBackup(data: Data) throws -> SenseHomeBackup {
        let backup = try validateBackup(data)
        applyBackup(backup)
        store.flush()
        settings.flush()
        return backup
    }

    func suggestedFilename(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return "SenseHome-Backup-\(formatter.string(from: now)).json"
    }
}
