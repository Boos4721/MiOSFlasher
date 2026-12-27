import Foundation
import MiOSFlasherCore

/// 运行日志：记录/脱敏/导出（自 AppModel.swift 纯移动拆分，行为不变）。
@MainActor
extension AppModel {
    // MARK: - Logging

    /// 任何线程都可调用；追加日志始终回到主线程执行。
    nonisolated func log(_ message: String) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.appendLog(message)
            }
        } else {
            Task { @MainActor [weak self] in
                self?.appendLog(message)
            }
        }
    }

    private func appendLog(_ message: String) {
        let safeMessage = redactedLogMessage(message)
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        logBuffer.append("[\(stamp)] \(safeMessage)")
        logs = logBuffer.entries
    }

    private func redactedLogMessage(_ message: String) -> String {
        LogExportFormatter.redact(message, password: wifiInfo?.password)
    }

    func clearLog() {
        logBuffer.clear()
        logs = []
    }

    /// 导出/复制用文本：对每一行再次应用 Wi-Fi 密码脱敏。
    var logLines: [String] { logs.map(\.text) }

    func logExportText() -> String {
        LogExportFormatter.format(entries: logs, password: wifiInfo?.password)
    }

    /// 写入临时 .txt 文件并返回 URL 供分享面板导出。
    func writeLogExportFile() -> URL? {
        let content = logExportText()
        let name = LogExportFormatter.suggestedFileName()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try Data(content.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            log("[ERR] 导出日志失败: \(error.localizedDescription)")
            notice = FriendlyError.message(for: error, context: "导出日志")
            return nil
        }
    }

}
