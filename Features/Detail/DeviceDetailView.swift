import SwiftUI
import Charts
import UIKit

struct DeviceDetailView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var weather: WeatherService
    @EnvironmentObject private var settings: SettingsStore
    let deviceKey: String

    @State private var range: DetailRange = .day
    @State private var metricTemperature = true
    @State private var showOutdoor = false
    @State private var selectedTimestamp: Date?

    private var device: SensorDevice? { store.device(withKey: deviceKey) }

    var body: some View {
        ZStack {
            Color.senseCanvas.ignoresSafeArea()
            if let device, let reading = device.lastReading {
                ScrollView {
                    VStack(spacing: 14) {
                        heroCard(device: device, reading: reading)
                        alertCard(device: device, reading: reading)
                        todayStatsCard(reading: reading)
                        chartCard(device: device)
                        if reading.hasExtendedMetrics {
                            extendedMetricsCard(reading: reading)
                        }
                        NavigationLink {
                            DeviceAlertSettingsView(deviceKey: deviceKey)
                        } label: {
                            HStack {
                                Label("告警阈值与通知设置", systemImage: "bell.badge.fill")
                                    .font(.subheadline.weight(.medium)).foregroundColor(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                            }
                            .senseCardStyle()
                        }
                        .buttonStyle(.plain)
                        NavigationLink {
                            PVVXToolboxView(deviceKey: device.deviceKey, identifier: device.peripheralID,
                                            macAddress: device.macAddress, protocolName: device.protocolName)
                        } label: {
                            HStack {
                                Label("PVVX 工具箱（校时 / Flash 历史 / 偏移校准）", systemImage: "wrench.and.screwdriver.fill")
                                    .font(.subheadline.weight(.medium)).foregroundColor(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                            }
                            .senseCardStyle()
                        }
                        .buttonStyle(.plain)
                        infoCard(reading: reading)
                    }
                    .padding(14)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sensor.tag.radiowaves.forward.slash").font(.largeTitle).foregroundColor(.secondary)
                    Text("设备已移除或暂无数据").foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle(device?.displayName ?? "设备详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func heroCard(device: SensorDevice, reading: SensorReading) -> some View {
        let comfort = ComfortStatus.evaluate(temp: reading.temperatureC, humidity: reading.humidityPercent)
        return VStack(spacing: 12) {
            HStack {
                Label(device.room, systemImage: "door.left.hand.open").font(.caption).foregroundColor(.secondary)
                Spacer()
                Text("\(comfort.face) \(comfort.word)").font(.caption.weight(.semibold)).foregroundColor(comfort.color)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(comfort.color.opacity(0.1)).clipShape(Capsule())
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        if let temp = reading.temperatureC {
                            Text(String(format: "%.1f", temp))
                                .font(.system(size: 54, weight: .bold, design: .rounded))
                                .foregroundColor(.orange)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text("°C")
                                .font(.title2.weight(.medium))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        } else {
                            Text("--")
                                .font(.system(size: 54, weight: .bold, design: .rounded))
                                .foregroundColor(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    Text("实时温度").font(.caption).foregroundColor(.secondary)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(reading.humidityPercent.map { String(format: "%.1f%%", $0) } ?? "--")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundColor(.blue).lineLimit(1).minimumScaleFactor(0.7)
                    Text("相对湿度").font(.caption).foregroundColor(.secondary)
                    if let dew = EnvironmentMath.dewPoint(temperatureC: reading.temperatureC, humidityPercent: reading.humidityPercent) {
                        Text(String(format: "露点 %.1f°C", dew)).font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
            HStack {
                Label(comfort.advice, systemImage: "leaf.fill").font(.caption).foregroundColor(.secondary)
                Spacer()
            }
            Divider()
            HStack(spacing: 14) {
                Label(reading.batteryPercent.map { "\($0)%" } ?? "--", systemImage: batterySymbolName(reading.batteryPercent)).font(.caption)
                Label(reading.batteryMv.map { "\($0) mV" } ?? "--", systemImage: "bolt.fill").font(.caption)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(reading.timestamp)))
                    Text(seconds < 60 ? "\(seconds) 秒前更新" : "\(seconds / 60) 分钟前更新").font(.caption).foregroundColor(.secondary)
                }
            }
            if let offline = EnvironmentMath.offlineText(lastUpdate: reading.timestamp) {
                HStack {
                    Label(offline, systemImage: "wifi.slash").font(.caption).foregroundColor(.orange)
                    Spacer()
                }
            }
            if let mv = reading.batteryMv, mv > 3600 {
                Label("检测到电压超过 3.6V，请立即检查是否误接外部高压电源！", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundColor(.orange)
            }
        }
        .senseCardStyle()
    }

    private func alertCard(device: SensorDevice, reading: SensorReading) -> some View {
        let rule = settings.alertRule(for: device.deviceKey)
        let triggers = AlertEvaluator.evaluate(reading: reading, config: rule)
        let recent = settings.recentAlerts(for: device.deviceKey, limit: 3)
        return Group {
            if !triggers.isEmpty || !recent.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("告警状态", systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("冷却 \(rule.cooldownMinutes) 分钟").font(.caption2).foregroundColor(.secondary)
                    }
                    if !triggers.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(triggers) { trigger in
                                    Text(trigger.shortTitle)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(alertColor(trigger.kind).opacity(0.14))
                                        .foregroundColor(alertColor(trigger.kind))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                    if !recent.isEmpty {
                        Divider()
                        Text("最近告警记录").font(.caption).foregroundColor(.secondary)
                        ForEach(recent) { event in
                            HStack(alignment: .top, spacing: 6) {
                                Circle().fill(alertColor(event.kind)).frame(width: 6, height: 6).padding(.top, 4)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(event.message).font(.caption2).lineLimit(2)
                                    Text(event.timestamp, format: .dateTime.month().day().hour().minute()).font(.caption2).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
                .senseCardStyle()
            }
        }
    }

    private func alertColor(_ kind: AlertKind) -> Color {
        switch kind {
        case .highTemp, .lowBattery: return .red
        case .lowTemp, .highVoltage: return .orange
        case .highHumidity: return .blue
        case .lowHumidity: return .orange
        }
    }

    private func todayStatsCard(reading: SensorReading) -> some View {
        let samples = store.historySamples(for: deviceKey)
        let stats = EnvironmentMath.dailyStats(samples: samples, currentReading: reading)
        return VStack(alignment: .leading, spacing: 10) {
            Label("今日统计（近 24 小时）", systemImage: "chart.bar.doc.horizontal.fill")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                statCell(title: "最高温", value: stats.maxTemperatureC.map { String(format: "%.1f°C", $0) } ?? "--", color: .orange)
                statCell(title: "最低温", value: stats.minTemperatureC.map { String(format: "%.1f°C", $0) } ?? "--", color: .cyan)
                statCell(title: "平均湿度", value: stats.averageHumidityPercent.map { String(format: "%.0f%%", $0) } ?? "--", color: .blue)
                statCell(title: "露点温度", value: stats.dewPointC.map { String(format: "%.1f°C", $0) } ?? "--", color: .green)
            }
        }
        .senseCardStyle()
    }

    private func statCell(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2).foregroundColor(.secondary).lineLimit(1)
            Text(value).font(.caption.weight(.semibold)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func chartCard(device: SensorDevice) -> some View {
        let samples = store.samples(for: device.deviceKey, range: range)
        let outdoorValues: [Double] = {
            guard metricTemperature, showOutdoor else { return [] }
            let base = weather.currentWeather?.temperatureC
            return samples.map { weather.weather(at: $0.timestamp, base: base) }
        }()
        let yDomain: ClosedRange<Double> = EnvironmentMath.chartYDomain(samples: samples, metricTemperature: metricTemperature, outdoorValues: outdoorValues)
        return VStack(alignment: .leading, spacing: 12) {
            Picker("时间范围", selection: $range) {
                ForEach(DetailRange.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)

            HStack {
                Picker("曲线类型", selection: $metricTemperature) {
                    Text("温度曲线").tag(true)
                    Text("湿度曲线").tag(false)
                }.pickerStyle(.segmented)
                if metricTemperature {
                    Button {
                        showOutdoor.toggle()
                    } label: {
                        Label("室外参考线", systemImage: showOutdoor ? "checkmark.circle.fill" : "circle")
                            .font(.caption).foregroundColor(showOutdoor ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if samples.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.line.uptrend.xyaxis").font(.title).foregroundColor(.secondary)
                    Text("该时间段暂无历史记录，连接设备或开启 Demo 模式即可查看").font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).frame(height: 200)
            } else {
                Chart {
                    ForEach(samples) { sample in
                        LineMark(x: .value("时间", sample.timestamp),
                                 y: .value("数值", metricTemperature ? sample.temperatureC : sample.humidityPercent))
                            .foregroundStyle(metricTemperature ? Color.orange : Color.blue)
                            .interpolationMethod(.catmullRom)
                        if metricTemperature && showOutdoor {
                            let outdoor = weather.weather(at: sample.timestamp, base: weather.currentWeather?.temperatureC)
                            LineMark(x: .value("时间", sample.timestamp), y: .value("室外气温", outdoor))
                                .foregroundStyle(Color.cyan.opacity(0.8))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                    }
                    if let selectedTimestamp {
                        RuleMark(x: .value("选中时间", selectedTimestamp))
                            .foregroundStyle(Color.secondary.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartYScale(domain: yDomain)
                .frame(height: 230)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(Color.clear).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                let origin = geometry[proxy.plotAreaFrame].origin
                                let x = value.location.x - origin.x
                                guard let date: Date = proxy.value(atX: x) else { return }
                                if let nearest = samples.min(by: { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) }) {
                                    if selectedTimestamp != nearest.timestamp {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    }
                                    selectedTimestamp = nearest.timestamp
                                }
                            }.onEnded { _ in })
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let timestamp = selectedTimestamp,
                       let point = samples.min(by: { abs($0.timestamp.timeIntervalSince(timestamp)) < abs($1.timestamp.timeIntervalSince(timestamp)) }) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(point.timestamp, format: .dateTime.month().day().hour().minute()).font(.caption2).foregroundColor(.secondary)
                            Text(String(format: "温度 %.2f°C", point.temperatureC)).font(.caption.weight(.semibold)).foregroundColor(.orange)
                            Text(String(format: "湿度 %.2f%%", point.humidityPercent)).font(.caption.weight(.semibold)).foregroundColor(.blue)
                        }
                        .padding(8).background(Color.senseCard.opacity(0.95)).clipShape(RoundedRectangle(cornerRadius: 10))
                        .shadow(radius: 3).allowsHitTesting(false)
                    }
                }
                HStack {
                    Text("共 \(samples.count) 个采样点").font(.caption2).foregroundColor(.secondary)
                    Spacer()
                    if let url = store.exportCSV(device: device, samples: samples) {
                        ShareLink(item: url) { Label("导出 CSV", systemImage: "square.and.arrow.up").font(.caption) }
                    }
                }
            }
        }
        .senseCardStyle()
    }

    private func extendedMetricsCard(reading: SensorReading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("扩展环境指标", systemImage: "sensor.fill").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                if let pressure = reading.pressureHpa {
                    metricCapsule(title: "气压", value: String(format: "%.1f hPa", pressure), color: .indigo)
                }
                if let lux = reading.illuminanceLux {
                    metricCapsule(title: "光照", value: String(format: "%.1f lux", lux), color: .yellow)
                }
                if let co2 = reading.co2Ppm {
                    metricCapsule(title: "CO₂", value: "\(co2) ppm", color: .green)
                }
                if let tvoc = reading.tvocUgM3 {
                    metricCapsule(title: "TVOC", value: "\(tvoc) µg/m³", color: .purple)
                }
                if let pm25 = reading.pm25UgM3 {
                    metricCapsule(title: "PM2.5", value: "\(pm25) µg/m³", color: .orange)
                }
                if let motion = reading.motionDetected {
                    metricCapsule(title: "人体移动", value: motion ? "有人" : "无人", color: motion ? .red : .secondary)
                }
                if let window = reading.windowOpen {
                    metricCapsule(title: "门窗状态", value: window ? "开启" : "关闭", color: window ? .blue : .secondary)
                }
            }
        }
        .senseCardStyle()
    }

    private func metricCapsule(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.caption.weight(.semibold)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.1))
        .clipShape(Capsule())
    }

    private func infoCard(reading: SensorReading) -> some View {
        VStack(spacing: 10) {
            LabeledContent("协议", value: reading.protocolName)
            LabeledContent("设备键 / MAC", value: reading.macAddress.isEmpty ? reading.deviceKey : reading.macAddress)
            LabeledContent("RSSI 信号", value: "\(reading.rssi) dBm")
            LabeledContent("报文计数", value: "\(reading.counter)")
            HStack { Text("原始 Hex").font(.subheadline); Spacer() }.foregroundColor(.secondary)
            Text(reading.rawHex).font(.caption2.monospaced()).foregroundColor(.secondary).textSelection(.enabled)
        }
        .senseCardStyle()
    }
}
