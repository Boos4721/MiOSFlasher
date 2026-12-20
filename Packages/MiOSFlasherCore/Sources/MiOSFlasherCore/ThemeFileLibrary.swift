import Foundation

/// NTM1 头部 `flags` 字段的纯解码结果。
///
/// 头部没有显式的「程序数量」字段，因此这里只给出原始值与置位 bit 列表，
/// 不推断程序数。README 记录低 9 位 (0x1FF) 为程序/特性标志，其余为扩展位。
public struct NtmFlags: Equatable, Sendable {
    public static let baseMask: UInt32 = 0x1FF
    public let raw: UInt32

    public init(_ raw: UInt32) {
        self.raw = raw
    }

    public var hexLabel: String {
        String(format: "0x%08X", raw)
    }

    public var setBits: [Int] {
        (0..<32).filter { raw & (UInt32(1) << UInt32($0)) != 0 }
    }

    public var extraBits: [Int] {
        setBits.filter { $0 >= 9 }
    }

    public var baseBitsComplete: Bool {
        raw & NtmFlags.baseMask == NtmFlags.baseMask
    }

    public var bitSummary: String {
        let bits = setBits
        guard let first = bits.first else { return "无置位" }
        var ranges: [String] = []
        var start = first
        var previous = first
        for bit in bits.dropFirst() {
            if bit == previous + 1 {
                previous = bit
            } else {
                ranges.append(start == previous ? "\(start)" : "\(start)–\(previous)")
                start = bit
                previous = bit
            }
        }
        ranges.append(start == previous ? "\(start)" : "\(start)–\(previous)")
        return "bit " + ranges.joined(separator: ", ")
    }

    public var meaning: String {
        guard raw != 0 else { return "无标志位置位" }
        var parts: [String] = []
        if baseBitsComplete {
            parts.append("低 9 位 (0x1FF) 程序/特性标志全部置位")
        } else if raw & NtmFlags.baseMask != 0 {
            parts.append("低 9 位 (0x1FF) 部分置位")
        }
        if !extraBits.isEmpty {
            parts.append("扩展位: " + extraBits.map(String.init).joined(separator: ", "))
        }
        return parts.joined(separator: "；")
    }

    public var summary: String {
        "\(hexLabel) · \(bitSummary) · \(meaning)"
    }
}

/// 已通过 `NtmPackage.validate` 的主题包元信息（跨线程传递用，纯值类型）。
public struct ThemePackageInfo: Equatable, Sendable {
    public let title: String
    public let slug: String
    public let size: Int
    public let fullCrc32: UInt32
    public let flags: NtmFlags
    public let canvasWidth: Int
    public let canvasHeight: Int

    public init(title: String,
                slug: String,
                size: Int,
                fullCrc32: UInt32,
                flags: NtmFlags,
                canvasWidth: Int = NtmPackage.canvasWidth,
                canvasHeight: Int = NtmPackage.canvasHeight) {
        self.title = title
        self.slug = slug
        self.size = size
        self.fullCrc32 = fullCrc32
        self.flags = flags
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
    }

    public init(package: NtmPackage,
                canvasWidth: Int = NtmPackage.canvasWidth,
                canvasHeight: Int = NtmPackage.canvasHeight) {
        self.init(title: package.title,
                  slug: package.slug,
                  size: package.totalBytes,
                  fullCrc32: package.fullCrc32,
                  flags: NtmFlags(UInt32(bitPattern: package.flags)),
                  canvasWidth: canvasWidth,
                  canvasHeight: canvasHeight)
    }

    public var crcLabel: String {
        String(format: "0x%08X", fullCrc32)
    }

    public var canvasLabel: String {
        "\(canvasWidth) × \(canvasHeight)"
    }

    public var displayLabel: String {
        "\(title) (\(slug))"
    }
}

/// 主题文件校验状态映射：有效时携带完整元信息，无效时保留 `validate` 抛错文案。
public enum NtmValidation: Equatable, Sendable {
    case valid(ThemePackageInfo)
    case invalid(reason: String)

    public static let oversizeReason: String =
        NinebotError.validation("主题包超过 1024 KB (1 MB) 上限").localizedDescription

    public static func evaluate(_ data: [UInt8]) -> NtmValidation {
        do {
            return .valid(ThemePackageInfo(package: try NtmPackage.validate(data)))
        } catch {
            return .invalid(reason: error.localizedDescription)
        }
    }

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var packageInfo: ThemePackageInfo? {
        if case .valid(let info) = self { return info }
        return nil
    }

    public var failureReason: String? {
        if case .invalid(let reason) = self { return reason }
        return nil
    }

    public var badgeText: String {
        isValid ? "有效" : "无效"
    }

    public func displayTitle(fallbackFileName: String) -> String {
        packageInfo?.title ?? fallbackFileName
    }

    public var slugSubtitle: String? {
        packageInfo?.slug
    }
}

/// Promoted app-layer metadata carried by a file entry.
public struct ThemeFileEntry: Identifiable, Equatable, Sendable {
    public let path: String
    public let fileName: String
    public let size: Int
    public let modifiedAt: Date
    public let validation: NtmValidation

    public init(path: String,
                fileName: String,
                size: Int,
                modifiedAt: Date,
                validation: NtmValidation) {
        self.path = path
        self.fileName = fileName
        self.size = size
        self.modifiedAt = modifiedAt
        self.validation = validation
    }

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }
    public var isValid: Bool { validation.isValid }
    public var packageInfo: ThemePackageInfo? { validation.packageInfo }
    public var displayName: String { validation.displayTitle(fallbackFileName: fileName) }
    public var slugSubtitle: String? { validation.slugSubtitle }
    public var failureReason: String? { validation.failureReason }
    public var statusBadgeText: String { validation.badgeText }
}

public enum ThemeFileSortOrder: String, CaseIterable, Identifiable, Sendable {
    case date
    case name
    case size

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .date: return "导入日期"
        case .name: return "名称"
        case .size: return "大小"
        }
    }

    public var systemImage: String {
        switch self {
        case .date: return "clock"
        case .name: return "textformat.abc"
        case .size: return "internaldrive"
        }
    }
}

public struct ThemeFileSummary: Equatable, Sendable {
    public let count: Int
    public let totalBytes: Int

    public init(count: Int, totalBytes: Int) {
        self.count = count
        self.totalBytes = totalBytes
    }
}

public enum ThemeFileList {
    public static func summary(_ entries: [ThemeFileEntry]) -> ThemeFileSummary {
        ThemeFileSummary(count: entries.count, totalBytes: entries.reduce(0) { $0 + $1.size })
    }

    /// 搜索过滤：匹配显示名（title 或文件名）、文件名与 slug，大小写不敏感。
    public static func filter(_ entries: [ThemeFileEntry], query: String) -> [ThemeFileEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { entry in
            entry.displayName.lowercased().contains(trimmed)
                || entry.fileName.lowercased().contains(trimmed)
                || (entry.slugSubtitle?.lowercased().contains(trimmed) ?? false)
        }
    }

    /// 排序：日期新→旧（默认）、名称 A→Z、大小 大→小；同值用文件名/路径保证稳定。
    public static func sort(_ entries: [ThemeFileEntry], by order: ThemeFileSortOrder) -> [ThemeFileEntry] {
        switch order {
        case .date:
            return entries.sorted { lhs, rhs in
                if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt }
                return nameLess(lhs, rhs)
            }
        case .name:
            return entries.sorted { lhs, rhs in
                if lhs.displayName.lowercased() != rhs.displayName.lowercased() {
                    return lhs.displayName.lowercased() < rhs.displayName.lowercased()
                }
                return nameLess(lhs, rhs)
            }
        case .size:
            return entries.sorted { lhs, rhs in
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                return nameLess(lhs, rhs)
            }
        }
    }

    private static func nameLess(_ lhs: ThemeFileEntry, _ rhs: ThemeFileEntry) -> Bool {
        let lhsName = lhs.fileName.lowercased()
        let rhsName = rhs.fileName.lowercased()
        if lhsName != rhsName { return lhsName < rhsName }
        return lhs.path < rhs.path
    }
}

public enum ThemeRenameValidation: Equatable, Sendable {
    case valid(String)
    case empty
    case missingExtension
    case illegalCharacters
    case unchanged
    case duplicate

    public var validName: String? {
        if case .valid(let name) = self { return name }
        return nil
    }

    public var errorMessage: String? {
        switch self {
        case .valid: return nil
        case .empty: return "文件名不能为空"
        case .missingExtension: return "文件名必须以 .ntm 结尾"
        case .illegalCharacters: return "文件名不能包含 / \\ : * ? \" < > | 或控制字符"
        case .unchanged: return "新名称与当前文件名相同"
        case .duplicate: return "已存在同名主题文件，请换一个名称"
        }
    }
}

public enum ThemeFileNaming {
    public static let fileExtension = "ntm"

    private static let illegalCharacters =
        CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)

    public static func timestampSuffix(for date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d%02d%02d-%02d%02d",
                      parts.year ?? 0,
                      parts.month ?? 0,
                      parts.day ?? 0,
                      parts.hour ?? 0,
                      parts.minute ?? 0)
    }

    /// 导入落盘重名策略：保留两份，新文件追加 `-yyyyMMdd-HHmm` 后缀；
    /// 同一分钟仍冲突时继续追加 `-2`、`-3`。
    public static func uniqueImportFileName(original: String,
                                            existing: Set<String>,
                                            date: Date = Date(),
                                            timeZone: TimeZone = .current) -> String {
        let safeName = (original as NSString).lastPathComponent
        let normalizedExisting = Set(existing.map { $0.lowercased() })
        guard normalizedExisting.contains(safeName.lowercased()) else { return safeName }
        let ns = safeName as NSString
        let ext = ns.pathExtension.isEmpty ? fileExtension : ns.pathExtension
        let base = ns.deletingPathExtension
        let stamp = timestampSuffix(for: date, timeZone: timeZone)
        var candidate = "\(base)-\(stamp).\(ext)"
        var counter = 2
        while normalizedExisting.contains(candidate.lowercased()) {
            candidate = "\(base)-\(stamp)-\(counter).\(ext)"
            counter += 1
        }
        return candidate
    }

    public static func validateRename(_ raw: String,
                                      currentFileName: String,
                                      existing: Set<String>) -> ThemeRenameValidation {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        if trimmed.rangeOfCharacter(from: illegalCharacters) != nil { return .illegalCharacters }
        guard trimmed.lowercased().hasSuffix(".\(fileExtension)") else { return .missingExtension }
        let base = String(trimmed.dropLast(fileExtension.count + 1))
        guard !base.trimmingCharacters(in: .whitespaces).isEmpty else { return .empty }
        if trimmed == currentFileName { return .unchanged }
        let others = existing
            .filter { $0 != currentFileName }
            .map { $0.lowercased() }
        if others.contains(trimmed.lowercased()) { return .duplicate }
        return .valid(trimmed)
    }
}
