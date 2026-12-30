import Foundation

struct DailyStats: Equatable {
    var maxTemperatureC: Double?
    var minTemperatureC: Double?
    var averageHumidityPercent: Double?
    var dewPointC: Double?
}

struct VentilationAdvice: Equatable {
    var indoorAbsoluteHumidity: Double?
    var outdoorAbsoluteHumidity: Double?
    var text: String
    var symbolName: String
}

enum EnvironmentMath {
    static func dewPoint(temperatureC: Double, humidityPercent: Double) -> Double? {
        guard temperatureC.isFinite, humidityPercent.isFinite,
              humidityPercent > 0, humidityPercent <= 100, temperatureC > -100 else { return nil }
        let a = 17.62
        let b = 243.12
        let gamma = log(humidityPercent / 100.0) + a * temperatureC / (b + temperatureC)
        let denominator = a - gamma
        guard abs(denominator) > 0.0001 else { return nil }
        let value = b * gamma / denominator
        return value.isFinite ? value : nil
    }

    static func dewPoint(temperatureC: Double?, humidityPercent: Double?) -> Double? {
        guard let temperatureC, let humidityPercent else { return nil }
        return dewPoint(temperatureC: temperatureC, humidityPercent: humidityPercent)
    }

    /// Absolute humidity in g/m³ using the Magnus saturation vapor pressure formula.
    static func absoluteHumidity(temperatureC: Double, humidityPercent: Double) -> Double? {
        guard temperatureC.isFinite, humidityPercent.isFinite,
              humidityPercent >= 0, humidityPercent <= 100, temperatureC > -100 else { return nil }
        let saturation = 6.112 * exp(17.67 * temperatureC / (temperatureC + 243.5))
        let value = saturation * humidityPercent * 2.1674 / (273.15 + temperatureC)
        return value.isFinite ? value : nil
    }

    static func absoluteHumidity(temperatureC: Double?, humidityPercent: Double?) -> Double? {
        guard let temperatureC, let humidityPercent else { return nil }
        return absoluteHumidity(temperatureC: temperatureC, humidityPercent: humidityPercent)
    }

    static func ventilationAdvice(indoorTemperatureC: Double?, indoorHumidityPercent: Double?,
                                  outdoorTemperatureC: Double?, outdoorHumidityPercent: Double?) -> VentilationAdvice {
        let indoorAH = absoluteHumidity(temperatureC: indoorTemperatureC, humidityPercent: indoorHumidityPercent)
        let outdoorAH = absoluteHumidity(temperatureC: outdoorTemperatureC, humidityPercent: outdoorHumidityPercent)
        guard let indoorAH, let outdoorAH else {
            return VentilationAdvice(indoorAbsoluteHumidity: indoorAH, outdoorAbsoluteHumidity: outdoorAH,
                                     text: "等待室内外温湿度数据", symbolName: "hourglass")
        }
        let diff = outdoorAH - indoorAH
        if diff < -0.5 {
            return VentilationAdvice(indoorAbsoluteHumidity: indoorAH, outdoorAbsoluteHumidity: outdoorAH,
                                     text: "室外更干爽，适合开窗通风", symbolName: "wind")
        }
        if diff > 0.5 {
            return VentilationAdvice(indoorAbsoluteHumidity: indoorAH, outdoorAbsoluteHumidity: outdoorAH,
                                     text: "室外湿气较重，建议关窗除湿", symbolName: "house.fill")
        }
        return VentilationAdvice(indoorAbsoluteHumidity: indoorAH, outdoorAbsoluteHumidity: outdoorAH,
                                 text: "室内外湿度接近，按需通风", symbolName: "equal.circle")
    }

    static func dailyStats(samples: [HistorySample], currentReading: SensorReading?, now: Date = Date()) -> DailyStats {
        let cutoff = now.addingTimeInterval(-24 * 3600)
        let recent = samples.filter { $0.timestamp >= cutoff }
        let maxTemp = recent.map { $0.temperatureC }.max()
        let minTemp = recent.map { $0.temperatureC }.min()
        let avgHumidity = recent.isEmpty ? nil : recent.reduce(0.0) { $0 + $1.humidityPercent } / Double(recent.count)
        let dew = dewPoint(temperatureC: currentReading?.temperatureC, humidityPercent: currentReading?.humidityPercent)
        return DailyStats(maxTemperatureC: maxTemp, minTemperatureC: minTemp,
                          averageHumidityPercent: avgHumidity, dewPointC: dew)
    }

    static func offlineMinutes(lastUpdate: Date, now: Date = Date()) -> Int? {
        let elapsed = now.timeIntervalSince(lastUpdate)
        guard elapsed > 600 else { return nil }
        return max(1, Int(elapsed / 60))
    }

    static func offlineText(lastUpdate: Date, now: Date = Date()) -> String? {
        guard let minutes = offlineMinutes(lastUpdate: lastUpdate, now: now) else { return nil }
        return "离线 · \(minutes)分钟前"
    }

    static func chartYDomain(samples: [HistorySample], metricTemperature: Bool,
                             outdoorValues: [Double] = []) -> ClosedRange<Double> {
        var values: [Double] = samples.map { metricTemperature ? $0.temperatureC : $0.humidityPercent }
        if metricTemperature { values.append(contentsOf: outdoorValues) }
        values = values.filter { $0.isFinite }
        let defaultHalfSpan = metricTemperature ? 2.0 : 5.0
        guard let minValue = values.min(), let maxValue = values.max() else {
            return metricTemperature
                ? ClosedRange(uncheckedBounds: (lower: -defaultHalfSpan, upper: defaultHalfSpan))
                : ClosedRange(uncheckedBounds: (lower: 0.0, upper: 100.0))
        }
        if maxValue - minValue < 0.0001 {
            return (minValue - defaultHalfSpan)...(maxValue + defaultHalfSpan)
        }
        let span = maxValue - minValue
        let padding = max(span * 0.15, metricTemperature ? 0.3 : 1.0)
        var lower = minValue - padding
        var upper = maxValue + padding
        if !metricTemperature {
            lower = max(0, lower)
            upper = min(100, upper)
            if upper - lower < 1 { upper = min(100, lower + 1) }
        }
        if upper <= lower { upper = lower + defaultHalfSpan }
        return lower...upper
    }
}

func deltaSummary(indoor: Double, outdoor: Double) -> String {
    let diff = indoor - outdoor
    if abs(diff) < 0.1 { return "室内外温度接近" }
    return diff > 0 ? String(format: "室内比室外暖 %.1f°C", diff) : String(format: "室内比室外凉 %.1f°C", -diff)
}
