import Foundation

/// Stable-identity log entry: `id` never changes when older entries are trimmed.
public struct LogEntry: Identifiable, Equatable, Sendable {
    public let id: Int
    public let text: String

    public init(id: Int, text: String) {
        self.id = id
        self.text = text
    }
}

/// Bounded append-only log buffer keeping stable ids across trims.
public struct LogBuffer: Equatable, Sendable {
    public private(set) var entries: [LogEntry] = []
    public private(set) var nextID: Int
    public let capacity: Int

    public init(capacity: Int = 600, nextID: Int = 1) {
        self.capacity = Swift.max(1, capacity)
        self.nextID = nextID
    }

    public mutating func append(_ text: String) {
        entries.append(LogEntry(id: nextID, text: text))
        nextID += 1
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    public mutating func clear() {
        entries.removeAll()
    }

    public var lines: [String] { entries.map(\.text) }
}

/// 日志导出纯格式化器：对导出/复制的每一行再次应用 Wi-Fi 密码脱敏。
public enum LogExportFormatter {
    public static let redaction = "****"

    public static func redact(_ text: String, password: String?) -> String {
        guard let password = password, !password.isEmpty else { return text }
        return text.replacingOccurrences(of: password, with: redaction)
    }

    public static func format(entries: [LogEntry], password: String?) -> String {
        join(entries.map { redact($0.text, password: password) })
    }

    public static func format(lines: [String], password: String?) -> String {
        join(lines.map { redact($0, password: password) })
    }

    private static func join(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func suggestedFileName(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        return String(format: "miosflasher-log-%04d%02d%02d-%02d%02d%02d.txt",
                      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }
}
