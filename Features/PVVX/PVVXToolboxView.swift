import SwiftUI

struct PVVXToolboxView: View {
    @EnvironmentObject private var store: DeviceStore
    @StateObject private var client = PVVXGATTClient()
    let deviceKey: String
    let identifier: String
    let macAddress: String
    let protocolName: String

    @State private var tempSteps = 0
    @State private var humiSteps = 0
    @State private var fetchCount = 100
    @State private var didLoadOffsets = false

    init(deviceKey: String, identifier: String, macAddress: String, protocolName: String = "") {
        self.deviceKey = deviceKey
        self.identifier = identifier
        self.macAddress = macAddress
        self.protocolName = protocolName
    }

    var body: some View {
        List {
            if !protocolName.isEmpty && protocolName != SensorProtocolName.pvvx {
                Section("非 PVVX 固件提示") {
                    Label("当前设备解析协议为 \(protocolName)，PVVX 工具箱仅适用于支持 0x1F10 GATT 服务的 PVVX 固件设备。", systemImage: "info.circle.fill")
                        .font(.caption).foregroundColor(.orange)
                }
            }

            Section("连接状态") {
                HStack {
                    Circle().fill(client.isConnected ? Color.green : Color.gray).frame(width: 9, height: 9)
                    Text(client.statusText).font(.subheadline.weight(.medium))
                    Spacer()
                    if client.isBusy { ProgressView().scaleEffect(0.8) }
                }
                if !client.progressText.isEmpty {
                    Text(client.progressText).font(.caption).foregroundColor(.green)
                }
                if let error = client.errorMessage {
                    Text(error).font(.caption).foregroundColor(.red)
                }
                HStack {
                    Button(client.isConnected ? "断开连接" : "连接设备") {
                        if client.isConnected {
                            client.disconnect()
                        } else {
                            client.connect(identifier: identifier, macAddress: macAddress)
                        }
                    }.buttonStyle(.borderedProminent).tint(client.isConnected ? .gray : .green)
                    Spacer()
                    Text(macAddress.isEmpty ? identifier : macAddress)
                        .font(.caption2.monospaced()).foregroundColor(.secondary).lineLimit(1)
                }
                if let firmware = client.firmwareVersion {
                    LabeledContent("固件版本", value: firmware)
                }
                if let hardware = client.hardwareVersion {
                    LabeledContent("硬件版本", value: hardware)
                }
            }

            Section("1. 同步时间到温度计屏幕") {
                Button {
                    client.syncTime()
                } label: { Label("发送本地时间校时（0x23）", systemImage: "clock.arrow.circlepath") }
                    .disabled(!client.isConnected)
            }

            Section("2. 拉取内置 Flash 离线历史") {
                Stepper("请求条数：\(fetchCount) 条", value: $fetchCount, in: 1...1000, step: 10)
                Button {
                    client.fetchHistory(count: UInt16(fetchCount))
                } label: { Label("开始拉取离线历史（0x35）", systemImage: "arrow.down.doc.fill") }
                    .disabled(!client.isConnected)
                if let lastSync = client.lastHistorySyncDate {
                    LabeledContent("上次同步时间", value: lastSync.formatted(date: .abbreviated, time: .shortened))
                } else {
                    LabeledContent("上次同步时间", value: "尚未同步")
                }
                HStack(spacing: 8) {
                    if client.isBusy {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Image(systemName: "checkmark.circle").foregroundColor(.green)
                    }
                    Text("本次已拉取 \(client.fetchedHistoryCount) 条离线记录")
                        .font(.caption).foregroundColor(.secondary)
                }
                Text("终止包（cnt=0 且 ts=0）或超时后自动去重合并至本机历史曲线。长按屏幕可手动结束。")
                    .font(.caption2).foregroundColor(.secondary)
                Button("停止并导入当前已收记录", role: .destructive) {
                    client.stopHistoryFetchAndImport()
                }
                .disabled(client.history.isEmpty)

                ForEach(client.history.sorted(by: { $0.timestamp > $1.timestamp }).prefix(50)) { record in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(record.timestamp, format: .dateTime.month().day().hour().minute()).font(.caption)
                            Spacer()
                            Text("#\(record.count)").font(.caption2).foregroundColor(.secondary)
                        }
                        Text(String(format: "%.2f°C · %.2f%% · %d mV", record.temperatureC, record.humidityPercent, record.batteryMv))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            }

            Section("3. 安全温湿度偏移校准") {
                if let offsets = client.offsets {
                    LabeledContent("当前读取偏移", value: String(format: "%+.1f°C / %+.0f%%", offsets.tempOffsetC, offsets.humiOffsetPercent))
                } else {
                    Text("修改前会自动读取 0x55 配置包，仅替换温度与湿度偏移字节，其余字节原样写回。")
                        .font(.caption).foregroundColor(.secondary)
                }
                Stepper("温度偏移：\(String(format: "%+.1f", Double(tempSteps) * 0.1)) °C", value: $tempSteps, in: -50...50)
                Stepper("湿度偏移：\(humiSteps >= 0 ? "+" : "")\(humiSteps) %", value: $humiSteps, in: -20...20)
                HStack {
                    Button("读取当前配置 (0x55)") { client.readOffsets() }.disabled(!client.isConnected)
                    Spacer()
                    Button("保存偏移并写回") {
                        client.saveOffsets(tempSteps: Int8(clamping: tempSteps), humiSteps: Int8(clamping: humiSteps))
                    }.disabled(!client.isConnected).fontWeight(.semibold)
                }
            }

            Section("最近回包") {
                Text(client.lastResponseHex.isEmpty ? "暂无回包" : client.lastResponseHex)
                    .font(.caption2.monospaced()).foregroundColor(.secondary).textSelection(.enabled)
            }
        }
        .navigationTitle("PVVX 工具箱")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            client.onHistoryImported = { records in
                store.importHistory(deviceKey: deviceKey, records: records)
            }
            client.connect(identifier: identifier, macAddress: macAddress)
        }
        .onDisappear { client.disconnect() }
        .onChange(of: client.offsets) { newValue in
            if let newValue, !didLoadOffsets {
                tempSteps = Int(newValue.tempOffsetSteps)
                humiSteps = Int(newValue.humiOffsetSteps)
                didLoadOffsets = true
            }
        }
    }
}
