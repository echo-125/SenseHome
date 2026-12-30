import XCTest
@testable import SenseHome

final class AlertAndComfortTests: XCTestCase {
    func testHighVoltageBoundaryAndTemperatureTriggers() {
        let reading = SensorReading(deviceKey: "k", macAddress: "", name: "测试", protocolName: "PVVX",
                                    temperatureC: 31.2, humidityPercent: 55, batteryPercent: 80,
                                    batteryMv: 3601, counter: 1, flags: 0, rawHex: "")
        let config = DeviceAlertConfig(temperatureUpperC: 30.0, temperatureLowerC: 10.0,
                                       humidityUpperPercent: 75.0, humidityLowerPercent: 30.0)
        let triggers = AlertEvaluator.evaluate(reading: reading, config: config)
        XCTAssertTrue(triggers.contains { $0.kind == .highTemp })
        XCTAssertTrue(triggers.contains { $0.kind == .highVoltage })
        XCTAssertFalse(triggers.contains { $0.kind == .lowBattery })

        var boundary = reading
        boundary.temperatureC = 30.0
        boundary.batteryMv = 3600
        let boundaryTriggers = AlertEvaluator.evaluate(reading: boundary, config: config)
        XCTAssertFalse(boundaryTriggers.contains { $0.kind == .highTemp }, "Threshold comparison must be strict >")
        XCTAssertFalse(boundaryTriggers.contains { $0.kind == .highVoltage }, "3600 mV must not trigger > 3600")

        let defaults = DeviceAlertConfig()
        XCTAssertTrue(defaults.highVoltageEnabled)
        XCTAssertEqual(defaults.highVoltageThresholdMv, 3600)
        XCTAssertTrue(defaults.lowBatteryEnabled)
        XCTAssertEqual(defaults.lowBatteryThresholdPercent, 20)
        XCTAssertEqual(defaults.cooldownMinutes, 30)

        var lowBattery = reading
        lowBattery.temperatureC = 22.0
        lowBattery.batteryMv = 3000
        lowBattery.batteryPercent = 19
        XCTAssertTrue(AlertEvaluator.evaluate(reading: lowBattery, config: defaults).contains { $0.kind == .lowBattery })
        lowBattery.batteryPercent = 20
        XCTAssertFalse(AlertEvaluator.evaluate(reading: lowBattery, config: defaults).contains { $0.kind == .lowBattery }, "20% must not trigger < 20")
    }

    func testAlertCooldownDedup() {
        let reading = SensorReading(deviceKey: "k", macAddress: "", name: "测试", protocolName: "PVVX",
                                    temperatureC: 35.0, humidityPercent: 50, batteryPercent: 80,
                                    batteryMv: 3000, counter: 1, flags: 0, rawHex: "")
        let config = DeviceAlertConfig(temperatureUpperC: 30.0, cooldownMinutes: 30)
        let triggers = AlertEvaluator.evaluate(reading: reading, config: config)
        XCTAssertEqual(triggers.count, 1)

        var tracker = AlertCooldownTracker()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(tracker.pendingTriggers(triggers, deviceKey: "k", now: now, cooldownMinutes: 30).count, 1)
        XCTAssertTrue(tracker.pendingTriggers(triggers, deviceKey: "k", now: now.addingTimeInterval(29 * 60), cooldownMinutes: 30).isEmpty)
        XCTAssertEqual(tracker.pendingTriggers(triggers, deviceKey: "k", now: now.addingTimeInterval(30 * 60), cooldownMinutes: 30).count, 1)
        XCTAssertEqual(tracker.pendingTriggers(triggers, deviceKey: "other", now: now, cooldownMinutes: 30).count, 1)
    }

    func testDewPointAndAbsoluteHumidity() throws {
        let dew = try XCTUnwrap(EnvironmentMath.dewPoint(temperatureC: 25, humidityPercent: 50))
        XCTAssertEqual(dew, 13.86, accuracy: 0.05)
        let absolute = try XCTUnwrap(EnvironmentMath.absoluteHumidity(temperatureC: 25, humidityPercent: 50))
        XCTAssertEqual(absolute, 11.5, accuracy: 0.2)
        XCTAssertNil(EnvironmentMath.dewPoint(temperatureC: nil, humidityPercent: 50))
        XCTAssertNil(EnvironmentMath.dewPoint(temperatureC: 25, humidityPercent: 0))
        XCTAssertNil(EnvironmentMath.absoluteHumidity(temperatureC: 25, humidityPercent: -1))
    }

    func testVentilationAdviceChartDomainAndOffline() {
        let dryOutdoor = EnvironmentMath.ventilationAdvice(indoorTemperatureC: 25, indoorHumidityPercent: 60,
                                                           outdoorTemperatureC: 15, outdoorHumidityPercent: 40)
        XCTAssertTrue(dryOutdoor.text.contains("开窗"))
        XCTAssertNotNil(dryOutdoor.indoorAbsoluteHumidity)
        XCTAssertNotNil(dryOutdoor.outdoorAbsoluteHumidity)

        let wetOutdoor = EnvironmentMath.ventilationAdvice(indoorTemperatureC: 25, indoorHumidityPercent: 40,
                                                          outdoorTemperatureC: 25, outdoorHumidityPercent: 85)
        XCTAssertTrue(wetOutdoor.text.contains("关窗"))

        let unknown = EnvironmentMath.ventilationAdvice(indoorTemperatureC: nil, indoorHumidityPercent: nil,
                                                       outdoorTemperatureC: 20, outdoorHumidityPercent: 50)
        XCTAssertEqual(unknown.text, "等待室内外温湿度数据")

        let now = Date()
        let samples = [
            HistorySample(timestamp: now.addingTimeInterval(-3600), temperatureC: 20, humidityPercent: 50, batteryMv: nil),
            HistorySample(timestamp: now, temperatureC: 22, humidityPercent: 60, batteryMv: nil)
        ]
        let domain = EnvironmentMath.chartYDomain(samples: samples, metricTemperature: true)
        XCTAssertLessThan(domain.lowerBound, 20)
        XCTAssertGreaterThan(domain.upperBound, 22)
        let single = EnvironmentMath.chartYDomain(samples: [samples[0]], metricTemperature: true)
        XCTAssertEqual(single.lowerBound, 18, accuracy: 0.001)
        XCTAssertEqual(single.upperBound, 22, accuracy: 0.001)
        let singleHumidity = EnvironmentMath.chartYDomain(samples: [samples[0]], metricTemperature: false)
        XCTAssertEqual(singleHumidity.lowerBound, 45, accuracy: 0.001)
        XCTAssertEqual(singleHumidity.upperBound, 55, accuracy: 0.001)

        let reading = SensorReading(deviceKey: "k", macAddress: "", name: "", protocolName: "PVVX",
                                    temperatureC: 23.5, humidityPercent: 50, batteryPercent: 80,
                                    batteryMv: 3000, counter: 0, flags: 0, rawHex: "")
        let stats = EnvironmentMath.dailyStats(samples: samples, currentReading: reading, now: now)
        XCTAssertEqual(stats.maxTemperatureC, 22)
        XCTAssertEqual(stats.minTemperatureC, 20)
        XCTAssertEqual(stats.averageHumidityPercent ?? 0, 55, accuracy: 0.001)
        XCTAssertNotNil(stats.dewPointC)

        XCTAssertEqual(EnvironmentMath.offlineText(lastUpdate: now.addingTimeInterval(-601), now: now), "离线 · 10分钟前")
        XCTAssertNil(EnvironmentMath.offlineText(lastUpdate: now.addingTimeInterval(-600), now: now))
    }
}
