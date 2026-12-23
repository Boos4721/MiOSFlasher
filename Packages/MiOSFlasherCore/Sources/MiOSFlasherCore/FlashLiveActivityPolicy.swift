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

    /// Short human stage for the island (build58). Raw in-app stage text is
    /// a technical log line ("BEGIN 握手成功 (batchAck=128, resume=-1, 共
    /// 32541 包)，开始...") that truncates badly in the expanded island, so
    /// known phases map to a few characters and anything else is sanitized:
    /// prefixes, parentheticals and "|" tails stripped, length capped.
    public static func displayStage(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        for prefix in ["状态: ", "状态：", "主题传输状态: ", "主题传输状态：", "一键刷机: ", "一键刷机："] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
                break
            }
        }
        let mapped: [(String, String)] = [
            ("等待仪表写入", "等待仪表写入重启"),
            ("BEGIN", "高速传输中"),
            ("握手成功", "高速传输中"),
            ("高速传输", "高速传输中"),
            ("正在连接车机", "连接车机中"),
            ("连接车辆", "连接车机中"),
            ("解析并校验", "校验固件包"),
            ("正在校验", "校验固件包"),
            ("包信息", "固件包已就绪"),
            ("查询 /data", "查询主题目录"),
            ("目录刷新完成", "目录已刷新"),
            ("已清理", "清理完成"),
            ("清理", "清理残留中"),
            ("准备主题包", "准备主题包"),
            ("COMMIT", "提交中"),
            ("提交", "提交中"),
            ("待命", "准备中"),
            ("渲染演示视频", "渲染中"),
            ("加载主题", "加载主题中"),
            ("编码视频", "编码中"),
        ]
        for (needle, label) in mapped where text.contains(needle) {
            return label
        }
        return sanitize(text, limit: 16)
    }

    /// Short detail line for the island (build58): keep only transfer rate
    /// and remaining time ("30 KB/s · 剩余约 2分10秒"). The raw stats line
    /// repeats the percent and packet counts the island already shows and
    /// overflowed the expanded region. Non-stats detail (finish label /
    /// failure reason) is sanitized and capped instead.
    public static func displayDetail(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return "" }
        if text.contains("速率") {
            var parts: [String] = []
            if let speed = numberAfter("速率:", in: text) ?? numberAfter("速率：", in: text),
               speed > 0 {
                parts.append("\(Int(speed.rounded())) KB/s")
            }
            if let remaining = numberAfter("剩余:", in: text) ?? numberAfter("剩余：", in: text),
               remaining > 0 {
                parts.append("剩余约 \(durationText(remaining))")
            }
            if text.contains("重传中") { parts.append("重传中") }
            return parts.joined(separator: " · ")
        }
        return sanitize(text, limit: 24)
    }

    static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.up))
        if total < 60 { return "\(total)秒" }
        let minutes = total / 60
        let rest = total % 60
        return rest == 0 ? "\(minutes)分" : "\(minutes)分\(rest)秒"
    }

    private static func numberAfter(_ marker: String, in text: String) -> Double? {
        guard let range = text.range(of: marker) else { return nil }
        let tail = text[range.upperBound...].drop(while: { $0 == " " })
        var digits = ""
        for ch in tail {
            if ch.isNumber || ch == "." { digits.append(ch) } else { break }
        }
        return Double(digits)
    }

    private static func sanitize(_ raw: String, limit: Int) -> String {
        var text = raw
        // Drop parentheticals, full- or half-width, wherever they appear.
        for (open, close) in [("(", ")"), ("（", "）")] {
            while let start = text.range(of: open),
                  let end = text.range(of: close, range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        if let pipe = text.firstIndex(of: "|") {
            text = String(text[..<pipe])
        }
        text = text.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix(".") || text.hasSuffix("。") || text.hasSuffix("…") {
            text.removeLast()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return "进行中" }
        if text.count > limit {
            text = String(text.prefix(limit)) + "…"
        }
        return text
    }
}
