import WidgetKit
import SwiftUI

struct SenseHomeWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct SenseHomeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SenseHomeWidgetEntry {
        SenseHomeWidgetEntry(date: Date(), snapshot: Self.demoSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (SenseHomeWidgetEntry) -> Void) {
        completion(SenseHomeWidgetEntry(date: Date(), snapshot: SnapshotStore.load() ?? Self.demoSnapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SenseHomeWidgetEntry>) -> Void) {
        let entry = SenseHomeWidgetEntry(date: Date(), snapshot: SnapshotStore.load() ?? Self.demoSnapshot)
        let next = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    static let demoSnapshot = WidgetSnapshot(
        updatedAt: Date(),
        primary: WidgetSensorSummary(deviceKey: "demo", name: "客厅温湿度", room: "客厅", temperatureC: 23.6, humidityPercent: 48, batteryPercent: 91),
        rooms: [
            WidgetSensorSummary(deviceKey: "r1", name: "卧室", room: "卧室", temperatureC: 21.8, humidityPercent: 53, batteryPercent: 86),
            WidgetSensorSummary(deviceKey: "r2", name: "书房", room: "书房", temperatureC: 24.9, humidityPercent: 45, batteryPercent: 95)
        ],
        weather: OutdoorWeatherSnapshot(temperatureC: 18.6, humidityPercent: 42, description: "晴", symbolName: "sun.max.fill", cityName: "北京", maxTemperatureC: 24, minTemperatureC: 11.5, timestamp: Date())
    )
}

struct SenseHomeWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: SenseHomeWidgetEntry

    var body: some View {
        ZStack {
            if family == .systemMedium {
                mediumBody
            } else {
                smallBody
            }
        }
        .modifier(SenseHomeWidgetBackgroundModifier())
    }

    private func tempText(_ value: Double?, digits: Int = 1, unit: String = "°") -> String {
        guard let value, value.isFinite else { return "--" }
        return String(format: "%.\(digits)f%@", value, unit)
    }

    @ViewBuilder
    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.snapshot?.primary?.room ?? "SenseHome")
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                Image(systemName: entry.snapshot?.weather?.symbolName ?? "sun.max.fill")
                    .foregroundColor(.orange)
            }
            if let primary = entry.snapshot?.primary {
                Text(tempText(primary.temperatureC))
                    .font(.system(size: 38, weight: .bold, design: .rounded)).minimumScaleFactor(0.7).lineLimit(1)
                Text("湿度 \(primary.humidityPercent.map { String(format: "%.0f%%", $0) } ?? "--")")
                    .font(.subheadline).foregroundColor(.secondary)
            } else {
                Text("--").font(.system(size: 34, weight: .bold))
                Text("打开 App 同步数据").font(.caption2).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Text(bottomLine)
                .font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }
        .padding(4)
    }

    @ViewBuilder
    private var mediumBody: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("室内 · \(entry.snapshot?.primary?.room ?? "客厅")")
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                if let primary = entry.snapshot?.primary {
                    Text(tempText(primary.temperatureC, unit: "°C"))
                        .font(.system(size: 30, weight: .bold, design: .rounded)).minimumScaleFactor(0.7).lineLimit(1)
                    Text("湿度 \(primary.humidityPercent.map { String(format: "%.0f%%", $0) } ?? "--") · 电量 \(primary.batteryPercent.map { "\($0)%" } ?? "--")")
                        .font(.caption2).foregroundColor(.secondary).lineLimit(1)
                } else {
                    Text("暂无数据").font(.headline)
                }
                Divider()
                HStack(spacing: 4) {
                    Image(systemName: entry.snapshot?.weather?.symbolName ?? "cloud.sun.fill")
                        .foregroundColor(.orange)
                    Text(entry.snapshot?.weather.map { String(format: "%@ %.1f°C", $0.description, $0.temperatureC) } ?? "暂无天气")
                        .font(.caption).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("房间概览").font(.caption).foregroundColor(.secondary)
                if let rooms = entry.snapshot?.rooms, !rooms.isEmpty {
                    ForEach(rooms.prefix(3)) { room in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(room.room).font(.caption2).foregroundColor(.secondary)
                                Text(room.name).font(.caption).lineLimit(1)
                            }
                            Spacer()
                            Text("\(tempText(room.temperatureC)) / \(room.humidityPercent.map { String(format: "%.0f%%", $0) } ?? "--")")
                                .font(.caption).fontWeight(.medium)
                        }
                    }
                } else {
                    Text("添加传感器后显示").font(.caption).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(6)
    }

    private var bottomLine: String {
        guard let primary = entry.snapshot?.primary, let weather = entry.snapshot?.weather else {
            return entry.snapshot?.weather.map { "\($0.cityName) \($0.description)" } ?? "SenseHome · 点击刷新"
        }
        guard let primaryTemp = primary.temperatureC else {
            return "\(weather.description) \(String(format: "%.1f", weather.temperatureC))° · 等待室内数据"
        }
        let diff = primaryTemp - weather.temperatureC
        let phrase = abs(diff) < 0.1 ? "与室外相近" : (diff > 0 ? "比室外暖 \(String(format: "%.1f", diff))°" : "比室外凉 \(String(format: "%.1f", -diff))°")
        return "\(weather.description) \(String(format: "%.1f", weather.temperatureC))° · \(phrase)"
    }
}

struct SenseHomeWidgetBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(.fill.tertiary, for: .widget)
        } else {
            content.background(Color(UIColor.secondarySystemBackground))
        }
    }
}

struct SenseHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SenseHomeWidget", provider: SenseHomeWidgetProvider()) { entry in
            SenseHomeWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("SenseHome 室内环境")
        .description("查看室内温湿度、室外天气与房间摘要。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct SenseHomeWidgetBundle: WidgetBundle {
    var body: some Widget {
        SenseHomeWidget()
    }
}
