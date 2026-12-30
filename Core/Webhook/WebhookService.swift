import Foundation
import UIKit
import Combine

final class WebhookService: ObservableObject {
    @Published var config: WebhookConfig {
        didSet {
            persistConfig()
            restartTimer()
            applyIdleTimer()
        }
    }
    @Published private(set) var logs: [WebhookLog]
    @Published var lastTestSummary: String = ""
    @Published var isSending: Bool = false

    var payloadProvider: (() -> ([SensorDevice], OutdoorWeather?))?

    private enum Keys {
        static let config = "webhookConfig.v1"
        static let logs = "webhookLogs.v1"
    }

    private let defaults: UserDefaults
    private let session: URLSession
    private var timer: Timer?
    private var manualStop = false

    init(defaults: UserDefaults = .standard, session: URLSession = .shared) {
        self.defaults = defaults
        self.session = session
        if let data = defaults.data(forKey: Keys.config),
           let saved = try? JSONDecoder().decode(WebhookConfig.self, from: data) {
            self.config = saved
        } else {
            self.config = WebhookConfig()
        }
        if let data = defaults.data(forKey: Keys.logs),
           let savedLogs = try? JSONDecoder().decode([WebhookLog].self, from: data) {
            self.logs = Array(savedLogs.prefix(20))
        } else {
            self.logs = []
        }
        rescheduleTimer()
        applyIdleTimer()
    }

    deinit {
        timer?.invalidate()
    }

    func start() {
        manualStop = false
        restartTimer()
        applyIdleTimer()
    }

    func stop() {
        manualStop = true
        timer?.invalidate()
        timer = nil
    }

    func restartTimer() {
        if Thread.isMainThread {
            rescheduleTimer()
        } else {
            DispatchQueue.main.async { [weak self] in self?.rescheduleTimer() }
        }
    }

    func applyIdleTimer() {
        let keepOn = config.keepScreenOn
        if Thread.isMainThread {
            UIApplication.shared.isIdleTimerDisabled = keepOn
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = keepOn
            }
        }
    }

    func clearLogs() {
        let apply = {
            self.logs = []
            self.persistLogs()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    @discardableResult
    func sendNow(devices: [SensorDevice], weather: OutdoorWeather?) async -> Bool {
        let urlString = config.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let intervalStart = DispatchTime.now().uptimeNanoseconds

        guard let url = validURL(from: urlString) else {
            await record(statusCode: 0, durationMs: 0, summary: "Webhook 地址无效", success: false, urlString: urlString)
            return false
        }

        let body: Data
        do {
            body = try WebhookPayloadBuilder.makeJSON(
                devices: devices,
                weather: config.includeWeather ? weather : nil
            )
        } catch {
            let duration = Self.elapsedMs(since: intervalStart)
            await record(statusCode: 0, durationMs: duration, summary: "数据编码失败：\(error.localizedDescription)", success: false, urlString: urlString)
            return false
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for header in config.headers {
            let key = header.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            request.setValue(header.value, forHTTPHeaderField: key)
        }
        request.httpBody = body

        await MainActor.run { self.isSending = true }

        do {
            let (data, response) = try await session.data(for: request)
            let duration = Self.elapsedMs(since: intervalStart)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let success = (200..<300).contains(statusCode)
            let rawText = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bodySummary = String(rawText.prefix(200))
            let logSummary = bodySummary.isEmpty ? "HTTP \(statusCode)" : bodySummary
            await record(statusCode: statusCode, durationMs: duration, summary: logSummary, success: success, urlString: urlString)
            return success
        } catch {
            let duration = Self.elapsedMs(since: intervalStart)
            let message = String(error.localizedDescription.prefix(200))
            await record(statusCode: 0, durationMs: duration, summary: message, success: false, urlString: urlString)
            return false
        }
    }

    private func sendFromTimer() async {
        guard config.enabled, !manualStop else { return }
        let payload = payloadProvider?() ?? ([], nil)
        _ = await sendNow(devices: payload.0, weather: payload.1)
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard config.enabled, !manualStop else { return }
        let interval = max(1, config.intervalSeconds)
        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { [weak self] in await self?.sendFromTimer() }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func validURL(from string: String) -> URL? {
        guard !string.isEmpty, let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return url
    }

    private static func elapsedMs(since start: UInt64) -> Int {
        let end = DispatchTime.now().uptimeNanoseconds
        return Int((end >= start ? end - start : 0) / 1_000_000)
    }

    private func record(statusCode: Int, durationMs: Int, summary: String, success: Bool, urlString: String) async {
        await MainActor.run {
            let log = WebhookLog(
                date: Date(),
                statusCode: statusCode,
                durationMs: durationMs,
                summary: summary,
                success: success,
                urlString: urlString
            )
            self.logs.insert(log, at: 0)
            if self.logs.count > 20 {
                self.logs = Array(self.logs.prefix(20))
            }
            self.persistLogs()
            self.lastTestSummary = success
                ? "发送成功（HTTP \(statusCode)，\(durationMs) ms）"
                : "发送失败（HTTP \(statusCode)）：\(summary)"
            self.isSending = false
        }
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Keys.config)
        }
    }

    private func persistLogs() {
        if let data = try? JSONEncoder().encode(logs) {
            defaults.set(data, forKey: Keys.logs)
        }
    }
}
