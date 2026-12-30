import SwiftUI
import Combine

@main
struct SenseHomeApp: App {
    @StateObject private var store: DeviceStore
    @StateObject private var ble: BLEManager
    @StateObject private var weather: WeatherService
    @StateObject private var webhook: WebhookService
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = DeviceStore()
        let ble = BLEManager()
        let weather = WeatherService()
        let webhook = WebhookService()
        ble.store = store
        webhook.payloadProvider = { (store.devices, weather.currentWeather) }
        _store = StateObject(wrappedValue: store)
        _ble = StateObject(wrappedValue: ble)
        _weather = StateObject(wrappedValue: weather)
        _webhook = StateObject(wrappedValue: webhook)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .environmentObject(ble)
                .environmentObject(weather)
                .environmentObject(webhook)
                .onAppear {
                    webhook.start()
                    webhook.applyIdleTimer()
                    store.updateWidgetSnapshot(weather: weather.currentWeather)
                    ble.startScanning()
                }
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("OutdoorWeatherDidUpdate"))) { _ in
                    store.updateWidgetSnapshot(weather: weather.currentWeather)
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        webhook.applyIdleTimer()
                        ble.startScanning()
                    }
                }
        }
    }
}

struct RootTabView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var weather: WeatherService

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
        .onReceive(store.$devices) { _ in
            store.updateWidgetSnapshot(weather: weather.currentWeather)
        }
    }
}
