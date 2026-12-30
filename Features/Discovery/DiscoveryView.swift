import SwiftUI

struct DiscoveryView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var ble: BLEManager
    let addMode: Bool

    @State private var onlyKnown = true
    @State private var radarActive = false
    @State private var selectedPeripheral: DiscoveredPeripheral?

    init(addMode: Bool = false) { self.addMode = addMode }

    private var visiblePeripherals: [DiscoveredPeripheral] {
        ble.nearby.filter { onlyKnown ? ($0.reading != nil) : true }
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color.senseCanvas.ignoresSafeArea()
                VStack(spacing: 12) {
                    radarCard
                    HStack {
                        Toggle("仅显示已知传感器", isOn: $onlyKnown).font(.subheadline)
                        Spacer()
                        Text("\(visiblePeripherals.count) 台").font(.caption).foregroundColor(.secondary)
                    }.padding(.horizontal, 4)

                    List(visiblePeripherals) { peripheral in
                        Button {
                            if peripheral.reading != nil { selectedPeripheral = peripheral }
                        } label: {
                            PeripheralRowView(peripheral: peripheral, alreadyAdded: store.device(withKey: peripheral.reading?.deviceKey ?? "__none__") != nil)
                        }
                        .buttonStyle(.plain)
                        .disabled(peripheral.reading == nil)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable { ble.restartScanning() }
                }
                .padding(.horizontal, 14)
            }
            .navigationTitle(addMode ? "扫描添加" : "发现")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { ble.restartScanning() } label: {
                        Label(ble.isScanning ? "扫描中" : "重新扫描", systemImage: "arrow.triangle.2.circlepath").font(.caption)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        ProtocolStudioView()
                    } label: { Label("协议工坊", systemImage: "hammer.fill").font(.caption) }
                }
            }
            .sheet(item: $selectedPeripheral) { peripheral in
                AddPeripheralSheet(peripheral: peripheral)
                    .environmentObject(store)
            }
            .onAppear {
                ble.beginDiscovery(owner: "discovery")
                radarActive = true
            }
            .onDisappear {
                ble.endDiscovery(owner: "discovery")
            }
        }
    }

    private var radarCard: some View {
        VStack(spacing: 8) {
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    Circle().stroke(Color.green.opacity(radarActive ? 0.05 : 0.35), lineWidth: 2)
                        .frame(width: 130, height: 130)
                        .scaleEffect(radarActive ? 0.35 + CGFloat(index) * 0.45 : 1.0)
                        .animation(.easeOut(duration: 2.2).repeatForever(autoreverses: false).delay(Double(index) * 0.7), value: radarActive)
                }
                Circle().fill(Color.green.opacity(0.12)).frame(width: 58, height: 58)
                Image(systemName: "dot.radiowaves.left.and.right").font(.title2).foregroundColor(.green)
            }
            .frame(height: 128)
            Text(ble.bluetoothStateText).font(.subheadline.weight(.medium))
            Text(ble.errorMessage ?? "正在识别周边的 PVVX / ATC / BTHome / MiBeacon / Qingping / SwitchBot 传感器，点击卡片即可添加")
                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).lineLimit(2)
        }
        .frame(maxWidth: .infinity).senseCardStyle()
    }
}

struct PeripheralRowView: View {
    let peripheral: DiscoveredPeripheral
    let alreadyAdded: Bool

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(peripheral.reading != nil ? Color.green.opacity(0.15) : Color.secondary.opacity(0.12))
                .frame(width: 42, height: 42)
                .overlay(Image(systemName: peripheral.reading != nil ? "thermometer.sun.fill" : "dot.radiowaves.right")
                    .foregroundColor(peripheral.reading != nil ? .green : .secondary))
            VStack(alignment: .leading, spacing: 4) {
                Text(peripheral.reading?.name ?? (peripheral.localName.isEmpty ? "未命名蓝牙设备" : peripheral.localName))
                    .font(.subheadline.weight(.medium)).foregroundColor(.primary).lineLimit(1)
                Text(peripheral.reading.map { "\($0.protocolName) · \($0.macAddress.isEmpty ? $0.deviceKey : $0.macAddress)" } ?? peripheral.displayIdentifier)
                    .font(.caption2).foregroundColor(.secondary).lineLimit(1)
                if let r = peripheral.reading {
                    Text("温度 \(r.temperatureC.map { String(format: "%.1f°C", $0) } ?? "--")  湿度 \(r.humidityPercent.map { String(format: "%.1f%%", $0) } ?? "--")")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                Text("\(peripheral.rssi) dBm").font(.caption2).foregroundColor(.secondary)
                if alreadyAdded {
                    Text("已添加").font(.caption2).foregroundColor(.green)
                } else if peripheral.reading != nil {
                    Text("点击添加").font(.caption2).foregroundColor(.blue)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct AddPeripheralSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: DeviceStore
    let peripheral: DiscoveredPeripheral

    @State private var name: String
    @State private var room: String

    init(peripheral: DiscoveredPeripheral) {
        self.peripheral = peripheral
        _name = State(initialValue: peripheral.reading?.name ?? peripheral.localName)
        _room = State(initialValue: "客厅")
    }

    private func batteryAndVoltageText(_ reading: SensorReading) -> String {
        let battery = reading.batteryPercent.map { "\($0)%" } ?? "--"
        let voltage = reading.batteryMv.map { "\($0) mV" } ?? "--"
        return "\(battery) / \(voltage)"
    }

    var body: some View {
        NavigationView {
            Form {
                Section("命名为") { TextField("传感器名称", text: $name) }
                Section("分配房间") {
                    Picker("房间", selection: $room) {
                        ForEach(store.rooms, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("新房间名称", text: $room)
                }
                if let r = peripheral.reading {
                    Section("实时预览") {
                        LabeledContent("温度", value: r.temperatureC.map { String(format: "%.2f °C", $0) } ?? "--")
                        LabeledContent("湿度", value: r.humidityPercent.map { String(format: "%.2f %%", $0) } ?? "--")
                        LabeledContent("电量 / 电压", value: batteryAndVoltageText(r))
                        LabeledContent("协议", value: r.protocolName)
                    }
                }
            }
            .navigationTitle("添加传感器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入首页") {
                        store.addDiscovered(peripheral, name: name, room: room)
                        dismiss()
                    }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
