import SwiftUI
import UIKit

struct ProtocolStudioView: View {
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var settings: SettingsStore

    @State private var section = 0
    @State private var draft = CustomDecoderRule()
    @State private var testHex = "FFEEDDCCBBAA2909F415A40B550701"
    @State private var saveMessage = ""
    @State private var expandedPacketID: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("视图", selection: $section) {
                Text("BLE 嗅探").tag(0)
                Text("规则编辑器").tag(1)
                Text("已存规则").tag(2)
            }
            .pickerStyle(.segmented).padding(12)
            Divider()
            if section == 0 { snifferView }
            else if section == 1 { editorView }
            else { savedRulesView }
        }
        .background(Color.senseCanvas)
        .navigationTitle("协议工坊")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            ble.beginDiscovery(owner: "studio")
        }
        .onDisappear {
            ble.endDiscovery(owner: "studio")
        }
    }

    private var snifferView: some View {
        List {
            Section {
                Text("实时展示周边设备的 localName、Service Data 与 Manufacturer Data。点击条目可展开并基于此包生成解析模板。")
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(ble.nearby) { packet in
                Section {
                    DisclosureGroup(isExpanded: Binding(get: { expandedPacketID == packet.id }, set: { expandedPacketID = $0 ? packet.id : nil })) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !packet.serviceData.isEmpty {
                                Text("Service Data").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                                ForEach(packet.serviceData.keys.sorted(), id: \.self) { key in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("UUID \(key)").font(.caption2.monospaced()).foregroundColor(.blue)
                                        Text(packet.serviceData[key] ?? "").font(.caption.monospaced()).textSelection(.enabled)
                                    }
                                }
                            }
                            if !packet.manufacturerData.isEmpty {
                                Text("Manufacturer Data").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                                Text(packet.manufacturerData).font(.caption.monospaced()).textSelection(.enabled)
                            }
                            HStack {
                                Button {
                                    UIPasteboard.general.string = snifferSummary(packet)
                                } label: { Label("复制原始包", systemImage: "doc.on.doc").font(.caption) }
                                Spacer()
                                Button {
                                    createTemplate(from: packet)
                                } label: { Label("基于此包创建模板", systemImage: "wand.and.stars").font(.caption) }
                            }
                            .buttonStyle(.bordered)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(packet.localName.isEmpty ? "未命名设备" : packet.localName).font(.subheadline.weight(.medium))
                            Text("\(packet.peripheralID) · \(packet.rssi) dBm").font(.caption2).foregroundColor(.secondary).lineLimit(1)
                            if let first = packet.serviceData.keys.sorted().first {
                                Text("\(first): \(packet.serviceData[first] ?? "")").font(.caption2.monospaced()).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var editorView: some View {
        Form {
            Section("匹配条件") {
                TextField("规则名称", text: $draft.name)
                TextField("Service UUID（如 181A / FCD2，可留空）", text: $draft.serviceUUID)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                TextField("名称前缀（可留空）", text: $draft.namePrefix)
                    .autocorrectionDisabled()
                Stepper("最小字节长度：\(draft.minLength)", value: $draft.minLength, in: 1...255)
            }
            CustomFieldRuleEditor(title: "温度 (°C)", rule: $draft.temperature)
            CustomFieldRuleEditor(title: "湿度 (%)", rule: $draft.humidity)
            CustomFieldRuleEditor(title: "电量 (%)", rule: $draft.battery)
            CustomFieldRuleEditor(title: "电压 (mV)", rule: $draft.voltage)

            Section("实时 Hex 测试框") {
                TextField("粘贴十六进制载荷", text: $testHex, axis: .vertical)
                    .font(.caption.monospaced()).autocorrectionDisabled()
                    .textInputAutocapitalization(.characters).lineLimit(2...5)
                Button("填入示例载荷") {
                    testHex = "E803322D0B0B00"
                    draft.minLength = 7
                    draft.temperature = CustomFieldRule(offset: 0, type: .UInt16LE, scale: 0.1)
                    draft.humidity = CustomFieldRule(offset: 2, type: .UInt8, scale: 1)
                    draft.battery = CustomFieldRule(offset: 3, type: .UInt8, scale: 1)
                    draft.voltage = CustomFieldRule(offset: 4, type: .UInt16LE, scale: 1)
                }
                if let result = tryDecodeTest() {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("解码成功", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundColor(.green)
                        Text(previewEnvironmentalText(result)).font(.subheadline)
                        Text(previewPowerText(result)).font(.caption).foregroundColor(.secondary)
                    }
                } else {
                    Text(decodeErrorDescription()).font(.caption).foregroundColor(.orange)
                }
            }

            Section {
                Button {
                    if draft.name.trimmingCharacters(in: .whitespaces).isEmpty { draft.name = "自定义传感器 \(settings.customRules.count + 1)" }
                    settings.saveCustomRule(draft)
                    saveMessage = "已保存并热注册：\(draft.name)"
                } label: { Label("保存并热注册解码规则", systemImage: "checkmark.circle.fill").fontWeight(.semibold) }
                if !saveMessage.isEmpty { Text(saveMessage).font(.caption).foregroundColor(.green) }
            }
        }
    }

    private var savedRulesView: some View {
        List {
            if settings.customRules.isEmpty {
                Text("暂无自定义解码规则。在「规则编辑器」保存后会立即生效并持久化。")
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(settings.customRules) { rule in
                VStack(alignment: .leading, spacing: 6) {
                    Text(rule.name).font(.subheadline.weight(.semibold))
                    Text("UUID: \(rule.serviceUUID.isEmpty ? "任意" : rule.serviceUUID) · 前缀: \(rule.namePrefix.isEmpty ? "不限" : rule.namePrefix) · 最小长度: \(rule.minLength)")
                        .font(.caption2).foregroundColor(.secondary)
                    HStack {
                        Button {
                            draft = rule
                            section = 1
                        } label: { Label("编辑", systemImage: "pencil").font(.caption) }
                        Spacer()
                        Button(role: .destructive) {
                            settings.removeCustomRule(id: rule.id)
                        } label: { Label("删除", systemImage: "trash").font(.caption) }
                    }.buttonStyle(.borderless)
                }.padding(.vertical, 4)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func previewEnvironmentalText(_ result: SensorReading) -> String {
        let temperature = result.temperatureC.map { String(format: "%.3f °C", $0) } ?? "--"
        let humidity = result.humidityPercent.map { String(format: "%.3f %%", $0) } ?? "--"
        return "温度 \(temperature)  ·  湿度 \(humidity)"
    }

    private func previewPowerText(_ result: SensorReading) -> String {
        let battery = result.batteryPercent.map { "\($0)%" } ?? "--"
        let voltage = result.batteryMv.map { "\($0) mV" } ?? "--"
        return "电量 \(battery)  ·  电压 \(voltage)"
    }

    private func tryDecodeTest() -> SensorReading? {
        guard let data = HexCodec.data(from: testHex) else { return nil }
        return try? CustomRuleDecoder(rule: draft).decode(data: data, serviceUUID: draft.serviceUUID.isEmpty ? "CUSTOM" : draft.serviceUUID, fallbackID: "HEX-TEST")
    }

    private func decodeErrorDescription() -> String {
        guard let data = HexCodec.data(from: testHex) else { return "Hex 格式不正确，请检查偶数位数与字符" }
        do {
            _ = try CustomRuleDecoder(rule: draft).decode(data: data, serviceUUID: draft.serviceUUID.isEmpty ? "CUSTOM" : draft.serviceUUID, fallbackID: "HEX-TEST")
            return ""
        } catch { return "解码预览：\(error.localizedDescription)" }
    }

    private func snifferSummary(_ packet: DiscoveredPeripheral) -> String {
        var lines = ["name: \(packet.localName)", "id: \(packet.peripheralID)", "rssi: \(packet.rssi)"]
        for key in packet.serviceData.keys.sorted() { lines.append("\(key): \(packet.serviceData[key] ?? "")") }
        if !packet.manufacturerData.isEmpty { lines.append("mfg: \(packet.manufacturerData)") }
        return lines.joined(separator: "\n")
    }

    private func createTemplate(from packet: DiscoveredPeripheral) {
        let key = packet.serviceData.keys.sorted().first ?? ""
        let hex = packet.serviceData[key] ?? packet.manufacturerData
        draft.serviceUUID = key
        draft.minLength = max(1, HexCodec.data(from: hex)?.count ?? 1)
        testHex = hex
        section = 1
    }
}

struct CustomFieldRuleEditor: View {
    let title: String
    @Binding var rule: CustomFieldRule

    var body: some View {
        Section(title) {
            Stepper("起始字节偏移：\(rule.offset)", value: $rule.offset, in: 0...254)
            Picker("数据类型", selection: $rule.type) {
                ForEach(CustomFieldType.allCases) { Text($0.rawValue).tag($0) }
            }
            HStack {
                Text("缩放 scale")
                Spacer()
                TextField("1.0", value: $rule.scale, format: .number).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).frame(width: 110)
            }
            HStack {
                Text("加减偏移 offset")
                Spacer()
                TextField("0", value: $rule.bias, format: .number).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).frame(width: 110)
            }
        }
    }
}
