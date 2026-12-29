import Foundation

/// 刷机「不保留主题数据」（build81）：只删 /data/mios 根目录下的 .ntm 文件。
///
/// 时机在 App 层定为刷前最后一步（固件校验与全部确认通过、OTA 传输开始前）：
/// 此时热点已加入、16869 通道已验证，删除结果可逐个核对，失败可中止刷机；
/// 刷后删除要等仪表重启并重新加入热点（不可靠），且旧主题会先被新固件加载。
/// 本文件只含纯策略与可注入通道的执行器，协议复用文件管理器的
/// FS_LIST(49)/FS_DELETE(50)（见 MthClient.fsList/fsDelete）。
public enum ThemeDataWipePolicy {

    public static let directory = "/data/mios"

    /// 强警告文案：确认面板、手动刷机卡与体检合并确认共用同一口径，不重复弹窗。
    public static let strongWarning =
        "强警告：已勾选「不保留主题数据」。刷写开始前将删除车机 /data/mios 下全部 .ntm 主题文件（只删 .ntm，不删其他文件/目录），主题全部删除后不可恢复，需重新上传；删除在刷写前执行，即使随后刷写失败，主题也不会恢复。任一主题没删掉都会中止刷机并逐个报出，不会假报成功。"

    /// 路径守卫：只允许 /data/mios/<文件名>.ntm 单段路径。
    /// 子目录、.. 穿越、/data/mios 之外、非 .ntm、目录一律拒绝。
    public static func isDeletableThemePath(_ rawPath: String, isDirectory: Bool) -> Bool {
        guard !isDirectory else { return false }
        let prefix = directory + "/"
        guard rawPath.hasPrefix(prefix) else { return false }
        let name = String(rawPath.dropFirst(prefix.count))
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\") else { return false }
        guard name != ".", name != ".." else { return false }
        let lower = name.lowercased()
        guard lower.hasSuffix(".ntm") else { return false }
        let stem = String(lower.dropLast(4))
        guard !stem.isEmpty, stem != ".", stem != ".." else { return false }
        return true
    }

    /// 从目录清单挑出删除目标：只认路径守卫通过的条目，去重并按路径排序。
    /// 条目路径与名称不一致（伪造/穿越）时以路径为准且仍须过守卫。
    public static func targets(from entries: [MthClient.FsEntry]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in entries where isDeletableThemePath(entry.path, isDirectory: entry.isDirectory) {
            if seen.insert(entry.path).inserted { result.append(entry.path) }
        }
        return result.sorted()
    }

    /// 体检合并确认：跨版本等警告与「不保留主题数据」共用同一个勾选确认，
    /// 任一成立都必须显式确认；主题启用等非刷机场景不因该勾选增加确认。
    public static func acknowledgementRequired(reportRequiresExplicitConfirmation: Bool,
                                               discardThemeData: Bool,
                                               isFirmwareFlash: Bool) -> Bool {
        reportRequiresExplicitConfirmation || (discardThemeData && isFirmwareFlash)
    }
}

/// 一次主题数据删除的核对结果。remaining 非空或 unverified 时绝不算成功。
public struct ThemeDataWipeOutcome: Equatable, Sendable {
    /// 初始清单里符合删除范围的 .ntm 数。
    public let targetCount: Int
    /// 已确认删除（删除应答成功且复查清单已不在，或断连后复查已不在）的路径。
    public let deleted: [String]
    /// 复查清单里仍在的 .ntm 路径（逐个报出）。
    public let remaining: [String]
    /// 复查清单失败、无法确认删净（remaining 只是未确认名单时为 true）。
    public let unverified: Bool
    /// 执行中重连次数。
    public let reconnects: Int
    /// 首个/关键失败原因（给用户看的原文）。
    public let failureReason: String?

    public init(targetCount: Int, deleted: [String], remaining: [String],
                unverified: Bool, reconnects: Int, failureReason: String?) {
        self.targetCount = targetCount
        self.deleted = deleted
        self.remaining = remaining
        self.unverified = unverified
        self.reconnects = reconnects
        self.failureReason = failureReason
    }

    public var succeeded: Bool { !unverified && remaining.isEmpty }

    /// 给界面/日志的一行结论，失败时逐个列出没删掉的文件名。
    public var summary: String {
        if succeeded {
            return targetCount == 0
                ? "不保留主题数据：/data/mios 下没有 .ntm，无需删除"
                : "不保留主题数据：已删除并复查确认 \(deleted.count) 个 .ntm（/data/mios 已无 .ntm）"
        }
        let names = remaining.map { ($0 as NSString).lastPathComponent }.joined(separator: "、")
        let reason = failureReason.map { "（\($0)）" } ?? ""
        if unverified {
            return names.isEmpty
                ? "不保留主题数据未完成：无法复查确认 /data/mios 主题数据是否删净\(reason)，已中止刷机"
                : "不保留主题数据未完成：无法复查确认以下主题是否删掉：\(names)\(reason)，已中止刷机"
        }
        return "不保留主题数据未完成：以下 \(remaining.count) 个主题没删掉：\(names)\(reason)，已中止刷机"
    }
}

/// 删除执行器：通道由 App 层注入（FS_LIST/FS_DELETE + 断连重开通道）。
/// 每个文件删除后以复查清单为准核对；断连时重连复查，文件已不在才算删掉。
public enum ThemeDataWipeRunner {

    static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    public static func run(list: () throws -> [MthClient.FsEntry],
                           delete: (String) throws -> Int,
                           reconnect: () throws -> Void,
                           maxReconnects: Int = 3,
                           log: (String) -> Void = { _ in }) -> ThemeDataWipeOutcome {
        var reconnects = 0
        var failureReason: String?

        // 带重连的清单读取：断连恢复后重新列目录，以车机实际状态为准。
        func listWithRecovery() -> [MthClient.FsEntry]? {
            while true {
                do {
                    return try list()
                } catch {
                    failureReason = failureReason ?? Self.describe(error)
                    guard reconnects < maxReconnects else { return nil }
                    reconnects += 1
                    log("[主题数据] 读取 /data/mios 清单失败，正在重连核对（第 \(reconnects)/\(maxReconnects) 次）：\(Self.describe(error))")
                    do { try reconnect() } catch {
                        failureReason = Self.describe(error)
                    }
                }
            }
        }

        guard let initial = listWithRecovery() else {
            return ThemeDataWipeOutcome(targetCount: 0, deleted: [], remaining: [],
                                        unverified: true, reconnects: reconnects,
                                        failureReason: failureReason ?? "无法读取 /data/mios 清单")
        }
        let targets = ThemeDataWipePolicy.targets(from: initial)
        if targets.isEmpty {
            log("[主题数据] /data/mios 下没有 .ntm，无需删除（其他文件/目录不动）")
            return ThemeDataWipeOutcome(targetCount: 0, deleted: [], remaining: [],
                                        unverified: false, reconnects: reconnects,
                                        failureReason: nil)
        }
        log("[主题数据] 将删除 /data/mios 下 \(targets.count) 个 .ntm：\(targets.map { ($0 as NSString).lastPathComponent }.joined(separator: "、"))")

        var confirmedDeleted = Set<String>()
        for (index, path) in targets.enumerated() {
            // 路径在发出删除前再过一次守卫，清单被污染也删不到范围外。
            guard ThemeDataWipePolicy.isDeletableThemePath(path, isDirectory: false) else {
                failureReason = "路径守卫拒绝 \(path)"
                log("[主题数据] 拒绝删除（路径不在 /data/mios/*.ntm 范围）：\(path)")
                continue
            }
            do {
                let freed = try delete(path)
                log("[主题数据] 已删除 (\(index + 1)/\(targets.count)) \(path)，释放 \(freed) B，待复查确认")
            } catch {
                failureReason = Self.describe(error)
                log("[主题数据] 删除 \(path) 未收到成功应答：\(Self.describe(error))，将重连复查是否已删")
                if reconnects < maxReconnects {
                    reconnects += 1
                    do { try reconnect() } catch { failureReason = Self.describe(error) }
                }
                // 复查：断连可能发生在车机已删之后；清单里不在才算删掉，在则留待终局复查报出。
                if let entries = listWithRecovery() {
                    let stillThere = Set(ThemeDataWipePolicy.targets(from: entries))
                    if !stillThere.contains(path) {
                        confirmedDeleted.insert(path)
                        log("[主题数据] 复查确认 \(path) 已删除（删除应答丢失但文件已不在）")
                    }
                }
            }
        }

        // 终局复查：以车机清单为准，逐个核对目标是否还在；新出现的 .ntm 也报 remaining。
        guard let finalEntries = listWithRecovery() else {
            let unconfirmed = targets.filter { !confirmedDeleted.contains($0) }
            log("[主题数据] 终局复查清单失败，无法确认删净：\(unconfirmed.joined(separator: "、"))")
            return ThemeDataWipeOutcome(targetCount: targets.count,
                                        deleted: targets.filter { confirmedDeleted.contains($0) },
                                        remaining: unconfirmed.isEmpty ? targets : unconfirmed,
                                        unverified: true, reconnects: reconnects,
                                        failureReason: failureReason ?? "复查清单失败")
        }
        // FS_LIST 分页上限 64 页 x 4 = 256 项：清单满额可能被截断，
        // 看不见的 .ntm 不能假报删净，按未确认中止。
        if finalEntries.count >= 256 {
            let remainingVisible = ThemeDataWipePolicy.targets(from: finalEntries)
            log("[主题数据] /data/mios 清单达 256 项上限，可能截断，无法确认删净")
            return ThemeDataWipeOutcome(targetCount: targets.count,
                                        deleted: targets.filter { !remainingVisible.contains($0) },
                                        remaining: remainingVisible,
                                        unverified: true, reconnects: reconnects,
                                        failureReason: "/data/mios 文件过多（清单达 256 项上限），无法确认全部主题已删，请先用文件管理器清理后重试")
        }
        let remaining = ThemeDataWipePolicy.targets(from: finalEntries)
        let deleted = targets.filter { !remaining.contains($0) }
        for path in deleted where !confirmedDeleted.contains(path) {
            log("[主题数据] 复查确认已删除 \(path)")
        }
        if remaining.isEmpty {
            log("[主题数据] 复查通过：/data/mios 已无 .ntm（共删除 \(deleted.count) 个，其他文件/目录未动）")
        } else {
            log("[主题数据] 复查未删净，仍在：\(remaining.joined(separator: "、"))")
        }
        return ThemeDataWipeOutcome(targetCount: targets.count,
                                    deleted: deleted,
                                    remaining: remaining,
                                    unverified: false,
                                    reconnects: reconnects,
                                    failureReason: remaining.isEmpty ? nil : failureReason)
    }
}
