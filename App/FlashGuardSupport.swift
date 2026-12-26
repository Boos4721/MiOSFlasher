import Foundation
import UIKit
import UserNotifications
import MiOSFlasherCore

/// Delivers FlashGuard completion / failure notifications.
final class FlashGuardNotifier {
    static let shared = FlashGuardNotifier()

    private var requested = false

    func requestAuthorizationIfNeeded() {
        guard !requested else { return }
        requested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func deliver(_ notification: FlashGuard.Notification) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "mios.flashguard.\(UUID().uuidString)",
                                            content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false))
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}

/// Tracks battery level for FlashGuard and disables the idle timer while a guarded operation is active.
@MainActor
final class FlashGuardSystemObserver: ObservableObject {
    var onBatteryLevel: ((Double) -> Void)?

    private var tokens: [NSObjectProtocol] = []

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIDevice.batteryLevelDidChangeNotification,
                                         object: nil,
                                         queue: .main) { [weak self] _ in
            Task { @MainActor in self?.emitBattery() }
        })
        tokens.append(center.addObserver(forName: UIDevice.batteryStateDidChangeNotification,
                                         object: nil,
                                         queue: .main) { [weak self] _ in
            Task { @MainActor in self?.emitBattery() }
        })
    }

    deinit {
        let center = NotificationCenter.default
        tokens.forEach { center.removeObserver($0) }
    }

    var currentBatteryPercent: Double {
        let level = UIDevice.current.batteryLevel
        return level < 0 ? -1 : Double(level) * 100.0
    }

    private func emitBattery() {
        onBatteryLevel?(currentBatteryPercent)
    }

    static func setIdleTimerDisabled(_ disabled: Bool) {
        if UIApplication.shared.isIdleTimerDisabled != disabled {
            UIApplication.shared.isIdleTimerDisabled = disabled
        }
    }
}
