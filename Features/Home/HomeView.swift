import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var weather: WeatherService

    @State private var selectedRoom = "全部"
    @State private var showNewRoomAlert = false
    @State private var newRoomName = ""
    @State private var editingDevice: SensorDevice?
    @State private var rawDevice: SensorDevice?
    @State private var showWeatherCity = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    private var baseRooms: [String] { ["全部", "客厅", "卧室", "书房"] + store.rooms.filter { !["客厅", "卧室", "书房"].contains($0) } }
    private var filteredDevices: [SensorDevice] {
        store.sortedDevices.filter { selectedRoom == "全部" || $0.room == selectedRoom }
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color.senseCanvas.ignoresSafeArea()
                ScrollView {
                    LazyVStack(spacing: 14) {
                        IndoorOutdoorWeatherCard(weather: weather, primary: store.primaryDevice) {
                            showWeatherCity = true
                        }
                        roomFilterBar

                        if filteredDevices.isEmpty {
                            emptyState
                        } else {
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(filteredDevices) { device in
                                    NavigationLink {
                                        DeviceDetailView(deviceKey: device.deviceKey)
                                    } label: {
                                        SensorCardView(device: device)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button {
                                            store.setPrimary(deviceKey: device.deviceKey)
                                        } label: {
                                            Label(device.isPrimary ? "当前主室内传感器" : "设为室内主传感器", systemImage: "house.circle.fill")
                                        }
                                        .disabled(device.isPrimary)
                                        Button {
                                            store.togglePin(deviceKey: device.deviceKey)
                                        } label: {
                                            Label(device.pinned ? "取消置顶" : "置顶", systemImage: "pin")
                                        }
                                        Button {
                                            editingDevice = device
                                        } label: {
                                            Label("修改名称与房间", systemImage: "pencil")
                                        }
                                        Button {
                                            rawDevice = device
                                        } label: {
                                            Label("查看原始广播包", systemImage: "waveform")
                                        }
                                        Divider()
                                        Button(role: .destructive) {
                                            store.delete(deviceKey: device.deviceKey)
                                        } label: {
                                            Label("删除设备", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    ble.restartScanning()
                    weather.forceRefresh()
                    try? await Task.sleep(nanoseconds: 600_000_000)
                }
            }
            .navigationTitle("温湿家")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        DiscoveryView(addMode: true)
                    } label: {
                        Image(systemName: "plus").fontWeight(.semibold)
                    }
                    .accessibilityLabel("扫描添加设备")
                }
            }
            .sheet(item: $editingDevice) { device in
                EditDeviceSheet(device: device)
                    .environmentObject(store)
            }
            .sheet(item: $rawDevice) { device in
                RawPacketSheet(device: device)
            }
            .sheet(isPresented: $showWeatherCity) {
                WeatherCitySheet()
                    .environmentObject(weather)
            }
            .alert("新建自定义房间", isPresented: $showNewRoomAlert) {
                TextField("房间名称", text: $newRoomName)
                Button("取消", role: .cancel) { newRoomName = "" }
                Button("添加") {
                    store.addRoom(newRoomName)
                    if !newRoomName.trimmingCharacters(in: .whitespaces).isEmpty {
                        selectedRoom = newRoomName.trimmingCharacters(in: .whitespaces)
                    }
                    newRoomName = ""
                }
            }
        }
    }

    private var roomFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(baseRooms, id: \.self) { room in
                    Button {
                        selectedRoom = room
                    } label: {
                        Text(room)
                            .font(.subheadline.weight(selectedRoom == room ? .semibold : .regular))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(selectedRoom == room ? Color.green : Color.senseCard)
                            .foregroundColor(selectedRoom == room ? .white : .primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    showNewRoomAlert = true
                } label: {
                    Text("+ 自定义房间")
                        .font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.senseCard)
                        .foregroundColor(.green)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sensor.tag.radiowaves.forward")
                .font(.system(size: 42)).foregroundColor(.green.opacity(0.75))
            Text(selectedRoom == "全部" ? "还没有传感器" : "\(selectedRoom)暂无设备")
                .font(.headline)
            Text("点击右上角 + 扫描添加附近传感器，或在「我的」开启 Demo 模拟模式。")
                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(30).senseCardStyle()
    }
}

struct IndoorOutdoorWeatherCard: View {
    @ObservedObject var weather: WeatherService
    let primary: SensorDevice?
    let onCityTap: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button(action: onCityTap) {
                    HStack(spacing: 4) {
                        Image(systemName: "location.fill")
                        Text(weather.currentWeather?.cityName ?? "选择城市")
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.subheadline).foregroundColor(.primary)
                }
                Spacer()
                if weather.isLoading {
                    ProgressView().scaleEffect(0.8)
                }
                Button {
                    weather.forceRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.subheadline)
                }
                .accessibilityLabel("刷新天气")
            }

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("室外天气", systemImage: "sun.max.fill").font(.caption).foregroundColor(.orange)
                    if let w = weather.currentWeather {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(String(format: "%.1f°", w.temperatureC))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                            Image(systemName: w.symbolName).font(.title3).foregroundColor(.orange)
                        }
                        Text("\(w.description) · 湿度 \(Int(w.humidityPercent.rounded()))%").font(.caption).foregroundColor(.secondary)
                        Text("最高 \(String(format: "%.0f", w.maxTemperatureC))° / 最低 \(String(format: "%.0f", w.minTemperatureC))°")
                            .font(.caption2).foregroundColor(.secondary)
                    } else {
                        Text("--.-°").font(.system(size: 34, weight: .bold))
                        Text(weather.lastError ?? "下拉或点击刷新获取天气").font(.caption).foregroundColor(.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Rectangle().fill(Color.secondary.opacity(0.15)).frame(width: 1, height: 82)

                VStack(alignment: .leading, spacing: 5) {
                    Label("主室内 · \(primary?.room ?? "室内")", systemImage: "house.fill").font(.caption).foregroundColor(.green).lineLimit(1)
                    if let r = primary?.lastReading {
                        Text(String(format: "%.1f°C", r.temperatureC))
                            .font(.system(size: 32, weight: .bold, design: .rounded)).minimumScaleFactor(0.8)
                        Text(String(format: "室内湿度 %.1f%%", r.humidityPercent)).font(.caption).foregroundColor(.secondary)
                        Text(primary?.displayName ?? "").font(.caption2).foregroundColor(.secondary).lineLimit(1)
                    } else {
                        Text("--.-°").font(.system(size: 34, weight: .bold))
                        Text("等待主传感器数据").font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let indoor = primary?.lastReading?.temperatureC, let outdoor = weather.currentWeather?.temperatureC {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left.right.circle.fill").font(.caption)
                    Text(comparisonText(indoor: indoor, outdoor: outdoor, indoorHumidity: primary?.lastReading?.humidityPercent ?? 0, outdoorHumidity: weather.currentWeather?.humidityPercent ?? 0))
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                .foregroundColor(.green)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.green.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .senseCardStyle()
    }

    private func comparisonText(indoor: Double, outdoor: Double, indoorHumidity: Double, outdoorHumidity: Double) -> String {
        let humidityDelta = indoorHumidity - outdoorHumidity
        let humText: String
        if abs(humidityDelta) < 1 { humText = "湿度接近" }
        else if humidityDelta > 0 { humText = "湿度偏高 \(Int(humidityDelta.rounded()))%" }
        else { humText = "湿度偏低 \(Int((-humidityDelta).rounded()))%" }
        return "\(deltaSummary(indoor: indoor, outdoor: outdoor)) · \(humText)"
    }
}

struct SensorCardView: View {
    let device: SensorDevice

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: device.protocolName == SensorProtocolName.bthome ? "sensor.fill" : "thermometer.medium")
                    .font(.caption).foregroundColor(.secondary)
                Text(device.protocolName)
                    .font(.system(size: 9, weight: .semibold))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.green.opacity(0.1)).foregroundColor(.green)
                    .clipShape(Capsule())
                Spacer(minLength: 2)
                if let reading = device.lastReading {
                    SignalBarsView(rssi: reading.rssi)
                    Image(systemName: batterySymbolName(reading.batteryPercent))
                        .font(.caption2).foregroundColor(.secondary)
                }
            }

            if let reading = device.lastReading, reading.batteryMv > 3600 {
                HStack(spacing: 3) {
                    Text(String(format: "%.1fV", Double(reading.batteryMv) / 1000) + " ⚠")
                        .font(.caption2.weight(.bold)).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.orange).clipShape(Capsule())
                    Text("高压").font(.caption2).foregroundColor(.orange)
                    Spacer()
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if let r = device.lastReading {
                    Text(String(format: "%.1f", r.temperatureC))
                        .font(.system(size: 34, weight: .bold, design: .rounded)).minimumScaleFactor(0.75)
                    Text("°C").font(.subheadline.weight(.medium)).foregroundColor(.secondary)
                } else {
                    Text("--.-").font(.system(size: 32, weight: .bold)).foregroundColor(.secondary)
                }
            }
            HStack {
                Text("湿度").font(.caption).foregroundColor(.secondary)
                Spacer()
                Text(device.lastReading.map { String(format: "%.1f%%", $0.humidityPercent) } ?? "--%")
                    .font(.subheadline.weight(.semibold)).foregroundColor(.blue)
            }

            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(device.displayName).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 2)
                    if device.isPrimary { Image(systemName: "house.fill").font(.caption2).foregroundColor(.green) }
                    if device.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundColor(.orange) }
                }
                HStack {
                    Text(device.room).font(.caption2).foregroundColor(.secondary)
                    Spacer()
                    if let r = device.lastReading {
                        let comfort = ComfortStatus.evaluate(temp: r.temperatureC, humidity: r.humidityPercent)
                        Text(comfort.word).font(.caption2.weight(.medium)).foregroundColor(comfort.color)
                    }
                }
            }
        }
        .senseCardStyle()
    }
}

struct EditDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: DeviceStore
    let device: SensorDevice
    @State private var name: String
    @State private var room: String

    init(device: SensorDevice) {
        self.device = device
        _name = State(initialValue: device.displayName)
        _room = State(initialValue: device.room)
    }

    var body: some View {
        NavigationView {
            Form {
                Section("设备信息") {
                    TextField("设备名称", text: $name)
                    Picker("所在房间", selection: $room) {
                        ForEach(Array(Set(store.rooms + [room])).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    TextField("或输入自定义房间", text: $room)
                }
                Section { LabeledContent("协议", value: device.protocolName); LabeledContent("设备标识", value: device.deviceKey) }
            }
            .navigationTitle("编辑设备")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.updateMetadata(deviceKey: device.deviceKey, name: name, room: room)
                        dismiss()
                    }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct RawPacketSheet: View {
    @Environment(\.dismiss) private var dismiss
    let device: SensorDevice

    var body: some View {
        NavigationView {
            List {
                Section("最近一次原始载荷") {
                    Text(device.lastRawHex.isEmpty ? "暂无广播载荷" : device.lastRawHex)
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                if let reading = device.lastReading {
                    Section("解析结果") {
                        LabeledContent("设备键", value: reading.deviceKey)
                        LabeledContent("MAC", value: reading.macAddress.isEmpty ? "无（使用 UUID）" : reading.macAddress)
                        LabeledContent("温度", value: String(format: "%.2f °C", reading.temperatureC))
                        LabeledContent("湿度", value: String(format: "%.2f %%", reading.humidityPercent))
                        LabeledContent("电压", value: "\(reading.batteryMv) mV")
                        LabeledContent("RSSI", value: "\(reading.rssi) dBm")
                    }
                }
            }
            .navigationTitle("原始广播包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

struct WeatherCitySheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var weather: WeatherService
    @State private var query = ""
    @State private var results: [CitySearchResult] = []
    @State private var searching = false

    var body: some View {
        NavigationView {
            List {
                Section("定位") {
                    Button {
                        weather.requestGPSLocation()
                        dismiss()
                    } label: { Label("使用 GPS 当前位置", systemImage: "location.fill") }
                }
                Section("搜索城市") {
                    HStack {
                        TextField("输入城市名，如 上海、杭州", text: $query)
                            .onSubmit { runSearch() }
                        if searching { ProgressView().scaleEffect(0.8) }
                        Button("搜索") { runSearch() }.disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ForEach(results) { city in
                        Button {
                            weather.selectCity(city)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(city.displayName).foregroundColor(.primary)
                                Text("\(city.name) · \(city.latitude.formatted())°, \(city.longitude.formatted())°")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("城市与天气")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        Task {
            let found = await weather.searchCities(q)
            await MainActor.run { results = found; searching = false }
        }
    }
}
