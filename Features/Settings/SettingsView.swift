import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var weather: WeatherService
    @EnvironmentObject private var webhook: WebhookService

    @State private var showCityPicker = false
    @State private var customRuleCount = DecoderRegistry.shared.allRules().count

    var body: some View {
        NavigationView {
            Form {
                Section("天气与位置") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(weather.currentWeather?.cityName ?? "未选择城市").font(.subheadline.weight(.medium))
                            if let w = weather.currentWeather {
                                Text("\(w.description) \(String(format: "%.1f°C", w.temperatureC)) · 湿度 \(Int(w.humidityPercent))%")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        if weather.isLoading { ProgressView().scaleEffect(0.8) }
                    }
                    Button { showCityPicker = true } label: { Label("手动搜索城市", systemImage: "magnifyingglass") }
                    Button {
                        weather.requestGPSLocation()
                    } label: { Label("GPS 一键定位", systemImage: "location.fill") }
                    Button { weather.forceRefresh() } label: { Label("立即刷新天气", systemImage: "arrow.clockwise") }
                    Picker("刷新间隔", selection: $weather.refreshIntervalMinutes) {
                        Text("15 分钟").tag(15)
                        Text("30 分钟").tag(30)
                        Text("60 分钟").tag(60)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自定义天气 JSON 接口 URL（可选）").font(.caption).foregroundColor(.secondary)
                        TextField("留空使用 Open-Meteo；支持 {lat}/{lon}", text: $weather.customWeatherURL)
                            .font(.caption).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if let error = weather.lastError { Text(error).font(.caption).foregroundColor(.orange) }
                }

                Section {
                    Toggle("启用局域网 Webhook 上报", isOn: $webhook.config.enabled)
                    TextField("目标 URL，如 http://192.168.1.10:8123/api/...", text: $webhook.config.urlString)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().font(.caption)
                    Picker("上报间隔", selection: $webhook.config.intervalSeconds) {
                        Text("30 秒").tag(TimeInterval(30))
                        Text("60 秒").tag(TimeInterval(60))
                        Text("5 分钟").tag(TimeInterval(300))
                        Text("15 分钟").tag(TimeInterval(900))
                    }
                    Toggle("附带室外天气", isOn: $webhook.config.includeWeather)
                    Toggle("上报时常亮防锁屏", isOn: $webhook.config.keepScreenOn)
                } header: {
                    Text("局域网 Webhook 上报（F4）")
                } footer: {
                    Text("支持局域网 HTTP 上报至 Home Assistant、Node-RED 或自建服务器。")
                }

                Section("自定义 HTTP Headers") {
                    ForEach($webhook.config.headers) { $header in
                        HStack(spacing: 6) {
                            TextField("键", text: $header.key).font(.caption).frame(maxWidth: .infinity)
                            TextField("值", text: $header.value).font(.caption).frame(maxWidth: .infinity)
                            Button {
                                webhook.config.headers.removeAll { $0.id == header.id }
                            } label: { Image(systemName: "minus.circle.fill").foregroundColor(.red) }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button { webhook.config.headers.append(WebhookHeader(key: "", value: "")) } label: {
                        Label("添加 Header（如 Authorization）", systemImage: "plus").font(.caption)
                    }
                }

                Section("推送测试与最近日志") {
                    Button {
                        Task { _ = await webhook.sendNow(devices: store.devices, weather: webhook.config.includeWeather ? weather.currentWeather : nil) }
                    } label: {
                        HStack {
                            Label(webhook.isSending ? "正在推送…" : "立即测试推送", systemImage: "paperplane.fill")
                            if webhook.isSending { Spacer(); ProgressView().scaleEffect(0.8) }
                        }
                    }
                    .disabled(webhook.isSending)
                    if !webhook.lastTestSummary.isEmpty {
                        Text(webhook.lastTestSummary).font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    }
                    ForEach(webhook.logs.prefix(20)) { log in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Circle().fill(log.success ? Color.green : Color.red).frame(width: 7, height: 7)
                                Text("HTTP \(log.statusCode) · \(log.durationMs) ms").font(.caption.weight(.medium))
                                Spacer()
                                Text(log.date, format: .dateTime.hour().minute().second()).font(.caption2).foregroundColor(.secondary)
                            }
                            Text(log.summary).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                        }
                    }
                }

                Section("协议工坊与解码器") {
                    NavigationLink {
                        ProtocolStudioView()
                    } label: { Label("协议工坊与 BLE 嗅探器", systemImage: "hammer.fill") }
                    HStack {
                        Text("已启用自定义解码规则")
                        Spacer()
                        Text("\(customRuleCount) 条").foregroundColor(.secondary)
                    }
                    Text("自定义规则与内置解码器使用同一热注册表，保存后立即参与广播解析。")
                        .font(.caption2).foregroundColor(.secondary)
                }

                Section {
                    Toggle("Demo 模拟模式", isOn: Binding(
                        get: { store.isDemoMode },
                        set: { enabled in
                            store.setDemoMode(enabled)
                            if enabled { weather.setDemoWeather() }
                        }
                    ))
                    Text("开启后注入客厅 ATC_AACC78、卧室 BTHome_卧室、书房 ATC_书房 3 台虚拟传感器、30 天历史曲线与演示室外天气，同时用于验证小组件与 Webhook。")
                        .font(.caption).foregroundColor(.secondary)
                } header: {
                    Text("演示与硬件验证")
                }

                Section("关于") {
                    LabeledContent("应用", value: "SenseHome · 温湿家")
                    LabeledContent("最低系统", value: "iOS 16.0")
                    LabeledContent("技术栈", value: "SwiftUI · CoreBluetooth · Charts")
                    Text("开源米家风蓝牙温湿度传感器客户端，零第三方依赖。未连接硬件时推荐开启 Demo 模式。")
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showCityPicker) {
                WeatherCitySheet().environmentObject(weather)
            }
            .onAppear { customRuleCount = DecoderRegistry.shared.allRules().count }
            .onChange(of: webhook.config.keepScreenOn) { _ in webhook.applyIdleTimer() }
        }
    }
}
