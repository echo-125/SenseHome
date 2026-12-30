import SwiftUI
import Charts
import UIKit

struct DeviceDetailView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var weather: WeatherService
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
                        chartCard(device: device)
                        infoCard(reading: reading)
                        NavigationLink {
                            PVVXToolboxView(deviceKey: device.deviceKey, identifier: device.peripheralID, macAddress: device.macAddress)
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
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: "%.1f", reading.temperatureC)).font(.system(size: 60, weight: .bold, design: .rounded)).foregroundColor(.orange)
                    Text("°C").font(.headline).foregroundColor(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Text(String(format: "%.1f%%", reading.humidityPercent)).font(.system(size: 32, weight: .semibold, design: .rounded)).foregroundColor(.blue)
                    Text("相对湿度").font(.caption).foregroundColor(.secondary)
                }
            }
            HStack {
                Label(comfort.advice, systemImage: "leaf.fill").font(.caption).foregroundColor(.secondary)
                Spacer()
            }
            Divider()
            HStack(spacing: 16) {
                Label("\(reading.batteryPercent)%", systemImage: batterySymbolName(reading.batteryPercent)).font(.caption)
                Label("\(reading.batteryMv) mV", systemImage: "bolt.fill").font(.caption)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(reading.timestamp)))
                    Text(seconds < 60 ? "\(seconds) 秒前更新" : "\(seconds / 60) 分钟前更新").font(.caption).foregroundColor(.secondary)
                }
            }
            if reading.batteryMv > 3600 {
                Label("检测到电压超过 3.6V，请立即检查是否误接外部高压电源！", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundColor(.orange)
            }
        }
        .senseCardStyle()
    }

    private func chartCard(device: SensorDevice) -> some View {
        let samples = store.samples(for: device.deviceKey, range: range)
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
                        LineMark(x: .value("时间", sample.timestamp), y: .value("数值", metricTemperature ? sample.temperatureC : sample.humidityPercent))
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
