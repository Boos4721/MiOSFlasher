import Foundation

/// Pure policy for the flash / theme-upload Live Activity (Dynamic Island +
/// Lock Screen, build54). The app layer owns ActivityKit; this type only
/// decides what state to publish and when an update is worth sending, so the
/// throttling and clamping rules are unit-testable without a device.
public enum FlashLiveActivityPolicy {

    /// Snapshot published to the Live Activity.
    public struct Snapshot: Equatable, Sendable {
        public var title: String
        public var stage: String
        /// 0...1, clamped. Negative input (unknown) becomes 0.
        public var progress: Double
        public var detail: String
        public var finished: Bool
        public var failed: Bool

        public init(title: String, stage: String, progress: Double,
                    detail: String, finished: Bool = false, failed: Bool = false) {
            self.title = title
            self.stage = stage
            self.progress = FlashLiveActivityPolicy.clampProgress(progress)
            self.detail = detail
            self.finished = finished
            self.failed = failed
        }

        public var percentText: String {
            "\(Int((progress * 100).rounded()))%"
        }
    }

    public static func clampProgress(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    /// Minimum seconds between two published updates. ActivityKit budgets
    /// frequent updates; 1s keeps the island smooth without burning budget.
    public static let minUpdateInterval: TimeInterval = 1.0
    /// A progress jump at least this large is published even inside the
    /// throttle window so the island never lags visibly behind.
    public static let progressJumpThreshold: Double = 0.05

    /// Decide whether `next` should be published given the last published
    /// snapshot and when it was sent. Terminal states (finished / failed)
    /// and stage changes always publish immediately.
    public static func shouldPublish(next: Snapshot,
                                     last: Snapshot?,
                                     lastSentAt: Date?,
                                     now: Date) -> Bool {
        guard let last, let lastSentAt else { return true }
        if next.finished || next.failed { return true }
        if next.stage != last.stage || next.title != last.title { return true }
        if abs(next.progress - last.progress) >= progressJumpThreshold { return true }
        return now.timeIntervalSince(lastSentAt) >= minUpdateInterval
    }

    /// Strip the in-app prefixes ("状态: ", "主题传输状态: ") so the island
    /// shows the bare stage text.
    public static func displayStage(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        for prefix in ["状态: ", "状态：", "主题传输状态: ", "主题传输状态：", "一键刷机: ", "一键刷机："] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
                break
            }
        }
        return text.isEmpty ? "进行中" : text
    }
}
