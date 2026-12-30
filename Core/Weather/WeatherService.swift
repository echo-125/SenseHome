import Combine
import CoreLocation
import Foundation

final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let notificationName = NSNotification.Name("OutdoorWeatherDidUpdate")
    static let defaultLatitude = 39.9042
    static let defaultLongitude = 116.4074
    static let defaultCityName = "北京"

    private let settings: SettingsStore
    private let provider: WeatherProvider
    private let session: URLSession
    private let locationManager: CLLocationManager
    private let geocoder = CLGeocoder()
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var gpsTimeoutWorkItem: DispatchWorkItem?
    private var demoActiveUntil: Date?
    private var waitingForGPSAuthorization = false
    private var cancellables = Set<AnyCancellable>()

    var currentWeather: OutdoorWeather? {
        settings.weatherSettings.cachedWeather
    }

    init(settings: SettingsStore,
         provider: WeatherProvider = OpenMeteoWeatherProvider(),
         session: URLSession = .shared) {
        self.settings = settings
        self.provider = provider
        self.session = session
        self.locationManager = CLLocationManager()
        super.init()
        self.locationManager.delegate = self
        self.locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        rescheduleTimer()
        settings.$weatherSettings
            .map { $0.refreshIntervalMinutes }
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rescheduleTimer() }
            .store(in: &cancellables)
    }

    deinit {
        timer?.invalidate()
        refreshTask?.cancel()
        gpsTimeoutWorkItem?.cancel()
        geocoder.cancelGeocode()
    }

    func handleAppBecameActive() {
        if let demoUntil = demoActiveUntil, Date() < demoUntil, settings.isDemoMode { return }
        let cached = settings.weatherSettings.cachedWeather
        if cached == nil || Date().timeIntervalSince(cached!.timestamp) > 15 * 60 {
            refreshForCurrentMode(force: false)
        }
    }

    func requestGPSLocation() {
        demoActiveUntil = nil
        if settings.isDemoMode { settings.isDemoMode = false }
        settings.weatherSettings.mode = .gps
        switch locationManager.authorizationStatus {
        case .notDetermined:
            waitingForGPSAuthorization = true
            settings.isWeatherLoading = true
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            settings.weatherError = "定位权限未授权，请在系统设置中允许 SenseHome 使用定位"
            fallbackToSavedGPSOrCached(error: "定位权限未授权")
        default:
            beginLocationRequest()
        }
    }

    func refreshNow() {
        refreshForCurrentMode(force: false)
    }

    func forceRefresh() {
        if settings.isDemoMode {
            setDemoWeather()
            return
        }
        refreshForCurrentMode(force: true)
    }

    func searchCities(_ query: String) async -> [CitySearchResult] {
        do {
            return try await provider.searchCities(query: query)
        } catch {
            await MainActor.run { self.settings.weatherError = error.localizedDescription }
            return []
        }
    }

    func selectCity(_ city: CitySearchResult) {
        demoActiveUntil = nil
        if settings.isDemoMode { settings.isDemoMode = false }
        settings.weatherSettings.mode = .manual
        settings.weatherSettings.manualCity = city
        settings.weatherSettings.cachedWeather = nil
        settings.weatherError = nil
        fetch(latitude: city.latitude, longitude: city.longitude, cityName: city.name, force: true)
    }

    func setDemoWeather() {
        refreshTask?.cancel()
        refreshTask = nil
        let demo = OutdoorWeather(
            cityName: "演示城市", temperatureC: 18.6, humidityPercent: 42,
            apparentTemperatureC: 19.2, description: "晴", symbolName: "sun.max.fill",
            maxTemperatureC: 24.0, minTemperatureC: 11.5,
            latitude: Self.defaultLatitude, longitude: Self.defaultLongitude, timestamp: Date()
        )
        demoActiveUntil = Date().addingTimeInterval(24 * 3600)
        settings.isWeatherLoading = false
        settings.weatherError = nil
        settings.weatherSettings.cachedWeather = demo
        NotificationCenter.default.post(name: Self.notificationName, object: self)
    }

    func disableDemoWeather() {
        demoActiveUntil = nil
        refreshForCurrentMode(force: true)
    }

    func weather(at date: Date, base: Double? = nil) -> Double {
        let reference = base ?? settings.weatherSettings.cachedWeather?.temperatureC ?? 20
        let hour = Calendar.current.component(.hour, from: date)
        return reference + sin(Double(hour - 14) * .pi / 12) * 3
    }

    private func refreshForCurrentMode(force: Bool) {
        if !force, let demoUntil = demoActiveUntil, Date() < demoUntil, settings.isDemoMode { return }
        if !force, let cached = settings.weatherSettings.cachedWeather,
           Date().timeIntervalSince(cached.timestamp) < 15 * 60 {
            return
        }
        let current = settings.weatherSettings
        switch current.mode {
        case .manual:
            if let city = current.manualCity {
                fetch(latitude: city.latitude, longitude: city.longitude, cityName: city.name, force: force)
            } else if let cached = current.cachedWeather {
                fetch(latitude: cached.latitude, longitude: cached.longitude, cityName: cached.cityName, force: force)
            } else {
                fetch(latitude: Self.defaultLatitude, longitude: Self.defaultLongitude, cityName: Self.defaultCityName, force: force)
            }
        case .gps:
            let status = locationManager.authorizationStatus
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                beginLocationRequest()
            } else if let coord = current.lastGPSCoordinate {
                fetch(latitude: coord.latitude, longitude: coord.longitude,
                      cityName: current.lastGPSName ?? "当前位置", force: force)
            } else if let cached = current.cachedWeather {
                fetch(latitude: cached.latitude, longitude: cached.longitude,
                      cityName: cached.cityName, force: force)
            } else {
                fetch(latitude: Self.defaultLatitude, longitude: Self.defaultLongitude, cityName: Self.defaultCityName, force: force)
            }
        }
    }

    private func beginLocationRequest() {
        gpsTimeoutWorkItem?.cancel()
        waitingForGPSAuthorization = false
        settings.isWeatherLoading = true
        settings.weatherError = nil
        locationManager.startUpdatingLocation()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.locationManager.stopUpdatingLocation()
            self.settings.weatherError = "定位超时，已尝试使用上次保存的位置"
            self.fallbackToSavedGPSOrCached(error: "定位超时")
        }
        gpsTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: item)
    }

    private func fallbackToSavedGPSOrCached(error: String) {
        gpsTimeoutWorkItem?.cancel()
        locationManager.stopUpdatingLocation()
        waitingForGPSAuthorization = false
        if let coord = settings.weatherSettings.lastGPSCoordinate {
            fetch(latitude: coord.latitude, longitude: coord.longitude,
                  cityName: settings.weatherSettings.lastGPSName ?? "当前位置", force: true, clearErrorOnSuccess: true)
        } else {
            settings.isWeatherLoading = false
            settings.weatherError = error
        }
    }

    private func fetch(latitude: Double, longitude: Double, cityName: String,
                       force: Bool, clearErrorOnSuccess: Bool = false) {
        if !force, let cached = settings.weatherSettings.cachedWeather,
           abs(cached.latitude - latitude) < 0.01, abs(cached.longitude - longitude) < 0.01,
           Date().timeIntervalSince(cached.timestamp) < 15 * 60 {
            return
        }
        refreshTask?.cancel()
        settings.isWeatherLoading = true
        if !clearErrorOnSuccess { settings.weatherError = nil }
        let customTemplate = settings.weatherSettings.customWeatherURL
        refreshTask = Task { [weak self] in
            guard let self else { return }
            do {
                let weather = try await self.loadWeather(latitude: latitude, longitude: longitude,
                                                         cityName: cityName, customTemplate: customTemplate)
                if Task.isCancelled { return }
                await MainActor.run {
                    self.settings.weatherSettings.cachedWeather = weather
                    self.settings.isWeatherLoading = false
                    self.settings.weatherError = nil
                    NotificationCenter.default.post(name: Self.notificationName, object: self)
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                await MainActor.run {
                    self.settings.isWeatherLoading = false
                    self.settings.weatherError = error.localizedDescription
                }
            }
        }
    }

    private func loadWeather(latitude: Double, longitude: Double, cityName: String,
                             customTemplate: String) async throws -> OutdoorWeather {
        let trimmedCustom = customTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            guard let url = Self.buildCustomWeatherURL(template: trimmedCustom, latitude: latitude, longitude: longitude) else {
                throw WeatherError.invalidURL
            }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "GET"
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw WeatherError.httpStatus(http.statusCode)
            }
            return try OpenMeteoWeatherProvider.parseWeather(data: data, cityName: cityName, latitude: latitude, longitude: longitude)
        }
        return try await provider.fetchWeather(latitude: latitude, longitude: longitude, cityName: cityName)
    }

    static func buildCustomWeatherURL(template: String, latitude: Double, longitude: Double) -> URL? {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hasPlaceholder = trimmed.contains("{lat}") || trimmed.contains("{lon}")
        if hasPlaceholder {
            let replaced = trimmed
                .replacingOccurrences(of: "{lat}", with: String(latitude))
                .replacingOccurrences(of: "{lon}", with: String(longitude))
            return URL(string: replaced)
        }
        guard var components = URLComponents(string: trimmed) else { return URL(string: trimmed) }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "latitude", value: String(latitude)))
        items.append(URLQueryItem(name: "longitude", value: String(longitude)))
        components.queryItems = items
        return components.url ?? URL(string: trimmed)
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        let interval = TimeInterval(max(1, settings.weatherSettings.refreshIntervalMinutes)) * 60
        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func formatPlacemark(_ placemark: CLPlacemark) -> String? {
        let parts = [placemark.locality, placemark.subLocality].compactMap { value -> String? in
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        if parts.count >= 2 {
            if parts[0] == parts[1] { return parts[0] }
            return parts.joined(separator: "·")
        }
        if let first = parts.first { return first }
        let fallback = [placemark.administrativeArea, placemark.name].compactMap { $0 }.first
        return fallback?.isEmpty == false ? fallback : nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if waitingForGPSAuthorization {
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                waitingForGPSAuthorization = false
                beginLocationRequest()
            } else if status == .denied || status == .restricted {
                waitingForGPSAuthorization = false
                settings.weatherError = "定位权限未授权，请在系统设置中允许 SenseHome 使用定位"
                fallbackToSavedGPSOrCached(error: "定位权限未授权")
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        manager.stopUpdatingLocation()
        gpsTimeoutWorkItem?.cancel()
        let coordinate = SavedCoordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        settings.weatherSettings.lastGPSCoordinate = coordinate
        settings.weatherSettings.mode = .gps
        let fallbackName = settings.weatherSettings.lastGPSName ?? "当前位置"
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let name = placemarks?.first.flatMap { self.formatPlacemark($0) } ?? fallbackName
                self.settings.weatherSettings.lastGPSName = name
                self.fetch(latitude: coordinate.latitude, longitude: coordinate.longitude, cityName: name, force: true)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        manager.stopUpdatingLocation()
        settings.weatherError = error.localizedDescription
        fallbackToSavedGPSOrCached(error: error.localizedDescription)
    }
}
