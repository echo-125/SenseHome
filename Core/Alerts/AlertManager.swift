import Foundation
import UserNotifications
import Combine

final class AlertManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    private let settings: SettingsStore
    private var tracker = AlertCooldownTracker()

    init(settings: SettingsStore) {
        self.settings = settings
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestAuthorization(completion: ((Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async {
                completion?(granted)
            }
        }
    }

    func evaluate(device: SensorDevice, now: Date = Date()) {
        guard let reading = device.lastReading, !reading.isEncrypted else { return }
        let config = settings.alertRule(for: device.deviceKey)
        let triggers = AlertEvaluator.evaluate(reading: reading, config: config)
        guard !triggers.isEmpty else {
            DispatchQueue.main.async { [weak self] in
                self?.settings.clearActiveAlerts(for: device.deviceKey)
            }
            return
        }
        let pending = tracker.pendingTriggers(triggers, deviceKey: device.deviceKey, now: now, cooldownMinutes: config.cooldownMinutes)
        settings.setActiveAlerts(triggers.map { $0.shortTitle }, for: device.deviceKey)
        guard !pending.isEmpty else { return }
        let events = pending.map { trigger in
            AlertEvent(deviceKey: device.deviceKey, deviceName: device.displayName, kind: trigger.kind,
                       message: "\(device.displayName)：\(trigger.message)", value: trigger.value,
                       threshold: trigger.threshold, timestamp: now)
        }
        settings.recordAlerts(events)
        for event in events {
            scheduleLocalNotification(event)
        }
    }

    private func scheduleLocalNotification(_ event: AlertEvent) {
        let content = UNMutableNotificationContent()
        content.title = "SenseHome 告警"
        content.body = event.message
        content.sound = .default
        let request = UNNotificationRequest(identifier: event.id.uuidString, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
