import Foundation

/// Pure, timer-free state machine that guards the app while a firmware flash
/// or theme upload is running.
///
/// iOS does not let an app prevent the screen from locking, incoming calls or
/// other system interruptions, so the guard only *observes* them, remembers
/// what happened and produces honest copy for the UI / local notifications.
public struct FlashGuard: Equatable, Sendable {

    public enum Operation: String, Equatable, Sendable {
        case firmwareFlash
        case themeUpload

        public var title: String {
            switch self {
            case .firmwareFlash: return "固件刷写"
            case .themeUpload: return "主题上传"
            }
        }
    }

    public enum InterruptionKind: String, Equatable, Sendable {
        case background
        case lowBattery
    }

    /// What happened while the app was away from the foreground.
    public enum ResumeStatus: Equatable, Sendable {
        case idle
        case stillActive(Operation)
        case completed(Operation)
        case failed(Operation, reason: String)

        public var message: String? {
            switch self {
            case .idle:
                return nil
            case .stillActive(let operation):
                return "已回到前台：\(operation.title)仍在进行，将通过现有断点续传路径继续；后台期间若连接中断，请留意后续结果。"
            case .completed(let operation):
                return "已回到前台：\(operation.title)已完成。"
            case .failed(let operation, let reason):
                return "已回到前台：\(operation.title)已失败：\(reason)"
            }
        }
    }

    public struct Warning: Equatable, Sendable {
        public let kind: InterruptionKind
        public let message: String
        public let at: Date
        public let batteryPercent: Double?

        public init(kind: InterruptionKind,
                    message: String,
                    at: Date,
                    batteryPercent: Double? = nil) {
            self.kind = kind
            self.message = message
            self.at = at
            self.batteryPercent = batteryPercent
        }
    }

    public struct Notification: Equatable, Sendable {
        public let operation: Operation
        public let success: Bool
        public let title: String
        public let body: String

        public init(operation: Operation, success: Bool, title: String, body: String) {
            self.operation = operation
            self.success = success
            self.title = title
            self.body = body
        }
    }

    public static let lowBatteryThresholdPercent: Double = 20

    /// Honest platform limitation copy shared by dialog / banner / log.
    public static let honestLimitationCopy =
        "iOS 无法阻止锁屏、来电或系统中断；刷写期间请保持 App 在前台并连接电源，切勿熄屏或远离热点。"

    public private(set) var activeOperation: Operation?
    public private(set) var startedAt: Date?
    public private(set) var isInBackground = false
    public private(set) var warnings: [Warning] = []
    public private(set) var lowBatteryWarned = false
    public private(set) var lastCompletedOperation: Operation?
    public private(set) var lastFailureReason: String?
    public private(set) var lastFailedOperation: Operation?
    public private(set) var failureAt: Date?
    public private(set) var pendingNotification: Notification?

    public init() {}

    public var isGuarding: Bool { activeOperation != nil }

    /// Idle timer must be disabled only while a guarded operation is active.
    public var shouldDisableIdleTimer: Bool { isGuarding }

    /// Back navigation needs an explicit confirmation dialog while guarding.
    public var backNavigationRequiresConfirmation: Bool { isGuarding }

    public var backConfirmationMessage: String? {
        guard let operation = activeOperation else { return nil }
        return "\(operation.title)正在进行中。离开当前页面不会停止操作，但请保持 App 在前台、不要锁屏或熄灭屏幕。\(FlashGuard.honestLimitationCopy)"
    }

    @discardableResult
    public mutating func begin(_ operation: Operation, at date: Date = Date()) -> Bool {
        guard activeOperation == nil else { return false }
        activeOperation = operation
        startedAt = date
        isInBackground = false
        warnings = []
        lowBatteryWarned = false
        lastCompletedOperation = nil
        lastFailureReason = nil
        lastFailedOperation = nil
        failureAt = nil
        pendingNotification = nil
        return true
    }

    /// Records that the user left the foreground (background / lock screen).
    @discardableResult
    public mutating func noteLeftForeground(at date: Date = Date()) -> Warning? {
        guard let operation = activeOperation, !isInBackground else { return nil }
        isInBackground = true
        let warning = Warning(kind: .background,
                              message: "\(operation.title)期间 App 进入后台或锁屏：连接可能中断，返回后将显示实际会话状态。\(FlashGuard.honestLimitationCopy)",
                              at: date)
        warnings.append(warning)
        return warning
    }

    /// Call when the app returns to the foreground. Returns the honest session
    /// state, and clears the background flag.
    @discardableResult
    public mutating func noteReturnedToForeground(at date: Date = Date()) -> ResumeStatus {
        isInBackground = false
        if let operation = activeOperation {
            return .stillActive(operation)
        }
        if let reason = lastFailureReason {
            return .failed(lastFailedOperation ?? .firmwareFlash, reason: reason)
        }
        if let completed = lastCompletedOperation {
            _ = date
            return .completed(completed)
        }
        return .idle
    }

    /// Observes battery percentage (0...100). Negative values (unknown) are
    /// ignored. Warns once when dropping below the threshold while guarding.
    @discardableResult
    public mutating func batteryLevelChanged(_ percent: Double, at date: Date = Date()) -> Warning? {
        guard percent >= 0 else { return nil }
        guard let operation = activeOperation else { return nil }
        guard percent < FlashGuard.lowBatteryThresholdPercent else {
            lowBatteryWarned = false
            return nil
        }
        guard !lowBatteryWarned else { return nil }
        lowBatteryWarned = true
        let rounded = Int(percent.rounded())
        let warning = Warning(kind: .lowBattery,
                              message: "\(operation.title)期间设备电量仅 \(rounded)%（低于 20%）：请立即连接电源，避免因断电导致中断或失败。",
                              at: date,
                              batteryPercent: percent)
        warnings.append(warning)
        return warning
    }

    /// Marks the active operation as completed and returns the notification to
    /// deliver (nil when nothing was active).
    @discardableResult
    public mutating func complete(at date: Date = Date()) -> Notification? {
        guard let operation = activeOperation else { return nil }
        activeOperation = nil
        isInBackground = false
        lastCompletedOperation = operation
        lastFailureReason = nil
        lastFailedOperation = nil
        failureAt = nil
        let title: String
        let body: String
        switch operation {
        case .firmwareFlash:
            title = "固件刷写完成"
            body = "刷写指令已全部发送，请等待仪表重启并校验（30–60 秒），期间不要断电。"
        case .themeUpload:
            title = "主题上传完成"
            body = "主题已上传并尝试激活，请在主题页核对当前槽位。"
        }
        _ = date
        let notification = Notification(operation: operation, success: true, title: title, body: body)
        pendingNotification = notification
        return notification
    }

    /// Marks the active operation as failed with the real reason.
    @discardableResult
    public mutating func fail(reason: String, at date: Date = Date()) -> Notification? {
        guard let operation = activeOperation else { return nil }
        activeOperation = nil
        isInBackground = false
        lastCompletedOperation = nil
        lastFailureReason = reason
        lastFailedOperation = operation
        failureAt = date
        let notification = Notification(operation: operation,
                                        success: false,
                                        title: "\(operation.title)失败",
                                        body: reason)
        pendingNotification = notification
        return notification
    }

    @discardableResult
    public mutating func consumeNotification() -> Notification? {
        defer { pendingNotification = nil }
        return pendingNotification
    }

    public mutating func reset() {
        activeOperation = nil
        startedAt = nil
        isInBackground = false
        warnings = []
        lowBatteryWarned = false
        lastCompletedOperation = nil
        lastFailureReason = nil
        lastFailedOperation = nil
        failureAt = nil
        pendingNotification = nil
    }
}
