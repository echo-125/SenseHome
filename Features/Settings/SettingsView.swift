import SwiftUI
import UniformTypeIdentifiers

struct JSONBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var weather: WeatherService
    @EnvironmentObject private var webhook: WebhookService
    @EnvironmentObject private var alerts: AlertManager
    @EnvironmentObject private var backup: BackupService

    @State private var showCityPicker = false
    @State private var exportDocument: JSONBackupDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var pendingBackup: SenseHomeBackup?
    @State private var showRestoreConfirm = false
    @State private var notificationMessage = ""

    var body: some View {
        NavigationView {
            Form {
                weatherSection
                webhookSection
                alertSection
                protocolSection
                demoSection
                backupSection
                aboutSection
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showCityPicker) {
                WeatherCitySheet().environmentObject(weather)
            }
            .fileExporter(isPresented: $showExporter, document: exportDocument, contentType: .json,
                          defaultFilename: backup.suggestedFilename()) { result in
                switch result {
                case .success:
                    settings.backupStatus = "备份已导出"
                case .failure(let error):
                    settings.backupStatus = "导出失败：\(error.localizedDescription)"
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                handleImport(result)
            }
            .alert("确认还原备份", isPresented: $showRestoreConfirm) {
                Button("取消", role: .cancel) { pendingBackup = nil }
                Button("覆盖还原", role: .destructive) {
                    if let pendingBackup {
                        backup.applyBackup(pendingBackup)
                        self.pendingBackup = nil
                    }
                }
            } message: {
                Text("将使用备份文件覆盖当前设备、历史记录、自定义规则、告警配置与天气城市设置。")
            }
        }
    }

    private var weatherSection: some View {
        Section("天气与位置") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.weatherSettings.cachedWeather?.cityName ?? "暂无缓存天气")
                        .font(.subheadline.weight(.medium))
                    if let w = settings.weatherSettings.cachedWeather {
                        Text("\(w.description) \(String(format: "%.1f°C", w.temperatureC)) · 湿度 \(Int(w.humidityPercent))%")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                Spacer()
                if settings.isWeatherLoading { ProgressView().scaleEffect(0.8) }
            }
            LabeledContent("定位方式", value: settings.weatherSettings.mode == .gps ? "GPS 自动定位" : "手动城市")
            if let city = settings.weatherSettings.manualCity {
                LabeledContent("已选城市", value: "\(city.name) · \(city.latitude.formatted()), \(city.longitude.formatted())")
            }
            if let gpsName = settings.weatherSettings.lastGPSName {
                LabeledContent("最近 GPS 位置", value: gpsName)
            }
            Button { showCityPicker = true } label: { Label("手动搜索城市", systemImage: "magnifyingglass") }
            Button {
                weather.requestGPSLocation()
            } label: { Label("GPS 一键定位", systemImage: "location.fill") }
            Button { weather.forceRefresh() } label: { Label("立即刷新天气", systemImage: "arrow.clockwise") }
            Picker("刷新间隔", selection: $settings.weatherSettings.refreshIntervalMinutes) {
                Text("15 分钟").tag(15)
                Text("30 分钟").tag(30)
                Text("60 分钟").tag(60)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("自定义天气 JSON 接口 URL（可选）").font(.caption).foregroundColor(.secondary)
                TextField("留空使用 Open-Meteo；支持 {lat}/{lon}", text: $settings.weatherSettings.customWeatherURL)
                    .font(.caption).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if let error = settings.weatherError {
                Text(error).font(.caption).foregroundColor(.orange)
            }
        }
    }

    private var webhookSection: some View {
        Section {
            Toggle("启用局域网 Webhook 上报", isOn: $settings.webhookConfig.enabled)
            TextField("目标 URL，如 http://192.168.1.10:8123/api/...", text: $settings.webhookConfig.urlString)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().font(.caption)
            Picker("上报间隔", selection: $settings.webhookConfig.intervalSeconds) {
                Text("30 秒").tag(TimeInterval(30))
                Text("60 秒").tag(TimeInterval(60))
                Text("5 分钟").tag(TimeInterval(300))
                Text("15 分钟").tag(TimeInterval(900))
            }
            Toggle("附带室外天气", isOn: $settings.webhookConfig.includeWeather)
            Toggle("上报时常亮防锁屏", isOn: $settings.webhookConfig.keepScreenOn)
        } header: {
            Text("局域网 Webhook 上报（F4）")
        } footer: {
            Text("支持局域网 HTTP 上报至 Home Assistant、Node-RED 或自建服务器。")
        }
    }

    private var alertSection: some View {
        Section("本地阈值告警（F3）") {
            Button {
                alerts.requestAuthorization { granted in
                    notificationMessage = granted ? "通知权限已开启" : "未授权，请到系统设置中开启通知"
                }
            } label: { Label("请求本地通知权限", systemImage: "bell.badge.fill") }
            if !notificationMessage.isEmpty {
                Text(notificationMessage).font(.caption).foregroundColor(.secondary)
            }
            if settings.deviceDirectory.isEmpty {
                Text("添加设备后可逐台配置温度、湿度、低电量与异常高压阈值。")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                ForEach(settings.deviceDirectory) { item in
                    NavigationLink {
                        DeviceAlertSettingsView(deviceKey: item.deviceKey)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayName).font(.subheadline)
                            Text("\(item.room) · \(item.protocolName)").font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }
            }
            if !settings.alertHistory.isEmpty {
                Text("最近告警：\(settings.alertHistory.first?.message ?? "")")
                    .font(.caption2).foregroundColor(.secondary).lineLimit(2)
            }
        }
    }

    private var protocolSection: some View {
        Section("协议工坊与解码器") {
            NavigationLink {
                ProtocolStudioView()
            } label: { Label("协议工坊与 BLE 嗅探器", systemImage: "hammer.fill") }
            LabeledContent("已启用自定义解码规则", value: "\(settings.customRules.count) 条")
            Text("内置支持 PVVX、ATC1441、BTHome v2、MiBeacon、Qingping、SwitchBot，并可热注册自定义规则。")
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    private var demoSection: some View {
        Section {
            Toggle("Demo 模拟模式", isOn: $settings.isDemoMode)
            Text("开启后注入客厅 ATC_AACC78、卧室 BTHome_卧室、书房 ATC_书房 3 台虚拟传感器、30 天历史曲线与演示室外天气，同时用于验证小组件与 Webhook。")
                .font(.caption).foregroundColor(.secondary)
        } header: {
            Text("演示与硬件验证")
        }
    }

    private var backupSection: some View {
        Section {
            Button {
                do {
                    let data = try backup.makeBackupData()
                    exportDocument = JSONBackupDocument(data: data)
                    settings.backupStatus = "已生成备份，请选择保存位置"
                    showExporter = true
                } catch {
                    settings.backupStatus = "导出失败：\(error.localizedDescription)"
                }
            } label: { Label("导出备份 JSON", systemImage: "square.and.arrow.up") }
            Button {
                showImporter = true
            } label: { Label("导入还原 JSON", systemImage: "square.and.arrow.down") }
            if !settings.backupStatus.isEmpty {
                Text(settings.backupStatus).font(.caption).foregroundColor(.secondary)
            }
            Text("备份包含设备缓存、自定义房间、历史曲线、协议工坊规则、告警配置与天气城市设置，可在自签重装后一键恢复。")
                .font(.caption2).foregroundColor(.secondary)
        } header: {
            Text("数据备份与还原")
        }
    }

    private var aboutSection: some View {
        Section("关于") {
            LabeledContent("应用", value: "SenseHome")
            LabeledContent("版本", value: "1.1.0")
            LabeledContent("最低系统", value: "iOS 16.0")
            LabeledContent("技术栈", value: "SwiftUI · CoreBluetooth · Charts")
            Text("开源米家风蓝牙温湿度传感器客户端，零第三方依赖。未连接硬件时推荐开启 Demo 模式。")
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let backupValue = try backup.validateBackup(data)
            pendingBackup = backupValue
            showRestoreConfirm = true
        } catch {
            settings.backupStatus = "导入失败：\(error.localizedDescription)"
        }
    }
}
