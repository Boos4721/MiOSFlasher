import Foundation
import MiOSFlasherCore

/// /data 文件管理器（build59）：FS_LIST 分页浏览 + FS_DELETE 删除，
/// 复用现有主题 RPC 通道（UDP 优先、TCP 兜底）与 operation 互斥锁。
/// 路径守卫与删除保护名单在 Core `DataFilePolicy` 纯函数里；
/// 删除一律不带系统令牌（allowSystemDanger=false），系统路径在
/// 策略层已禁止，车机端再兜底拒绝。

private struct DataFileListOutcome: Sendable {
    let entries: [MthClient.FsEntry]?
    let stat: MthClient.FsStat?
    let error: String?
    let unsupported: Bool
}

private struct DataFileDeleteOutcome: Sendable {
    let freedBytes: Int?
    let error: String?
    let unsupported: Bool
}

@MainActor
extension AppModel {

    func openDataFileManager() {
        showDataFileManager = true
        dataFileNotice = nil
        loadDataFiles(path: dataFilePath)
    }

    /// 浏览/刷新某目录。path 会经 normalizeDataPath 守卫，非法直接报错不发请求。
    func loadDataFiles(path rawPath: String) {
        guard let path = MthClient.normalizeDataPath(rawPath) else {
            dataFileError = "路径不合法，只允许浏览 /data 分区内的目录。"
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else {
            dataFilePath = path
            dataFileEntries = []
            dataFileError = "还没有车机 IP。请先在「刷机」页蓝牙连接、读取 Wi-Fi 参数并加入车机热点，再回来浏览。"
            return
        }
        guard !dataFileLoading else { return }
        guard beginOperation(.theme) else {
            // 忙碌时旧条目不可继续操作（build61）。
            dataFileEntries = []
            dataFileHost = nil
            dataFileError = rejectOperation(.theme, action: "浏览 /data 文件")
            return
        }
        dataFileLoading = true
        dataFileError = nil
        themeBusy = true
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> DataFileListOutcome in
                do {
                    let client = try self.makeThemeClient(host: host)
                    defer { client.close() }
                    let entries = try client.fsList(path: path)
                    // 顺带刷新容量卡；旧固件失败不拖垮目录浏览。
                    let stat = try? client.fsStat()
                    return DataFileListOutcome(entries: entries, stat: stat,
                                               error: nil, unsupported: false)
                } catch {
                    let isStatus = error is MthStatusError
                    return DataFileListOutcome(
                        entries: nil, stat: nil,
                        error: error.localizedDescription,
                        unsupported: DataFilePolicy.isUnsupportedFirmwareError(isStatusError: isStatus))
                }
            }.value
            self.dataFileLoading = false
            self.themeBusy = false
            self.endOperation(.theme)
            // 期间换车/改 IP：旧车目录不写回（build61）。
            guard self.tftIP.trimmingCharacters(in: .whitespaces) == host else {
                self.dataFileEntries = []
                self.dataFileHost = nil
                return
            }
            if let entries = outcome.entries {
                self.dataFilePath = path
                self.dataFileEntries = entries
                self.dataFileHost = host
                self.dataFileUnsupported = false
                if let stat = outcome.stat {
                    self.dataStat = stat
                    self.dataStatUnsupported = false
                }
                self.log("[文件] \(path) 共 \(entries.count) 项")
            } else if outcome.unsupported {
                self.dataFilePath = path
                self.dataFileEntries = []
                self.dataFileUnsupported = true
                self.dataStatUnsupported = true
                self.dataFileError = DataFilePolicy.unsupportedMessage
                self.log("[文件] 旧固件不支持 FS_LIST：\(outcome.error ?? "")")
            } else {
                self.dataFileEntries = []
                self.dataFileHost = nil
                self.dataFileError = "读取 \(path) 失败：\(outcome.error ?? "未知错误")。请确认已加入车机热点后刷新。"
                self.log("[ERR] 读取 \(path) 失败：\(outcome.error ?? "")")
            }
        }
    }

    func refreshDataFiles() {
        loadDataFiles(path: dataFilePath)
    }

    func openDataDirectory(_ entry: MthClient.FsEntry) {
        guard entry.isDirectory else { return }
        loadDataFiles(path: entry.path)
    }

    func goUpDataDirectory() {
        guard let parent = DataFilePolicy.parentPath(of: dataFilePath) else { return }
        loadDataFiles(path: parent)
    }

    /// 当前目录条目的删除决策（激活槽位/已安装槽位来自主题目录）。
    func dataFileDeleteDecision(_ entry: MthClient.FsEntry) -> DataFilePolicy.DeleteDecision {
        let usedSlots = Set(catalog?.slots.filter { $0.used }.map { $0.slot } ?? [])
        return DataFilePolicy.deleteDecision(path: entry.path,
                                             isDirectory: entry.isDirectory,
                                             activeSlot: catalog?.activeSlot,
                                             usedSlots: usedSlots)
    }

    /// 删除文件/空目录。调用前界面已按决策做二次确认；这里再查一遍
    /// 保护名单，禁止项直接拒绝不发请求（防界面状态过期）。
    func deleteDataFile(_ entry: MthClient.FsEntry) {
        let decision = dataFileDeleteDecision(entry)
        if case .forbidden(let reason) = decision {
            dataFileError = reason
            log("[文件] 拒绝删除 \(entry.path)：\(reason)")
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else {
            dataFileError = "还没有车机 IP，无法删除。请先加入车机热点。"
            return
        }
        // 条目必须来自当前车机当前目录（build61），旧车条目不删新车文件。
        guard dataFileHost == host,
              dataFileEntries.contains(where: { $0.path == entry.path }) else {
            dataFileError = "目录已过期，请刷新后再删除。"
            dataFileEntries = []
            dataFileHost = nil
            return
        }
        guard !dataFileLoading else { return }
        guard beginOperation(.theme) else {
            dataFileError = rejectOperation(.theme, action: "删除 /data 文件")
            return
        }
        dataFileLoading = true
        dataFileError = nil
        dataFileNotice = nil
        themeBusy = true
        let path = entry.path
        let directory = dataFilePath
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> DataFileDeleteOutcome in
                do {
                    let client = try self.makeThemeClient(host: host)
                    defer { client.close() }
                    let freed = try client.fsDelete(path: path, allowSystemDanger: false)
                    return DataFileDeleteOutcome(freedBytes: freed, error: nil, unsupported: false)
                } catch {
                    let isStatus = error is MthStatusError
                    return DataFileDeleteOutcome(
                        freedBytes: nil,
                        error: error.localizedDescription,
                        unsupported: DataFilePolicy.isUnsupportedFirmwareError(isStatusError: isStatus))
                }
            }.value
            self.dataFileLoading = false
            self.themeBusy = false
            self.endOperation(.theme)
            if let freed = outcome.freedBytes {
                self.dataFileNotice = freed > 0
                    ? "已删除 \(entry.name)，释放 \(FileSizeText.format(freed))。"
                    : "已删除 \(entry.name)。"
                self.log("[文件] 已删除 \(path)，释放 \(freed) B")
                self.loadDataFiles(path: directory)
            } else if outcome.unsupported {
                self.dataFileUnsupported = true
                self.dataFileError = DataFilePolicy.unsupportedMessage
                self.log("[文件] 旧固件不支持 FS_DELETE：\(outcome.error ?? "")")
            } else {
                self.dataFileError = "删除 \(entry.name) 失败：\(outcome.error ?? "未知错误")"
                self.log("[ERR] 删除 \(path) 失败：\(outcome.error ?? "")")
            }
        }
    }
}
