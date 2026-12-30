import SwiftUI

struct DeviceAlertSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var alerts: AlertManager
    let deviceKey: String

    @State private var rule = DeviceAlertConfig()
    @State private var authMessage = ""

    private var deviceName: String {
        settings.deviceDirectory.first(where: { $0.deviceKey == deviceKey })?.displayName ?? deviceKey
    }

    private var temperatureUpperEnabled: Binding<Bool> {
        Binding(get: { rule.temperatureUpperC != nil }, set: { rule.temperatureUpperC = $0 ? (rule.temperatureUpperC ?? 30.0) : nil })
    }
    private var temperatureLowerEnabled: Binding<Bool> {
        Binding(get: { rule.temperatureLowerC != nil }, set: { rule.temperatureLowerC = $0 ? (rule.temperatureLowerC ?? 16.0) : nil })
    }
    private var humidityUpperEnabled: Binding<Bool> {
        Binding(get: { rule.humidityUpperPercent != nil }, set: { rule.humidityUpperPercent = $0 ? (rule.humidityUpperPercent ?? 70.0) : nil })
    }
    private var humidityLowerEnabled: Binding<Bool> {
        Binding(get: { rule.humidityLowerPercent != nil }, set: { rule.humidityLowerPercent = $0 ? (rule.humidityLowerPercent ?? 35.0) : nil })
    }
    private var temperatureUpperValue: Binding<Double> {
        Binding(get: { rule.temperatureUpperC ?? 30.0 }, set: { rule.temperatureUpperC = $0 })
    }
    private var temperatureLowerValue: Binding<Double> {
        Binding(get: { rule.temperatureLowerC ?? 16.0 }, set: { rule.temperatureLowerC = $0 })
    }
    private var humidityUpperValue: Binding<Double> {
        Binding(get: { rule.humidityUpperPercent ?? 70.0 }, set: { rule.humidityUpperPercent = $0 })
    }
    private var humidityLowerValue: Binding<Double> {
        Binding(get: { rule.humidityLowerPercent ?? 35.0 }, set: { rule.humidityLowerPercent = $0 })
    }

    var body: some View {
        Form {
            Section("设备") {
                LabeledContent("名称", value: deviceName)
                Button("请求本地通知权限") {
                    alerts.requestAuthorization { granted in
                        authMessage = granted ? "通知权限已开启" : "未授权，请到系统设置中开启通知"
                    }
                }
                if !authMessage.isEmpty {
                    Text(authMessage).font(.caption).foregroundColor(.secondary)
                }
            }

            Section("温度阈值（°C）") {
                Toggle("高温上限告警", isOn: temperatureUpperEnabled)
                if rule.temperatureUpperC != nil {
                    Stepper(String(format: "上限：%.1f°C", rule.temperatureUpperC ?? 30.0), value: temperatureUpperValue, in: -20...60, step: 0.5)
                }
                Toggle("低温下限告警", isOn: temperatureLowerEnabled)
                if rule.temperatureLowerC != nil {
                    Stepper(String(format: "下限：%.1f°C", rule.temperatureLowerC ?? 16.0), value: temperatureLowerValue, in: -40...40, step: 0.5)
                }
            }

            Section("湿度阈值（%）") {
                Toggle("高湿上限告警", isOn: humidityUpperEnabled)
                if rule.humidityUpperPercent != nil {
                    Stepper(String(format: "上限：%.0f%%", rule.humidityUpperPercent ?? 70.0), value: humidityUpperValue, in: 20...100, step: 1)
                }
                Toggle("低湿下限告警", isOn: humidityLowerEnabled)
                if rule.humidityLowerPercent != nil {
                    Stepper(String(format: "下限：%.0f%%", rule.humidityLowerPercent ?? 35.0), value: humidityLowerValue, in: 0...90, step: 1)
                }
            }

            Section("电量与高压") {
                Toggle("低电量告警", isOn: $rule.lowBatteryEnabled)
                if rule.lowBatteryEnabled {
                    Stepper("低电量阈值：< \(rule.lowBatteryThresholdPercent)%", value: $rule.lowBatteryThresholdPercent, in: 5...50, step: 1)
                }
                Toggle("异常高压告警（默认开启）", isOn: $rule.highVoltageEnabled)
                if rule.highVoltageEnabled {
                    Stepper(String(format: "高压阈值：> %.2f V", Double(rule.highVoltageThresholdMv) / 1000.0), value: $rule.highVoltageThresholdMv, in: 2000...6000, step: 100)
                }
            }

            Section("通知冷却与记录") {
                Stepper("同一规则冷却：\(rule.cooldownMinutes) 分钟", value: $rule.cooldownMinutes, in: 1...240, step: 5)
                let recent = settings.recentAlerts(for: deviceKey, limit: 8)
                if recent.isEmpty {
                    Text("暂无告警记录").font(.caption).foregroundColor(.secondary)
                } else {
                    ForEach(recent) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.message).font(.caption)
                            Text(event.timestamp, format: .dateTime.month().day().hour().minute().second())
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("告警设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            rule = settings.alertRule(for: deviceKey)
            alerts.requestAuthorization { granted in
                authMessage = granted ? "通知权限已开启" : "未授权，请到系统设置中开启通知"
            }
        }
        .onChange(of: rule) { newValue in
            settings.setAlertRule(newValue, for: deviceKey)
        }
    }
}
