import SwiftUI
import Combine

final class AppEnvironment: ObservableObject {
    let settings: SettingsStore
    let store: DeviceStore
    let ble: BLEManager
    let weather: WeatherService
    let webhook: WebhookService
    let alerts: AlertManager
    let backup: BackupService
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    init() {
        let settings = SettingsStore()
        let store = DeviceStore()
        let ble = BLEManager()
        let weather = WeatherService(settings: settings)
        let webhook = WebhookService(settings: settings)
        let alerts = AlertManager(settings: settings)
        let backup = BackupService(store: store, settings: settings)

        self.settings = settings
        self.store = store
        self.ble = ble
        self.weather = weather
        self.webhook = webhook
        self.alerts = alerts
        self.backup = backup

        ble.store = store
        webhook.payloadProvider = { (store.devices, settings.weatherSettings.cachedWeather) }
        store.onDeviceUpdated = { [weak alerts] device in
            guard let alerts else { return }
            DispatchQueue.main.async {
                alerts.evaluate(device: device)
            }
        }

        store.$devices
            .map { devices in
                devices.map { DeviceDirectoryItem(deviceKey: $0.deviceKey, displayName: $0.displayName, room: $0.room, protocolName: $0.protocolName) }
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak settings] items in settings?.deviceDirectory = items }
            .store(in: &cancellables)

        store.$devices
            .receive(on: RunLoop.main)
            .sink { [weak ble] devices in ble?.updateBoundDevices(devices) }
            .store(in: &cancellables)

        settings.$weatherSettings
            .map { $0.cachedWeather }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak store] weather in store?.updateWidgetSnapshot(weather: weather) }
            .store(in: &cancellables)

        store.$devices
            .throttle(for: .seconds(3), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak store, weak settings] _ in
                store?.updateWidgetSnapshot(weather: settings?.weatherSettings.cachedWeather)
            }
            .store(in: &cancellables)

        settings.$isDemoMode
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak store, weak weather] enabled in
                store?.setDemoMode(enabled)
                if enabled {
                    weather?.setDemoWeather()
                } else {
                    weather?.disableDemoWeather()
                }
            }
            .store(in: &cancellables)
    }

    func start() {
        if started {
            appBecameActive()
            return
        }
        started = true
        settings.deviceDirectory = store.devices.map {
            DeviceDirectoryItem(deviceKey: $0.deviceKey, displayName: $0.displayName, room: $0.room, protocolName: $0.protocolName)
        }
        ble.updateBoundDevices(store.devices)
        store.setDemoMode(settings.isDemoMode)
        if settings.isDemoMode {
            weather.setDemoWeather()
        }
        store.updateWidgetSnapshot(weather: settings.weatherSettings.cachedWeather)
        webhook.start()
        webhook.applyIdleTimer()
        ble.startScanning()
        weather.handleAppBecameActive()
    }

    func appBecameActive() {
        webhook.applyIdleTimer()
        ble.startScanning()
        weather.handleAppBecameActive()
    }

    func appBecameBackground() {
        store.updateWidgetSnapshot(weather: settings.weatherSettings.cachedWeather)
        store.flush()
        settings.flush()
    }
}

@main
struct SenseHomeApp: App {
    @StateObject private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(environment.settings)
                .environmentObject(environment.store)
                .environmentObject(environment.ble)
                .environmentObject(environment.weather)
                .environmentObject(environment.webhook)
                .environmentObject(environment.alerts)
                .environmentObject(environment.backup)
                .onAppear { environment.start() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        environment.appBecameActive()
                    } else if phase == .background {
                        environment.appBecameBackground()
                    }
                }
        }
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("首页", systemImage: "house.fill") }
                .tag(0)
            DiscoveryView()
                .tabItem { Label("发现", systemImage: "dot.radiowaves.left.and.right") }
                .tag(1)
            SettingsView()
                .tabItem { Label("我的", systemImage: "person.fill") }
                .tag(2)
        }
        .accentColor(Color(hex: 0x18A058))
    }
}
