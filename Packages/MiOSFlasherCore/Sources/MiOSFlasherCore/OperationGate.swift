import Foundation

/// Unified dashboard operation state shared by BLE / Wi-Fi / flash / theme
/// flows so conflicting actions can be rejected consistently.
public enum OperationState: Equatable, Sendable {
    case idle
    case connecting
    case wifi
    case flashing
    case theme
}

/// Small pure state machine guarding operation mutual exclusion and the
/// post-flash cooldown window. UI text stays in the app layer.
public struct OperationGate: Sendable {
    public private(set) var current: OperationState = .idle
    public private(set) var cooldownUntil: Date?

    public init() {}

    public func cooldownRemaining(now: Date = Date()) -> TimeInterval {
        guard let until = cooldownUntil else { return 0 }
        return Swift.max(0, until.timeIntervalSince(now))
    }

    public func inCooldown(now: Date = Date()) -> Bool {
        cooldownRemaining(now: now) > 0
    }

    public func canBegin(_ operation: OperationState, now: Date = Date()) -> Bool {
        guard operation != .idle else { return false }
        guard current == .idle else { return false }
        if operation == .flashing || operation == .theme {
            guard !inCooldown(now: now) else { return false }
        }
        return true
    }

    @discardableResult
    public mutating func begin(_ operation: OperationState, now: Date = Date()) -> Bool {
        guard canBegin(operation, now: now) else { return false }
        current = operation
        return true
    }

    /// Ends `operation` only if it is the one currently active.
    public mutating func end(_ operation: OperationState) {
        if current == operation {
            current = .idle
        }
    }

    /// Starts (or restarts) the post-flash cooldown window.
    public mutating func startCooldown(seconds: TimeInterval, now: Date = Date()) {
        cooldownUntil = now.addingTimeInterval(Swift.max(0, seconds))
    }

    public mutating func clearCooldown() {
        cooldownUntil = nil
    }
}
