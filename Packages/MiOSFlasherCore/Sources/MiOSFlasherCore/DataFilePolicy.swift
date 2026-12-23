import Foundation

/// /data 文件管理器的纯策略（build59）：路径守卫、删除保护名单、
/// 条目分类与旧固件降级判定。App 层只负责发 FS_LIST / FS_DELETE
/// 和展示，不在这里做任何网络 IO，便于单测。
///
/// 删除口径（保守优先，删错比删不掉严重）：
/// - 非法路径、/data 与 /data/mios 根目录：禁止；
/// - /data/mios 之外的系统路径：禁止（本管理器只清理 MiOS 自己的目录，
///   系统文件即使带令牌也不从这里删）；
/// - 正在使用的主题槽位文件：禁止，先切回内置/其他主题再说；
/// - 已安装（槽位在用）但非激活的主题文件、槽位残留文件、配置文件、
///   目录：强警告二次确认后可删（目录仅空目录可删，车机端会拒绝非空）；
/// - stage.tmp 等临时残留、普通未知文件：普通二次确认可删。
public enum DataFilePolicy {

    // MARK: - 路径

    /// 规范化后的父目录；/data 的父级为 nil（已是浏览根）。
    public static func parentPath(of raw: String) -> String? {
        guard let path = MthClient.normalizeDataPath(raw), path != "/data" else { return nil }
        let parent = (path as NSString).deletingLastPathComponent
        return MthClient.normalizeDataPath(parent)
    }

    /// 面包屑：/data/mios/sub -> ["/data", "/data/mios", "/data/mios/sub"]。
    public static func breadcrumbs(of raw: String) -> [String] {
        guard let path = MthClient.normalizeDataPath(raw) else { return [] }
        var result = ["/data"]
        var current = "/data"
        for part in path.split(separator: "/").dropFirst() {
            current += "/" + part
            result.append(current)
        }
        return result
    }

    /// 是否允许进入浏览：仅 /data 及其子目录。
    public static func isBrowsable(_ raw: String) -> Bool {
        MthClient.normalizeDataPath(raw) != nil
    }

    // MARK: - 条目分类

    public enum EntryKind: Equatable, Sendable {
        case directory
        case themePackage
        case temporary
        case config
        case slotFile(slot: Int)
        case file

        public var label: String {
            switch self {
            case .directory: return "目录"
            case .themePackage: return "主题包"
            case .temporary: return "临时文件"
            case .config: return "配置文件"
            case .slotFile(let slot): return "槽位 #\(slot) 文件"
            case .file: return "文件"
            }
        }
    }

    public static func classify(name: String, isDirectory: Bool) -> EntryKind {
        if isDirectory {
            if let slot = slotNumber(inFileName: name) { return .slotFile(slot: slot) }
            return .directory
        }
        let lower = name.lowercased()
        if lower == "stage.tmp" || lower.hasSuffix(".tmp") || lower.hasSuffix(".temp") {
            return .temporary
        }
        if let slot = slotNumber(inFileName: name) { return .slotFile(slot: slot) }
        if lower.hasSuffix(".ntm") { return .themePackage }
        if isConfigName(lower) { return .config }
        return .file
    }

    private static func isConfigName(_ lower: String) -> Bool {
        let exts = [".cfg", ".conf", ".ini", ".json", ".dat"]
        if exts.contains(where: { lower.hasSuffix($0) }) { return true }
        let stems = ["config", "settings", "setting", "index", "catalog", "manifest", "meta"]
        let stem = (lower as NSString).deletingPathExtension
        return stems.contains(stem)
    }

    /// 从文件名里提取主题槽位号。兼容 slot_0 / slot0 / slot-0 /
    /// theme_slot_3_a.ntm / slot_7_b 等命名；提取不到返回 nil。
    /// 只认 0..<maxSlots 的编号，避免把普通数字文件名误判成槽位。
    public static func slotNumber(inFileName name: String) -> Int? {
        let lower = name.lowercased()
        guard let range = lower.range(of: "slot") else { return nil }
        var index = range.upperBound
        // 跳过 slot 与编号之间的分隔符。
        while index < lower.endIndex, "_-. ".contains(lower[index]) {
            index = lower.index(after: index)
        }
        var digits = ""
        while index < lower.endIndex, lower[index].isNumber {
            digits.append(lower[index])
            index = lower.index(after: index)
        }
        guard !digits.isEmpty, let slot = Int(digits),
              slot >= 0, slot < MthClient.maxSlots else { return nil }
        return slot
    }

    // MARK: - 删除决策

    public enum DeleteDecision: Equatable, Sendable {
        /// 普通二次确认后可删。
        case allowed
        /// 强警告二次确认后可删，reason 给用户看。
        case strongWarning(reason: String)
        /// 禁止删除，reason 给用户看。
        case forbidden(reason: String)

        public var isForbidden: Bool {
            if case .forbidden = self { return true }
            return false
        }

        public var reason: String? {
            switch self {
            case .allowed: return nil
            case .strongWarning(let reason), .forbidden(let reason): return reason
            }
        }
    }

    /// 删除决策。activeSlot 为当前激活槽位（内置 255 或 nil 表示无外部激活），
    /// usedSlots 为目录里已安装主题占用的槽位集合。
    public static func deleteDecision(path rawPath: String,
                                      isDirectory: Bool,
                                      activeSlot: Int?,
                                      usedSlots: Set<Int>) -> DeleteDecision {
        guard let path = MthClient.normalizeDataPath(rawPath) else {
            return .forbidden(reason: "路径不合法，只允许操作 /data 分区内的文件。")
        }
        if path == "/data" || path == "/data/mios" {
            return .forbidden(reason: "\(path) 是根目录，禁止删除。")
        }
        guard path.hasPrefix("/data/mios/") else {
            return .forbidden(reason: "\(path) 不在 /data/mios 内，属于系统路径，本管理器禁止删除系统文件。")
        }
        let name = (path as NSString).lastPathComponent
        // 槽位文件也可能放在 slot_N 子目录里（如 /data/mios/slot_0/theme.ntm），
        // 任一路径段带槽位号都按槽位文件保护。
        let slotInPath = path.split(separator: "/").compactMap { slotNumber(inFileName: String($0)) }.first
        if let slot = slotInPath {
            if let activeSlot, activeSlot == slot {
                return .forbidden(reason: "这是正在使用的主题槽位 #\(slot) 的文件，禁止直接删除。请先切回内置默认主题或启用其他主题，再从主题槽位列表删除。")
            }
            if usedSlots.contains(slot) {
                return .strongWarning(reason: "这是已安装主题槽位 #\(slot) 的文件。直接删文件会让槽位目录与文件不一致，建议改用主题槽位列表的删除；确定要删请再次确认。")
            }
            return .strongWarning(reason: "这是槽位 #\(slot) 的残留文件（目录里已无对应主题）。删除可释放空间，但不可撤销，请再次确认。")
        }
        if isDirectory {
            return .strongWarning(reason: "删除目录 \(name)：仅空目录可删，非空目录车机会拒绝。此操作不可撤销，请再次确认。")
        }
        switch classify(name: name, isDirectory: false) {
        case .config:
            return .strongWarning(reason: "\(name) 看起来是配置文件，删除可能让主题设置或目录索引失效。此操作不可撤销，请再次确认。")
        case .themePackage:
            return .strongWarning(reason: "\(name) 是主题包文件，删除后不可恢复；若它对应已安装主题，请优先用槽位列表删除。请再次确认。")
        case .temporary, .file, .directory, .slotFile:
            return .allowed
        }
    }

    // MARK: - 旧固件降级

    /// FS_LIST / FS_DELETE 失败是否应降级为「旧固件不支持」。
    /// 车机明确回了状态错误（认识包头但拒绝该操作）才算不支持；
    /// 超时/无响应更可能是没加入热点，不能误报成固件问题。
    public static func isUnsupportedFirmwareError(isStatusError: Bool) -> Bool {
        isStatusError
    }

    public static let unsupportedMessage =
        "当前车机固件不支持 /data 文件管理（FS_LIST/FS_DELETE），升级到支持 /data 容量统计的固件后可用。主题目录与槽位管理不受影响。"
}
