import Foundation

enum AlertKind: String, Codable, CaseIterable {
    case highTemp
    case lowTemp
    case highHumidity
    case lowHumidity
    case lowBattery
    case highVoltage

    var title: String {
        switch self {
        case .highTemp: return "高温告警"
        case .lowTemp: return "低温告警"
        case .highHumidity: return "高湿告警"
        case .lowHumidity: return "低湿告警"
        case .lowBattery: return "低电量告警"
        case .highVoltage: return "异常高压告警"
        }
    }
}

struct DeviceAlertConfig: Codable, Equatable {
    var temperatureUpperC: Double?
    var temperatureLowerC: Double?
    var humidityUpperPercent: Double?
    var humidityLowerPercent: Double?
    var lowBatteryEnabled: Bool
    var lowBatteryThresholdPercent: Int
    var highVoltageEnabled: Bool
    var highVoltageThresholdMv: Int
    var cooldownMinutes: Int

    init(temperatureUpperC: Double? = nil, temperatureLowerC: Double? = nil,
         humidityUpperPercent: Double? = nil, humidityLowerPercent: Double? = nil,
         lowBatteryEnabled: Bool = true, lowBatteryThresholdPercent: Int = 20,
         highVoltageEnabled: Bool = true, highVoltageThresholdMv: Int = 3600,
         cooldownMinutes: Int = 30) {
        self.temperatureUpperC = temperatureUpperC
        self.temperatureLowerC = temperatureLowerC
        self.humidityUpperPercent = humidityUpperPercent
        self.humidityLowerPercent = humidityLowerPercent
        self.lowBatteryEnabled = lowBatteryEnabled
        self.lowBatteryThresholdPercent = lowBatteryThresholdPercent
        self.highVoltageEnabled = highVoltageEnabled
        self.highVoltageThresholdMv = highVoltageThresholdMv
        self.cooldownMinutes = cooldownMinutes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            temperatureUpperC: try c.decodeIfPresent(Double.self, forKey: .temperatureUpperC),
            temperatureLowerC: try c.decodeIfPresent(Double.self, forKey: .temperatureLowerC),
            humidityUpperPercent: try c.decodeIfPresent(Double.self, forKey: .humidityUpperPercent),
            humidityLowerPercent: try c.decodeIfPresent(Double.self, forKey: .humidityLowerPercent),
            lowBatteryEnabled: try c.decodeIfPresent(Bool.self, forKey: .lowBatteryEnabled) ?? true,
            lowBatteryThresholdPercent: try c.decodeIfPresent(Int.self, forKey: .lowBatteryThresholdPercent) ?? 20,
            highVoltageEnabled: try c.decodeIfPresent(Bool.self, forKey: .highVoltageEnabled) ?? true,
            highVoltageThresholdMv: try c.decodeIfPresent(Int.self, forKey: .highVoltageThresholdMv) ?? 3600,
            cooldownMinutes: try c.decodeIfPresent(Int.self, forKey: .cooldownMinutes) ?? 30
        )
    }
}

struct AlertTrigger: Equatable, Identifiable {
    var id: String { kind.rawValue }
    var kind: AlertKind
    var value: Double
    var threshold: Double
    var message: String

    var shortTitle: String {
        switch kind {
        case .highTemp: return String(format: "高温 %.1f°C", value)
        case .lowTemp: return String(format: "低温 %.1f°C", value)
        case .highHumidity: return String(format: "湿度过高 %.0f%%", value)
        case .lowHumidity: return String(format: "湿度过低 %.0f%%", value)
        case .lowBattery: return String(format: "低电量 %.0f%%", value)
        case .highVoltage: return String(format: "高压 %.2fV ⚠", value / 1000.0)
        }
    }
}

struct AlertEvent: Codable, Equatable, Identifiable {
    var id: UUID
    var deviceKey: String
    var deviceName: String
    var kind: AlertKind
    var message: String
    var value: Double
    var threshold: Double
    var timestamp: Date
    var delivered: Bool

    init(id: UUID = UUID(), deviceKey: String, deviceName: String, kind: AlertKind,
         message: String, value: Double, threshold: Double, timestamp: Date = Date(), delivered: Bool = false) {
        self.id = id
        self.deviceKey = deviceKey
        self.deviceName = deviceName
        self.kind = kind
        self.message = message
        self.value = value
        self.threshold = threshold
        self.timestamp = timestamp
        self.delivered = delivered
    }
}

enum AlertEvaluator {
    static func evaluate(reading: SensorReading, config: DeviceAlertConfig) -> [AlertTrigger] {
        var triggers: [AlertTrigger] = []
        if let temperature = reading.temperatureC {
            if let upper = config.temperatureUpperC, temperature > upper {
                triggers.append(AlertTrigger(kind: .highTemp, value: temperature, threshold: upper,
                                             message: String(format: "温度 %.1f°C 超过上限 %.1f°C", temperature, upper)))
            }
            if let lower = config.temperatureLowerC, temperature < lower {
                triggers.append(AlertTrigger(kind: .lowTemp, value: temperature, threshold: lower,
                                             message: String(format: "温度 %.1f°C 低于下限 %.1f°C", temperature, lower)))
            }
        }
        if let humidity = reading.humidityPercent {
            if let upper = config.humidityUpperPercent, humidity > upper {
                triggers.append(AlertTrigger(kind: .highHumidity, value: humidity, threshold: upper,
                                             message: String(format: "湿度 %.0f%% 超过上限 %.0f%%", humidity, upper)))
            }
            if let lower = config.humidityLowerPercent, humidity < lower {
                triggers.append(AlertTrigger(kind: .lowHumidity, value: humidity, threshold: lower,
                                             message: String(format: "湿度 %.0f%% 低于下限 %.0f%%", humidity, lower)))
            }
        }
        if config.lowBatteryEnabled, let battery = reading.batteryPercent, battery < config.lowBatteryThresholdPercent {
            triggers.append(AlertTrigger(kind: .lowBattery, value: Double(battery), threshold: Double(config.lowBatteryThresholdPercent),
                                         message: "电量 \(battery)% 低于阈值 \(config.lowBatteryThresholdPercent)%"))
        }
        if config.highVoltageEnabled, let mv = reading.batteryMv, mv > config.highVoltageThresholdMv {
            triggers.append(AlertTrigger(kind: .highVoltage, value: Double(mv), threshold: Double(config.highVoltageThresholdMv),
                                         message: String(format: "检测到异常高压 %.2fV（阈值 %.2fV），请检查供电",
                                                         Double(mv) / 1000.0, Double(config.highVoltageThresholdMv) / 1000.0)))
        }
        return triggers
    }
}

struct AlertCooldownTracker {
    private var lastNotified: [String: Date] = [:]

    mutating func pendingTriggers(_ triggers: [AlertTrigger], deviceKey: String,
                                  now: Date = Date(), cooldownMinutes: Int) -> [AlertTrigger] {
        let cooldown = TimeInterval(max(0, cooldownMinutes)) * 60
        var pending: [AlertTrigger] = []
        for trigger in triggers {
            let key = "\(deviceKey)|\(trigger.kind.rawValue)"
            if let last = lastNotified[key], now.timeIntervalSince(last) < cooldown {
                continue
            }
            lastNotified[key] = now
            pending.append(trigger)
        }
        return pending
    }

    mutating func reset() {
        lastNotified.removeAll()
    }
}
