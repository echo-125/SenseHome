import XCTest
@testable import SenseHome

final class PersistenceAndBackupTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "SenseHomeTests.Persistence.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testDeviceColdStartCacheRestoresMergedReading() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DeviceStore(defaults: defaults)
        let timestamp = Date()
        let reading = SensorReading(deviceKey: "A4:C1:38:AA:CC:78", macAddress: "A4:C1:38:AA:CC:78",
                                    name: "ATC_AACC78", protocolName: SensorProtocolName.atc,
                                    temperatureC: 23.4, humidityPercent: 56.0, batteryPercent: 92,
                                    batteryMv: 3012, pressureHpa: 1012.5, co2Ppm: 480,
                                    motionDetected: true, counter: 9, flags: 0, rawHex: "A4C138AACC7800EA385C0BC409",
                                    timestamp: timestamp, rssi: -61)
        store.upsert(reading: reading, rssi: -61)
        store.flush()
        StorageQueue.barrier()

        let reloaded = DeviceStore(defaults: defaults)
        let device = try XCTUnwrap(reloaded.device(withKey: "A4:C1:38:AA:CC:78"))
        let cached = try XCTUnwrap(device.lastReading)
        XCTAssertEqual(cached.temperatureC ?? .nan, 23.4, accuracy: 0.0001)
        XCTAssertEqual(cached.humidityPercent ?? .nan, 56.0, accuracy: 0.0001)
        XCTAssertEqual(cached.batteryPercent, 92)
        XCTAssertEqual(cached.batteryMv, 3012)
        XCTAssertEqual(cached.pressureHpa ?? .nan, 1012.5, accuracy: 0.0001)
        XCTAssertEqual(cached.co2Ppm, 480)
        XCTAssertEqual(cached.motionDetected, true)
        XCTAssertEqual(cached.rssi, -61)
        XCTAssertEqual(cached.protocolName, SensorProtocolName.atc)
        XCTAssertEqual(cached.timestamp.timeIntervalSince1970, timestamp.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(reloaded.history[device.deviceKey]?.count, 1)
    }

    func testDirtyZeroHistoryPointsAreCleanedOnLoad() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let key = "CB-DIRTY"
        let dirty = HistorySample(timestamp: Date(timeIntervalSince1970: 1_700_000_000), temperatureC: 0.0, humidityPercent: 0.0, batteryMv: 0)
        let valid = HistorySample(timestamp: Date(timeIntervalSince1970: 1_700_000_600), temperatureC: 21.5, humidityPercent: 55.0, batteryMv: 2980)
        let payload = [key: [dirty, valid]]
        defaults.set(try JSONEncoder().encode(payload), forKey: DeviceStore.Keys.history)
        StorageQueue.barrier()

        let store = DeviceStore(defaults: defaults)
        let samples = try XCTUnwrap(store.history[key])
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples[0].temperatureC, 21.5, accuracy: 0.0001)
        XCTAssertFalse(samples.contains { $0.temperatureC == 0.0 && $0.humidityPercent == 0.0 })
        StorageQueue.barrier()
        let persisted = try XCTUnwrap(defaults.data(forKey: DeviceStore.Keys.history))
        let decoded = try JSONDecoder().decode([String: [HistorySample]].self, from: persisted)
        XCTAssertEqual(decoded[key]?.count, 1)
    }

    func testWeatherCityAndSnapshotPersistence() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let registry = DecoderRegistry(defaults: defaults)
        let settings = SettingsStore(defaults: defaults, registry: registry)
        let city = CitySearchResult(id: 1795565, name: "深圳", admin1: "广东省", country: "中国", latitude: 22.5431, longitude: 114.0579)
        let weather = OutdoorWeather(cityName: "深圳", temperatureC: 24.5, humidityPercent: 60,
                                     apparentTemperatureC: 26.0, description: "晴", symbolName: "sun.max.fill",
                                     maxTemperatureC: 28.0, minTemperatureC: 20.0, latitude: 22.5431, longitude: 114.0579,
                                     timestamp: Date(timeIntervalSince1970: 1_700_000_300))
        settings.weatherSettings = WeatherSettings(mode: .manual, manualCity: city,
                                                   lastGPSCoordinate: SavedCoordinate(latitude: 22.5431, longitude: 114.0579),
                                                   lastGPSName: "深圳市·南山区", refreshIntervalMinutes: 30,
                                                   customWeatherURL: "", cachedWeather: weather)
        settings.flush()
        StorageQueue.barrier()

        let reloaded = SettingsStore(defaults: defaults, registry: DecoderRegistry(defaults: defaults))
        XCTAssertEqual(reloaded.weatherSettings.mode, .manual)
        XCTAssertEqual(reloaded.weatherSettings.manualCity?.name, "深圳")
        XCTAssertEqual(reloaded.weatherSettings.manualCity?.latitude ?? 0, 22.5431, accuracy: 0.0001)
        XCTAssertEqual(reloaded.weatherSettings.lastGPSName, "深圳市·南山区")
        XCTAssertEqual(reloaded.weatherSettings.refreshIntervalMinutes, 30)
        let cached = try XCTUnwrap(reloaded.weatherSettings.cachedWeather)
        XCTAssertEqual(cached.cityName, "深圳")
        XCTAssertEqual(cached.temperatureC, 24.5, accuracy: 0.0001)
        XCTAssertEqual(cached.humidityPercent, 60, accuracy: 0.0001)
        XCTAssertEqual(cached.timestamp, Date(timeIntervalSince1970: 1_700_000_300))
    }

    func testBackupExportImportRoundTripAndValidation() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let registry = DecoderRegistry(defaults: defaults)
        let settings = SettingsStore(defaults: defaults, registry: registry)
        let store = DeviceStore(defaults: defaults)
        store.addRoom("阳台")

        let reading = SensorReading(deviceKey: "A4:C1:38:AA:CC:78", macAddress: "A4:C1:38:AA:CC:78",
                                    name: "ATC_AACC78", protocolName: SensorProtocolName.atc,
                                    temperatureC: 23.4, humidityPercent: 56.0, batteryPercent: 92,
                                    batteryMv: 3012, counter: 9, flags: 0, rawHex: "A4C138AACC7800EA385C0BC409",
                                    timestamp: Date(timeIntervalSince1970: 1_700_000_000))
        let key = store.upsert(reading: reading, rssi: -61)
        store.updateMetadata(deviceKey: key, name: "客厅主表", room: "阳台")
        store.setPrimary(deviceKey: key)
        store.importHistory(deviceKey: key, records: [
            PVVXHistoryRecord(count: 1, timestamp: Date(timeIntervalSince1970: 1_700_000_000), temperatureC: 21.0, humidityPercent: 50.0, batteryMv: 2990)
        ])

        let rule = DeviceAlertConfig(temperatureUpperC: 31.0, temperatureLowerC: 15.0,
                                     humidityUpperPercent: 75.0, humidityLowerPercent: 30.0,
                                     lowBatteryEnabled: true, lowBatteryThresholdPercent: 18,
                                     highVoltageEnabled: true, highVoltageThresholdMv: 3600, cooldownMinutes: 45)
        settings.setAlertRule(rule, for: key)
        let customRule = CustomDecoderRule(name: "备份规则", serviceUUID: "FFF0", namePrefix: "BackupSense", minLength: 7)
        settings.saveCustomRule(customRule)
        let city = CitySearchResult(id: 1795565, name: "深圳", admin1: "广东省", country: "中国", latitude: 22.5431, longitude: 114.0579)
        let weather = OutdoorWeather(cityName: "深圳", temperatureC: 24.5, humidityPercent: 60,
                                     apparentTemperatureC: 26.0, description: "晴", symbolName: "sun.max.fill",
                                     maxTemperatureC: 28.0, minTemperatureC: 20.0, latitude: 22.5431, longitude: 114.0579,
                                     timestamp: Date(timeIntervalSince1970: 1_700_000_300))
        settings.weatherSettings = WeatherSettings(mode: .manual, manualCity: city, lastGPSName: "深圳市·南山区",
                                                   refreshIntervalMinutes: 30, cachedWeather: weather)
        settings.webhookConfig.urlString = "http://192.168.1.10:8123/api/webhook/test"

        let service = BackupService(store: store, settings: settings)
        XCTAssertTrue(service.suggestedFilename(now: Date(timeIntervalSince1970: 1_700_000_000)).hasPrefix("SenseHome-Backup-"))
        let data = try service.makeBackupData(now: Date(timeIntervalSince1970: 1_700_010_000))
        XCTAssertFalse(data.isEmpty)

        let restoredDefaults = UserDefaults(suiteName: "\(suite).restore")!
        defer { restoredDefaults.removePersistentDomain(forName: "\(suite).restore") }
        let restoredRegistry = DecoderRegistry(defaults: restoredDefaults)
        let restoredSettings = SettingsStore(defaults: restoredDefaults, registry: restoredRegistry)
        let restoredStore = DeviceStore(defaults: restoredDefaults)
        let restoredService = BackupService(store: restoredStore, settings: restoredSettings)

        let backup = try restoredService.importBackup(data: data)
        XCTAssertEqual(backup.devices.count, 1)
        XCTAssertEqual(restoredStore.devices.count, 1)
        let device = try XCTUnwrap(restoredStore.device(withKey: key))
        XCTAssertEqual(device.displayName, "客厅主表")
        XCTAssertEqual(device.room, "阳台")
        XCTAssertTrue(device.isPrimary)
        XCTAssertEqual(device.lastReading?.temperatureC ?? .nan, 23.4, accuracy: 0.0001)
        XCTAssertEqual(device.lastReading?.batteryMv, 3012)
        XCTAssertTrue(restoredStore.rooms.contains("阳台"))
        XCTAssertEqual(restoredStore.history[key]?.count, 1)
        XCTAssertEqual(restoredStore.history[key]?.first?.temperatureC ?? .nan, 21.0, accuracy: 0.0001)

        XCTAssertEqual(restoredSettings.alertRule(for: key), rule)
        XCTAssertEqual(restoredSettings.customRules.count, 1)
        XCTAssertEqual(restoredSettings.customRules.first?.name, "备份规则")
        XCTAssertTrue(restoredRegistry.allRules().contains { $0.name == "备份规则" })
        XCTAssertEqual(restoredSettings.weatherSettings.mode, .manual)
        XCTAssertEqual(restoredSettings.weatherSettings.manualCity?.name, "深圳")
        XCTAssertEqual(restoredSettings.weatherSettings.lastGPSName, "深圳市·南山区")
        XCTAssertEqual(restoredSettings.weatherSettings.cachedWeather?.temperatureC ?? .nan, 24.5, accuracy: 0.0001)
        XCTAssertEqual(restoredSettings.webhookConfig.urlString, "http://192.168.1.10:8123/api/webhook/test")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let wrongFormat = SenseHomeBackup(format: "OtherApp", version: 1, exportedAt: Date(),
                                          devices: [], rooms: [], history: [:], customRules: [],
                                          alertRules: [:], weatherSettings: WeatherSettings())
        let wrongFormatData = try encoder.encode(wrongFormat)
        XCTAssertThrowsError(try restoredService.validateBackup(wrongFormatData)) { error in
            XCTAssertEqual(error as? BackupError, .invalidFormat)
        }
        let futureVersion = SenseHomeBackup(format: "SenseHomeBackup", version: 2, exportedAt: Date(),
                                            devices: [], rooms: [], history: [:], customRules: [],
                                            alertRules: [:], weatherSettings: WeatherSettings())
        let futureVersionData = try encoder.encode(futureVersion)
        XCTAssertThrowsError(try restoredService.validateBackup(futureVersionData)) { error in
            XCTAssertEqual(error as? BackupError, .unsupportedVersion(2))
        }
        XCTAssertThrowsError(try restoredService.validateBackup(Data("not json".utf8))) { error in
            guard case BackupError.corrupt = error else {
                return XCTFail("Expected corrupt error, got \(error)")
            }
        }
    }
}
