import Combine
import CoreLocation
import Foundation

final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var currentWeather: OutdoorWeather?
    @Published var selectedCity: CitySearchResult?
    @Published var isLoading: Bool = false
    @Published var lastError: String?
    @Published var lastUpdated: Date?

    @Published var refreshIntervalMinutes: Int {
        didSet {
            let clamped = max(1, min(24 * 60, refreshIntervalMinutes))
            if clamped != refreshIntervalMinutes {
                refreshIntervalMinutes = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.refreshInterval)
            rescheduleTimer()
        }
    }

    @Published var customWeatherURL: String {
        didSet {
            defaults.set(customWeatherURL, forKey: Keys.customURL)
        }
    }

    static let notificationName = NSNotification.Name("OutdoorWeatherDidUpdate")
    static let defaultLatitude = 39.9042
    static let defaultLongitude = 116.4074
    static let defaultCityName = "北京"

    private enum Keys {
        static let refreshInterval = "weatherRefreshIntervalMinutes"
        static let customURL = "weatherCustomURL"
        static let selectedCity = "weatherSelectedCity.v1"
    }

    private let provider: WeatherProvider
    private let session: URLSession
    private let defaults: UserDefaults
    private let locationManager: CLLocationManager
    private var lastLocationCity: CitySearchResult?
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var demoActiveUntil: Date?

    init(provider: WeatherProvider = OpenMeteoWeatherProvider(),
         session: URLSession = .shared,
         defaults: UserDefaults = .standard) {
        self.provider = provider
        self.session = session
        self.defaults = defaults
        let savedInterval = defaults.object(forKey: Keys.refreshInterval) as? Int ?? 15
        self.refreshIntervalMinutes = max(1, min(24 * 60, savedInterval))
        self.customWeatherURL = defaults.string(forKey: Keys.customURL) ?? ""
        if let data = defaults.data(forKey: Keys.selectedCity),
           let city = try? JSONDecoder().decode(CitySearchResult.self, from: data) {
            self.selectedCity = city
            self.lastLocationCity = city
        }
        self.locationManager = CLLocationManager()
        super.init()
        self.locationManager.delegate = self
        rescheduleTimer()
    }

    deinit {
        timer?.invalidate()
        refreshTask?.cancel()
    }

    func requestGPSLocation() {
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
    }

    func refreshNow() {
        startRefresh(force: false)
    }

    func forceRefresh() {
        startRefresh(force: true)
    }

    func searchCities(_ query: String) async -> [CitySearchResult] {
        do {
            return try await provider.searchCities(query: query)
        } catch {
            await MainActor.run { self.lastError = error.localizedDescription }
            return []
        }
    }

    func selectCity(_ city: CitySearchResult) {
        selectedCity = city
        persistCity(city)
        forceRefresh()
    }

    func setDemoWeather() {
        refreshTask?.cancel()
        refreshTask = nil
        let demo = OutdoorWeather(
            cityName: "演示城市",
            temperatureC: 18.6,
            humidityPercent: 42,
            apparentTemperatureC: 19.2,
            description: "晴",
            symbolName: "sun.max.fill",
            maxTemperatureC: 24.0,
            minTemperatureC: 11.5,
            latitude: Self.defaultLatitude,
            longitude: Self.defaultLongitude,
            timestamp: Date()
        )
        demoActiveUntil = Date().addingTimeInterval(15 * 60)
        isLoading = false
        lastError = nil
        currentWeather = demo
        lastUpdated = demo.timestamp
        NotificationCenter.default.post(name: Self.notificationName, object: self)
    }

    func weather(at date: Date, base: Double? = nil) -> Double {
        let reference = base ?? currentWeather?.temperatureC ?? 20
        let hour = Calendar.current.component(.hour, from: date)
        return reference + sin(Double(hour - 14) * .pi / 12) * 3
    }

    private func startRefresh(force: Bool) {
        if let demoUntil = demoActiveUntil, Date() < demoUntil, !force {
            return
        }
        let target = selectedCity ?? lastLocationCity ?? CitySearchResult(
            id: 0, name: Self.defaultCityName, latitude: Self.defaultLatitude, longitude: Self.defaultLongitude
        )
        if !force, let weather = currentWeather,
           abs(weather.latitude - target.latitude) < 0.01,
           abs(weather.longitude - target.longitude) < 0.01 {
            let maxAge = Double(min(15, refreshIntervalMinutes)) * 60
            if Date().timeIntervalSince(weather.timestamp) < maxAge {
                return
            }
        }

        refreshTask?.cancel()
        isLoading = true
        refreshTask = Task { [weak self] in
            guard let self else { return }
            do {
                let weather = try await self.loadWeather(latitude: target.latitude, longitude: target.longitude, cityName: target.name)
                if Task.isCancelled { return }
                await MainActor.run {
                    self.currentWeather = weather
                    self.lastUpdated = weather.timestamp
                    self.lastError = nil
                    self.isLoading = false
                    NotificationCenter.default.post(name: Self.notificationName, object: self)
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                await MainActor.run {
                    self.lastError = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    private func loadWeather(latitude: Double, longitude: Double, cityName: String) async throws -> OutdoorWeather {
        let trimmedCustom = customWeatherURL.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func persistCity(_ city: CitySearchResult) {
        if let data = try? JSONEncoder().encode(city) {
            defaults.set(data, forKey: Keys.selectedCity)
        }
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        let interval = TimeInterval(max(1, refreshIntervalMinutes)) * 60
        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        manager.stopUpdatingLocation()
        let city = CitySearchResult(
            id: -1,
            name: "当前位置",
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            displayName: "当前位置"
        )
        let apply = {
            self.lastLocationCity = city
            self.selectedCity = city
            self.refreshNow()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let apply = { self.lastError = error.localizedDescription }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }
}
