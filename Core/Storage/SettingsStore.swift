import Foundation
import Combine

final class SettingsStore: ObservableObject {
    enum Keys {
        static let weather = "sensehome.settings.weather.v2"
        static let webhook = "sensehome.settings.webhook.v2"
        static let alertRules = "sensehome.settings.alertRules.v1"
        static let alertHistory = "sensehome.settings.alertHistory.v1"
        static let demoMode = "sensehome.settings.demoMode.v1"
        static let webhookLogs = "sensehome.settings.webhookLogs.v2"
        static let legacyWeatherInterval = "weatherRefreshIntervalMinutes"
        static let legacyWeatherURL = "weatherCustomURL"
        static let legacyWeatherCity = "weatherSelectedCity.v1"
        static let legacyWebhookConfig = "webhookConfig.v1"
        static let legacyWebhookLogs = "webhookLogs.v1"
    }

    @Published var weatherSettings: WeatherSettings {
        didSet { scheduleSaveWeather() }
    }
    @Published var webhookConfig: WebhookConfig {
        didSet { scheduleSaveWebhook() }
    }
    @Published var alertRules: [String: DeviceAlertConfig] {
        didSet { scheduleSaveAlertRules() }
    }
    @Published var alertHistory: [AlertEvent] {
        didSet { scheduleSaveAlertHistory() }
    }
    @Published var isDemoMode: Bool {
        didSet { scheduleSaveDemoMode() }
    }
    @Published var webhookLogs: [WebhookLog] {
        didSet { scheduleSaveWebhookLogs() }
    }
    @Published var customRules: [CustomDecoderRule]
    @Published var deviceDirectory: [DeviceDirectoryItem] = []
    @Published var backupStatus: String = ""

    @Published var isWeatherLoading: Bool = false
    @Published var weatherError: String?
    @Published var isWebhookSending: Bool = false
    @Published var webhookLastTestSummary: String = ""
    @Published var activeAlertTitles: [String: [String]] = [:]

    let registry: DecoderRegistry
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, registry: DecoderRegistry = .shared) {
        self.defaults = defaults
        self.registry = registry

        if let data = defaults.data(forKey: Keys.weather),
           let decoded = try? JSONDecoder().decode(WeatherSettings.self, from: data) {
            self.weatherSettings = decoded
        } else {
            var migrated = WeatherSettings()
            if let data = defaults.data(forKey: Keys.legacyWeatherCity),
               let city = try? JSONDecoder().decode(CitySearchResult.self, from: data) {
                migrated.mode = .manual
                migrated.manualCity = city
            }
            if let interval = defaults.object(forKey: Keys.legacyWeatherInterval) as? Int {
                migrated.refreshIntervalMinutes = max(1, min(24 * 60, interval))
            }
            migrated.customWeatherURL = defaults.string(forKey: Keys.legacyWeatherURL) ?? ""
            self.weatherSettings = migrated
        }

        if let data = defaults.data(forKey: Keys.webhook),
           let decoded = try? JSONDecoder().decode(WebhookConfig.self, from: data) {
            self.webhookConfig = decoded
        } else if let data = defaults.data(forKey: Keys.legacyWebhookConfig),
                  let decoded = try? JSONDecoder().decode(WebhookConfig.self, from: data) {
            self.webhookConfig = decoded
        } else {
            self.webhookConfig = WebhookConfig()
        }

        if let data = defaults.data(forKey: Keys.alertRules),
           let decoded = try? JSONDecoder().decode([String: DeviceAlertConfig].self, from: data) {
            self.alertRules = decoded
        } else {
            self.alertRules = [:]
        }

        if let data = defaults.data(forKey: Keys.alertHistory),
           let decoded = try? JSONDecoder().decode([AlertEvent].self, from: data) {
            self.alertHistory = Array(decoded.prefix(100))
        } else {
            self.alertHistory = []
        }

        self.isDemoMode = defaults.bool(forKey: Keys.demoMode)

        if let data = defaults.data(forKey: Keys.webhookLogs),
           let decoded = try? JSONDecoder().decode([WebhookLog].self, from: data) {
            self.webhookLogs = Array(decoded.prefix(20))
        } else if let data = defaults.data(forKey: Keys.legacyWebhookLogs),
                  let decoded = try? JSONDecoder().decode([WebhookLog].self, from: data) {
            self.webhookLogs = Array(decoded.prefix(20))
        } else {
            self.webhookLogs = []
        }

        self.customRules = registry.allRules()
    }

    func alertRule(for deviceKey: String) -> DeviceAlertConfig {
        alertRules[deviceKey] ?? DeviceAlertConfig()
    }

    func setAlertRule(_ rule: DeviceAlertConfig, for deviceKey: String) {
        alertRules[deviceKey] = rule
    }

    func recordAlerts(_ events: [AlertEvent]) {
        guard !events.isEmpty else { return }
        alertHistory.insert(contentsOf: events, at: 0)
        if alertHistory.count > 100 {
            alertHistory = Array(alertHistory.prefix(100))
        }
    }

    func recentAlerts(for deviceKey: String, limit: Int = 10) -> [AlertEvent] {
        Array(alertHistory.filter { $0.deviceKey == deviceKey }.prefix(limit))
    }

    func setActiveAlerts(_ titles: [String], for deviceKey: String) {
        if activeAlertTitles[deviceKey] != titles {
            activeAlertTitles[deviceKey] = titles
        }
    }

    func clearActiveAlerts(for deviceKey: String) {
        if activeAlertTitles[deviceKey] != nil {
            activeAlertTitles.removeValue(forKey: deviceKey)
        }
    }

    func saveCustomRule(_ rule: CustomDecoderRule) {
        registry.register(rule: rule)
        customRules = registry.allRules()
    }

    func removeCustomRule(id: UUID) {
        registry.remove(ruleID: id)
        customRules = registry.allRules()
    }

    func replaceCustomRules(_ rules: [CustomDecoderRule]) {
        registry.replaceAll(rules)
        customRules = registry.allRules()
    }

    func replaceRegistryRulesForBackup(_ rules: [CustomDecoderRule]) {
        replaceCustomRules(rules)
    }

    func flush() {
        let defaults = self.defaults
        let weather = weatherSettings
        let webhook = webhookConfig
        let rules = alertRules
        let history = alertHistory
        let demo = isDemoMode
        let logs = webhookLogs
        StorageQueue.immediate(key: "settings.weather") {
            if let data = try? JSONEncoder().encode(weather) { defaults.set(data, forKey: Keys.weather) }
        }
        StorageQueue.immediate(key: "settings.webhook") {
            if let data = try? JSONEncoder().encode(webhook) { defaults.set(data, forKey: Keys.webhook) }
        }
        StorageQueue.immediate(key: "settings.alertRules") {
            if let data = try? JSONEncoder().encode(rules) { defaults.set(data, forKey: Keys.alertRules) }
        }
        StorageQueue.immediate(key: "settings.alertHistory") {
            if let data = try? JSONEncoder().encode(history) { defaults.set(data, forKey: Keys.alertHistory) }
        }
        StorageQueue.immediate(key: "settings.demoMode") {
            defaults.set(demo, forKey: Keys.demoMode)
        }
        StorageQueue.immediate(key: "settings.webhookLogs") {
            if let data = try? JSONEncoder().encode(logs) { defaults.set(data, forKey: Keys.webhookLogs) }
        }
    }

    private func scheduleSaveWeather() {
        let value = weatherSettings
        let defaults = self.defaults
        StorageQueue.debounce(key: "settings.weather", delay: 0.6) {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Keys.weather) }
        }
    }

    private func scheduleSaveWebhook() {
        let value = webhookConfig
        let defaults = self.defaults
        StorageQueue.debounce(key: "settings.webhook", delay: 0.5) {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Keys.webhook) }
        }
    }

    private func scheduleSaveAlertRules() {
        let value = alertRules
        let defaults = self.defaults
        StorageQueue.debounce(key: "settings.alertRules", delay: 0.5) {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Keys.alertRules) }
        }
    }

    private func scheduleSaveAlertHistory() {
        let value = alertHistory
        let defaults = self.defaults
        StorageQueue.debounce(key: "settings.alertHistory", delay: 1.0) {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Keys.alertHistory) }
        }
    }

    private func scheduleSaveDemoMode() {
        let value = isDemoMode
        let defaults = self.defaults
        StorageQueue.debounce(key: "settings.demoMode", delay: 0.3) {
            defaults.set(value, forKey: Keys.demoMode)
        }
    }

    private func scheduleSaveWebhookLogs() {
        let value = webhookLogs
        let defaults = self.defaults
        StorageQueue.debounce(key: "settings.webhookLogs", delay: 0.8) {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Keys.webhookLogs) }
        }
    }
}
