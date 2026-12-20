import XCTest
@testable import MiOSFlasherCore

final class LogExportTests: XCTestCase {
    func testLogBufferKeepsStableIDsAcrossTrim() {
        var buffer = LogBuffer(capacity: 3)
        for index in 1...5 { buffer.append("line \(index)") }
        XCTAssertEqual(buffer.entries.map(\.text), ["line 3", "line 4", "line 5"])
        let ids = buffer.entries.map(\.id)
        XCTAssertEqual(ids, [3, 4, 5], "裁剪旧条目后剩余条目的 id 不应变化")
        buffer.append("line 6")
        XCTAssertEqual(buffer.entries.map(\.id), [4, 5, 6])
        XCTAssertEqual(buffer.entries.map(\.text), ["line 4", "line 5", "line 6"])
        buffer.clear()
        XCTAssertTrue(buffer.entries.isEmpty)
        buffer.append("after clear")
        XCTAssertEqual(buffer.entries.first?.id, 7, "id 持续递增，不因清空复用")
    }

    func testExportFormatterRedactsPassword() {
        let entries = [
            LogEntry(id: 1, text: "[12:00:00] [Wi-Fi 信息] SSID: Ninebot-TFT | 密码: SuperSecret99 | IP: 192.168.1.1"),
            LogEntry(id: 2, text: "[12:00:01] 已连接 SuperSecret99 热点"),
            LogEntry(id: 3, text: "[12:00:02] 普通日志"),
        ]
        let exported = LogExportFormatter.format(entries: entries, password: "SuperSecret99")
        XCTAssertFalse(exported.contains("SuperSecret99"), "导出内容不得泄露 Wi-Fi 密码")
        XCTAssertTrue(exported.contains("密码: ****"))
        XCTAssertTrue(exported.contains("已连接 **** 热点"))
        XCTAssertTrue(exported.contains("普通日志"))
        XCTAssertTrue(exported.hasSuffix("\n"))
        let lines = exported.split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
    }

    func testExportFormatterWithoutPasswordIsUnchanged() {
        let lines = ["a", "b"]
        XCTAssertEqual(LogExportFormatter.format(lines: lines, password: nil), "a\nb\n")
        XCTAssertEqual(LogExportFormatter.format(lines: lines, password: ""), "a\nb\n")
        XCTAssertEqual(LogExportFormatter.format(lines: [], password: "x"), "")
        XCTAssertEqual(LogExportFormatter.redact("hello", password: nil), "hello")
    }

    func testSuggestedFileName() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20,
                                                      hour: 9, minute: 8, second: 7))!
        XCTAssertEqual(LogExportFormatter.suggestedFileName(now: date, timeZone: TimeZone(secondsFromGMT: 0)!),
                       "miosflasher-log-20261220-090807.txt")
    }
}
