import Foundation
import UIKit
import Combine

final class WebhookService: ObservableObject {
    var payloadProvider: (() -> ([SensorDevice], OutdoorWeather?))?

    private let settings: SettingsStore
    private let session: URLSession
    private var timer: Timer?
    private var manualStop = false
    private var cancellables = Set<AnyCancellable>()

    init(settings: SettingsStore, session: URLSession = .shared) {
        self.settings = settings
        self.session = session
        rescheduleTimer()
        applyIdleTimer()
        settings.$webhookConfig
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.restartTimer()
                self?.applyIdleTimer()
            }
            .store(in: &cancellables)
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
        let keepOn = settings.webhookConfig.keepScreenOn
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
            self.settings.webhookLogs = []
            self.settings.webhookLastTestSummary = ""
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func sendTestNow() async -> Bool {
        let payload = payloadProvider?() ?? ([], settings.weatherSettings.cachedWeather)
        return await sendNow(devices: payload.0, weather: payload.1)
    }

    @discardableResult
    func sendNow(devices: [SensorDevice], weather: OutdoorWeather?) async -> Bool {
        let config = settings.webhookConfig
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
            await record(statusCode: 0, durationMs: duration, summary: "数据编码失败：\(error.localizedDescription)",
                         success: false, urlString: urlString)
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

        await MainActor.run { self.settings.isWebhookSending = true }

        do {
            let (data, response) = try await session.data(for: request)
            let duration = Self.elapsedMs(since: intervalStart)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let success = (200..<300).contains(statusCode)
            let rawText = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bodySummary = String(rawText.prefix(200))
            let logSummary = bodySummary.isEmpty ? "HTTP \(statusCode)" : bodySummary
            await record(statusCode: statusCode, durationMs: duration, summary: logSummary,
                         success: success, urlString: urlString)
            return success
        } catch {
            let duration = Self.elapsedMs(since: intervalStart)
            let message = String(error.localizedDescription.prefix(200))
            await record(statusCode: 0, durationMs: duration, summary: message, success: false, urlString: urlString)
            return false
        }
    }

    private func sendFromTimer() async {
        guard settings.webhookConfig.enabled, !manualStop else { return }
        let payload = payloadProvider?() ?? ([], settings.weatherSettings.cachedWeather)
        _ = await sendNow(devices: payload.0, weather: payload.1)
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard settings.webhookConfig.enabled, !manualStop else { return }
        let interval = max(1, settings.webhookConfig.intervalSeconds)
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
                date: Date(), statusCode: statusCode, durationMs: durationMs,
                summary: summary, success: success, urlString: urlString
            )
            self.settings.webhookLogs.insert(log, at: 0)
            if self.settings.webhookLogs.count > 20 {
                self.settings.webhookLogs = Array(self.settings.webhookLogs.prefix(20))
            }
            self.settings.webhookLastTestSummary = success
                ? "发送成功（HTTP \(statusCode)，\(durationMs) ms）"
                : "发送失败（HTTP \(statusCode)）：\(summary)"
            self.settings.isWebhookSending = false
        }
    }
}
