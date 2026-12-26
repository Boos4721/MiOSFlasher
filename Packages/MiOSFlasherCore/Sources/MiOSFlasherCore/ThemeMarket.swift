import Foundation

/// 主题市场：索引条目（`themes/index.json` 的一条）。
///
/// 安全边界与分享链一致：下载后必须通过体积上限、NTM1、SHA-256、
/// CRC32 与 NTM 包结构校验，才允许预览/导入；永不自动启用或刷写。
/// 条目来源：仓库 `themes/`（PR 上架）或社区投稿（Worker）。
/// 两类条目合并展示；仓库条目的 7 镜像竞速与旧分享节点全部保留，
/// 社区条目带「社区投稿」角标，下载走主链 + 备用链竞速。
public enum ThemeMarketEntrySource: String, Equatable, Sendable {
    case repository
    case community

    public var badgeText: String? {
        switch self {
        case .repository: return nil
        case .community: return "社区投稿"
        }
    }
}

public struct ThemeMarketEntry: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let author: String
    public let description: String
    public let version: String
    public let size: Int
    public let sha256: String
    public let crc32: String
    public let previewPath: String
    public let downloadPath: String
    public let firmware: String
    public let license: String
    public let source: ThemeMarketEntrySource
    /// 社区条目的绝对下载/预览链（仓库条目为 nil，走相对路径 + 镜像）。
    public let absoluteDownloadURL: URL?
    public let absolutePreviewURL: URL?
    /// 备用下载/预览链（旧分享节点、镜像等）：与主链一起竞速，
    /// 任一链校验通过即用，合并列表时不得丢弃。
    public let alternateDownloadURLs: [URL]
    public let alternatePreviewURLs: [URL]

    public init(id: String, name: String, author: String, description: String,
                version: String, size: Int, sha256: String, crc32: String,
                previewPath: String, downloadPath: String,
                firmware: String, license: String,
                source: ThemeMarketEntrySource = .repository,
                absoluteDownloadURL: URL? = nil,
                absolutePreviewURL: URL? = nil,
                alternateDownloadURLs: [URL] = [],
                alternatePreviewURLs: [URL] = []) {
        self.id = id
        self.name = name
        self.author = author
        self.description = description
        self.version = version
        self.size = size
        self.sha256 = sha256.lowercased()
        self.crc32 = crc32.lowercased()
        self.previewPath = previewPath
        self.downloadPath = downloadPath
        self.firmware = firmware
        self.license = license
        self.source = source
        self.absoluteDownloadURL = absoluteDownloadURL
        self.absolutePreviewURL = absolutePreviewURL
        self.alternateDownloadURLs = alternateDownloadURLs
        self.alternatePreviewURLs = alternatePreviewURLs
    }

    /// 合并备用链后的副本（去重、保序）：同 id 条目在仓库与社区
    /// 两边都出现时，保留仓库条目并把社区链并为备用，不丢节点。
    public func mergingAlternates(download: [URL], preview: [URL]) -> ThemeMarketEntry {
        func merged(_ existing: [URL], _ extra: [URL], primary: URL) -> [URL] {
            var seen: Set<String> = [primary.absoluteString]
            var result: [URL] = []
            for url in existing + extra where seen.insert(url.absoluteString).inserted {
                result.append(url)
            }
            return result
        }
        return ThemeMarketEntry(
            id: id, name: name, author: author, description: description,
            version: version, size: size, sha256: sha256, crc32: crc32,
            previewPath: previewPath, downloadPath: downloadPath,
            firmware: firmware, license: license, source: source,
            absoluteDownloadURL: absoluteDownloadURL,
            absolutePreviewURL: absolutePreviewURL,
            alternateDownloadURLs: merged(alternateDownloadURLs, download, primary: downloadURL),
            alternatePreviewURLs: merged(alternatePreviewURLs, preview, primary: previewURL))
    }

    public var sizeLabel: String {
        if size < 1024 { return "\(size) B" }
        let kb = Double(size) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.2f MB", kb / 1024.0)
    }

    /// 主题包文件名（download 路径末段）。
    public var fileName: String {
        downloadPath.split(separator: "/").last.map(String.init) ?? "\(id).ntm"
    }

    public var downloadURL: URL {
        absoluteDownloadURL ?? ThemeMarketEndpoint.fileURL(path: downloadPath)
    }
    public var previewURL: URL {
        absolutePreviewURL ?? ThemeMarketEndpoint.fileURL(path: previewPath)
    }

    /// 下载候选链（build47 多镜像竞速，build60 社区条目主链+备用链）：
    /// 仓库条目保持原 7 节点（jsDelivr×3 / gh-proxy.org / gh-proxy.com /
    /// raw / ghproxy.net）不变，合并进来的备用链追加在后一起竞速；
    /// 社区条目为 Worker 主链 + 索引里给的备用链（旧分享节点等）。
    public var downloadCandidates: [URL] {
        let primary = source == .community
            ? [downloadURL]
            : ThemeMarketMirror.candidates(path: downloadPath)
        var seen = Set<String>()
        return (primary + alternateDownloadURLs).filter {
            seen.insert($0.absoluteString).inserted
        }
    }

    public var previewCandidates: [URL] {
        let primary = source == .community
            ? [previewURL]
            : ThemeMarketMirror.candidates(path: previewPath)
        var seen = Set<String>()
        return (primary + alternatePreviewURLs).filter {
            seen.insert($0.absoluteString).inserted
        }
    }
}

public struct ThemeMarketIndex: Equatable, Sendable {
    public let version: Int
    public let updatedAt: String?
    public let themes: [ThemeMarketEntry]

    public init(version: Int, updatedAt: String?, themes: [ThemeMarketEntry]) {
        self.version = version
        self.updatedAt = updatedAt
        self.themes = themes
    }
}

public enum ThemeMarketEndpoint {
    public static let owner = AppUpdateEndpoint.owner
    public static let repo = AppUpdateEndpoint.repo
    public static let branch = "main"
    public static let directory = "themes"
    public static let maxIndexBytes = 256 * 1024
    public static let maxThemeBytes = 1_048_576

    public static let baseURL = URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/\(directory)")!
    public static var indexURL: URL { baseURL.appendingPathComponent("index.json") }
    public static var guideURL: URL {
        URL(string: "https://github.com/\(owner)/\(repo)/blob/\(branch)/\(directory)/README.md")!
    }

    public static func fileURL(path: String) -> URL {
        baseURL.appendingPathComponent(path)
    }

    /// 索引拉取候选（build47）：与主题文件同一组多镜像，并行竞速任一成功即用。
    public static var indexCandidates: [URL] {
        ThemeMarketMirror.candidates(path: "index.json")
    }
}

public enum ThemeMarketParseError: Error, Equatable, Sendable {
    case empty
    case tooLarge(Int)
    case notJSON
    case unsupportedVersion(Int)
    case invalidEntry(id: String, reason: String)
    case duplicateID(String)

    public var message: String {
        switch self {
        case .empty: return "市场索引为空"
        case .tooLarge(let size): return "市场索引超过大小上限（\(size) B）"
        case .notJSON: return "市场索引不是合法 JSON"
        case .unsupportedVersion(let version): return "不支持的市场索引版本（\(version)），请更新 App"
        case .invalidEntry(let id, let reason): return "市场条目 \(id) 无效：\(reason)"
        case .duplicateID(let id): return "市场索引含重复主题 id：\(id)"
        }
    }
}

/// 市场主题 slug 校验：大小写字母、数字、下划线与连字符，长度 ≤ 64（与社区 Worker / CI 校验一致）。
public enum ThemeMarketSlug {
    public static func isValid(_ slug: String) -> Bool {
        guard !slug.isEmpty, slug.count <= 64 else { return false }
        return slug.utf8.allSatisfy { byte in
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 95 || byte == 45
        }
    }
}

/// CRC32 文本解析：接受 `0x` 前缀的 8 位十六进制（与 CI 校验一致）。
public enum ThemeMarketCRC {
    public static func parse(_ raw: String) -> UInt32? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("0x") { text.removeFirst(2) }
        guard text.count == 8, text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        return UInt32(text, radix: 16)
    }
}

public enum ThemeMarketIndexParser {
    public static let supportedVersion = 1
    public static let maxEntries = 500
    public static let maxTextLength = 300

    /// 严格解析市场索引：任一条目不合规即整表拒绝（与 CI 校验规则对齐），
    /// 避免坏条目混入列表后在下载阶段才暴雷。
    /// 社区投稿索引（source=.community）放宽：version/firmware/license/
    /// description/author 可缺省，download/preview 可为绝对 URL 或相对
    /// `baseURL`（Worker 的 /market/ 目录）的路径，备用链认
    /// altDownloadUrls / mirrors / shareUrls；坏条目跳过不整表拒绝，
    /// 免得一条坏投稿拖垮整个市场列表。sha256/crc32/size 缺省时
    /// 下载校验跳过对应项，但 NTM 包结构校验始终执行。
    public static func parse(_ data: Data,
                             source: ThemeMarketEntrySource = .repository,
                             baseURL: URL? = nil) -> Result<ThemeMarketIndex, ThemeMarketParseError> {
        if data.isEmpty { return .failure(.empty) }
        if data.count > ThemeMarketEndpoint.maxIndexBytes {
            return .failure(.tooLarge(data.count))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.notJSON)
        }
        let version = json["version"] as? Int ?? 0
        guard version == supportedVersion else {
            return .failure(.unsupportedVersion(version))
        }
        guard let rawThemes = json["themes"] as? [[String: Any]] else {
            return .failure(.notJSON)
        }
        guard rawThemes.count <= maxEntries else {
            return .failure(.invalidEntry(id: "-", reason: "主题数量超过上限 \(maxEntries)"))
        }
        var seen = Set<String>()
        var entries: [ThemeMarketEntry] = []
        for raw in rawThemes {
            switch parseEntry(raw, source: source, baseURL: baseURL) {
            case .failure(let error):
                if source == .community { continue }
                return .failure(error)
            case .success(let entry):
                if !seen.insert(entry.id).inserted {
                    if source == .community { continue }
                    return .failure(.duplicateID(entry.id))
                }
                entries.append(entry)
            }
        }
        let updatedAt = (json["updatedAt"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(ThemeMarketIndex(version: version,
                                         updatedAt: (updatedAt?.isEmpty == false) ? updatedAt : nil,
                                         themes: entries))
    }

    static func parseEntry(_ raw: [String: Any],
                           source: ThemeMarketEntrySource = .repository,
                           baseURL: URL? = nil) -> Result<ThemeMarketEntry, ThemeMarketParseError> {
        let community = source == .community
        let id = raw["id"] as? String ?? raw["slug"] as? String ?? ""
        func fail(_ reason: String) -> Result<ThemeMarketEntry, ThemeMarketParseError> {
            .failure(.invalidEntry(id: id.isEmpty ? "?" : id, reason: reason))
        }
        guard ThemeMarketSlug.isValid(id) else {
            return fail("id 必须是小写字母/数字/下划线（≤64）")
        }
        func text(_ key: String, limit: Int = maxTextLength) -> String? {
            guard let value = raw[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= limit else { return nil }
            return trimmed
        }
        guard let name = text("name") ?? text("title") else { return fail("name 缺失或过长") }
        guard let author = text("author") ?? (community ? "社区作者" : nil) else {
            return fail("author 缺失或过长")
        }
        guard let description = text("description", limit: 500) ?? text("desc", limit: 500)
                ?? (community ? name : nil) else { return fail("description 缺失或过长") }
        guard let version = text("version") ?? (community ? "1.0" : nil) else {
            return fail("version 缺失或过长")
        }
        guard let firmware = text("firmware") ?? (community ? "—" : nil) else {
            return fail("firmware 缺失或过长")
        }
        guard let license = text("license") ?? (community ? "社区投稿" : nil) else {
            return fail("license 缺失或过长")
        }
        let size: Int
        if let rawSize = raw["size"] as? Int {
            guard rawSize > 0, rawSize <= ThemeMarketEndpoint.maxThemeBytes else {
                return fail("size 必须是 1...\(ThemeMarketEndpoint.maxThemeBytes) 的整数")
            }
            size = rawSize
        } else if community {
            size = 0 // 未知体积：下载校验跳过 size 项，仍受分享链上限约束
        } else {
            return fail("size 必须是 1...\(ThemeMarketEndpoint.maxThemeBytes) 的整数")
        }
        let sha256: String
        if let normalized = ThemeShareDigest.normalize(raw["sha256"] as? String) {
            sha256 = normalized
        } else if community, raw["sha256"] == nil {
            sha256 = ""
        } else {
            return fail("sha256 必须是 64 位十六进制")
        }
        let crc32: String
        if let crcRaw = raw["crc32"] as? String, let crcValue = ThemeMarketCRC.parse(crcRaw) {
            crc32 = String(format: "0x%08x", crcValue)
        } else if community, raw["crc32"] == nil {
            crc32 = ""
        } else {
            return fail("crc32 必须是 0x + 8 位十六进制")
        }
        // 下载/预览链：仓库条目严格相对路径；社区条目认绝对 URL 字段，
        // 相对路径相对 baseURL（Worker /market/ 目录）解析。
        func httpsURL(_ value: String?) -> URL? {
            guard let value, let url = URL(string: value),
                  url.scheme?.lowercased() == "https", url.host != nil else { return nil }
            return url
        }
        func alternateURLs(_ keys: [String]) -> [URL] {
            var urls: [URL] = []
            for key in keys {
                if let list = raw[key] as? [String] {
                    urls += list.compactMap(httpsURL)
                } else if let list = raw[key] as? [[String: Any]] {
                    urls += list.compactMap { httpsURL($0["url"] as? String) }
                }
            }
            // 备用链设上限（build61）：防索引塞数千条链拖垮竞速下载。
            return Array(urls.prefix(8))
        }
        let previewPath: String
        let downloadPath: String
        var absolutePreview: URL?
        var absoluteDownload: URL?
        if community {
            absoluteDownload = httpsURL(raw["downloadUrl"] as? String)
                ?? httpsURL(raw["downloadURL"] as? String)
                ?? httpsURL(raw["download"] as? String)
            absolutePreview = httpsURL(raw["previewUrl"] as? String)
                ?? httpsURL(raw["previewURL"] as? String)
                ?? httpsURL(raw["preview"] as? String)
            // baseURL 是目录（Worker /market/）：补尾斜杠再解析相对路径，
            // 否则 URL 相对解析会把最后一段当文件名吞掉。
            let directoryBase = baseURL.map { base -> URL in
                base.absoluteString.hasSuffix("/")
                    ? base : URL(string: base.absoluteString + "/") ?? base
            }
            if absoluteDownload == nil, let relative = raw["download"] as? String,
               let directoryBase {
                absoluteDownload = URL(string: relative, relativeTo: directoryBase)?.absoluteURL
            }
            if absolutePreview == nil, let relative = raw["preview"] as? String,
               let directoryBase {
                absolutePreview = URL(string: relative, relativeTo: directoryBase)?.absoluteURL
            }
            guard let download = absoluteDownload, download.scheme == "https",
                  download.pathExtension.lowercased() == "ntm" else {
                return fail("download 必须是 https 的 .ntm 绝对链或相对 /market/ 的路径")
            }
            guard let preview = absolutePreview, preview.scheme == "https" else {
                return fail("preview 必须是 https 绝对链或相对 /market/ 的路径")
            }
            downloadPath = download.lastPathComponent.isEmpty ? "\(id).ntm" : download.lastPathComponent
            previewPath = preview.lastPathComponent.isEmpty ? "preview.png" : preview.lastPathComponent
        } else {
            guard let preview = validRelativePath(raw["preview"] as? String, id: id, suffix: ".png") else {
                return fail("preview 必须是 themes/\(id)/ 下的 .png 相对路径")
            }
            guard let download = validRelativePath(raw["download"] as? String, id: id, suffix: ".ntm") else {
                return fail("download 必须是 themes/\(id)/ 下的 .ntm 相对路径")
            }
            previewPath = preview
            downloadPath = download
        }
        return .success(ThemeMarketEntry(
            id: id, name: name, author: author,
            description: description, version: version,
            size: size, sha256: sha256, crc32: crc32,
            previewPath: previewPath, downloadPath: downloadPath,
            firmware: firmware, license: license, source: source,
            absoluteDownloadURL: absoluteDownload,
            absolutePreviewURL: absolutePreview,
            alternateDownloadURLs: alternateURLs(["altDownloadUrls", "mirrors", "shareUrls"]),
            alternatePreviewURLs: alternateURLs(["altPreviewUrls"])))
    }

    /// 相对路径校验：必须位于 `<id>/` 下，无绝对路径/URL/`..`/空段，后缀匹配。
    static func validRelativePath(_ raw: String?, id: String, suffix: String) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.hasPrefix("/"), !value.contains("://"),
              !value.contains("\\"), value.hasSuffix(suffix) else { return nil }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.first.map(String.init) == id,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return value
    }
}

/// 市场下载校验：在分享链校验（NTM1/SHA-256/包结构）之上再对 size 与 CRC32。
public enum ThemeMarketDownloadPolicy {
    public enum Failure: Error, Equatable, Sendable {
        case share(ThemeShareDownloadError)
        case sizeMismatch(expected: Int, actual: Int)
        case crc32Mismatch(expected: String, actual: String)

        public var message: String {
            switch self {
            case .share(let error): return error.message
            case .sizeMismatch(let expected, let actual):
                return "文件大小与市场索引不符（期望 \(expected) B，实际 \(actual) B），已拒绝导入"
            case .crc32Mismatch(let expected, let actual):
                return "CRC32 与市场索引不符（期望 \(expected)，实际 \(actual)），已拒绝导入"
            }
        }
    }

    public static func evaluate(entry: ThemeMarketEntry,
                                sourceURL: URL,
                                data: [UInt8],
                                contentType: String? = nil) -> Result<ThemeSharePreview, Failure> {
        // size=0 表示社区索引未给体积：跳过 size 项（上限仍由分享链把关）。
        guard entry.size == 0 || data.count == entry.size else {
            // HTML 落地页等非主题内容先走分享嗅探，给出准确原因而非大小不符。
            if ThemeShareContentSniff.looksLikeHTML(data: data, contentType: contentType) {
                return .failure(.share(.htmlResponse))
            }
            return .failure(.sizeMismatch(expected: entry.size, actual: data.count))
        }
        switch ThemeShareImportPolicy.evaluate(sourceURL: sourceURL,
                                               fileName: entry.fileName,
                                               data: data,
                                               expectedSHA256: entry.sha256.isEmpty ? nil : entry.sha256,
                                               contentType: contentType) {
        case .failure(let error):
            return .failure(.share(error))
        case .success(let preview):
            let actualCRC = String(format: "0x%08x", CRC32.checksum(data))
            // crc32 为空表示社区索引未给 CRC：跳过该项，SHA/NTM 校验不变。
            guard entry.crc32.isEmpty || actualCRC == entry.crc32 else {
                return .failure(.crc32Mismatch(expected: entry.crc32, actual: actualCRC))
            }
            return .success(preview)
        }
    }
}

/// 市场索引缓存策略：缓存先行展示（秒开），过期后后台竞速刷新；
/// 离线时展示缓存并标注更新时间。
public enum ThemeMarketCachePolicy {
    public static let freshInterval: TimeInterval = 6 * 3600

    public enum Freshness: Equatable, Sendable {
        case fresh
        case stale(age: TimeInterval)
        case missing
    }

    public static func freshness(fetchedAt: Date?, now: Date) -> Freshness {
        guard let fetchedAt else { return .missing }
        let age = now.timeIntervalSince(fetchedAt)
        if age < 0 { return .fresh }
        return age <= freshInterval ? .fresh : .stale(age: age)
    }

    public static func shouldRefresh(fetchedAt: Date?, now: Date, force: Bool) -> Bool {
        if force { return true }
        return freshness(fetchedAt: fetchedAt, now: now) != .fresh
    }
}

/// 市场列表搜索过滤（名称/作者/简介/id）。
public enum ThemeMarketSearch {
    public static func filter(_ entries: [ThemeMarketEntry], query: String) -> [ThemeMarketEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return entries }
        return entries.filter { entry in
            entry.name.lowercased().contains(needle)
                || entry.author.lowercased().contains(needle)
                || entry.description.lowercased().contains(needle)
                || entry.id.lowercased().contains(needle)
        }
    }
}

/// 市场文件多镜像候选（build47）。2026-12-21 Mac/VM 实测（759,008 B 主题包）：
/// jsDelivr 三节点、gh-proxy.org、gh-proxy.com、raw 均可用（Mac 0.4–2.8s）；
/// mirror.ghproxy.com 与 ghfast.top 已失效（连接失败）、statically 限流（429），
/// 不收录；ghproxy.net 可用但慢（Mac 约 2.6–3.0s），放最后兜底。
/// 竞速下载先到先得，顺序仅作日志编号与失败汇总次序。
public enum ThemeMarketMirror {
    public static func candidates(path: String) -> [URL] {
        let owner = ThemeMarketEndpoint.owner
        let repo = ThemeMarketEndpoint.repo
        let branch = ThemeMarketEndpoint.branch
        let rel = "\(ThemeMarketEndpoint.directory)/\(path)"
        let raw = "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/\(rel)"
        let strings = [
            "https://cdn.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(rel)",
            "https://fastly.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(rel)",
            "https://gcore.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(rel)",
            "https://gh-proxy.org/\(raw)",
            "https://gh-proxy.com/\(raw)",
            raw,
            "https://ghproxy.net/\(raw)",
        ]
        var seen = Set<String>()
        return strings.compactMap { candidate in
            guard seen.insert(candidate).inserted else { return nil }
            return URL(string: candidate)
        }
    }
}

/// 竞速下载裁决（纯逻辑，可单测）：按完成先后逐个校验，第一个校验
/// 通过者胜出并取消其余；校验失败者记入失败清单后继续等其余链；
/// 全部完成仍无胜者则汇总失败。校验标准不变（SHA/CRC/size/NTM1）。
public enum MarketDownloadRacePolicy {
    public enum Verdict: Equatable, Sendable {
        case winner(index: Int)
        case keepWaiting
        case allFailed
    }

    /// finishedValid：按完成先后排列的校验结果（true=校验通过）。
    public static func verdict(finishedValid: [Bool], totalCandidates: Int) -> Verdict {
        if let winner = finishedValid.firstIndex(of: true) {
            return .winner(index: winner)
        }
        return finishedValid.count >= totalCandidates ? .allFailed : .keepWaiting
    }

    /// 聚合进度：各链已收字节的最大值 / 期望体积，钳制 0...1。
    public static func progress(receivedBytes: [Int64], expectedBytes: Int64) -> Double {
        guard expectedBytes > 0, let best = receivedBytes.max() else { return 0 }
        return min(1, max(0, Double(best) / Double(expectedBytes)))
    }

    public static func speedLabel(bytesPerSecond: Double) -> String {
        if bytesPerSecond >= 1_048_576 {
            return String(format: "%.1f MB/s", bytesPerSecond / 1_048_576)
        }
        if bytesPerSecond >= 1024 {
            return String(format: "%.0f KB/s", bytesPerSecond / 1024)
        }
        return String(format: "%.0f B/s", max(0, bytesPerSecond))
    }
}

/// 市场索引新旧对比（build47 打开自动刷新）：新条目与版本变化条目标记，
/// 供列表「新 / 已更新」徽标与刷新完成提示。无旧索引（首次加载）时
/// 不标记，避免首开满屏「新」。
public enum ThemeMarketIndexDiff {
    public struct Result: Equatable, Sendable {
        public let newIDs: Set<String>
        public let updatedIDs: Set<String>
        public var isEmpty: Bool { newIDs.isEmpty && updatedIDs.isEmpty }
    }

    public static func diff(old: ThemeMarketIndex?, new: ThemeMarketIndex) -> Result {
        guard let old else { return Result(newIDs: [], updatedIDs: []) }
        let oldByID = Dictionary(uniqueKeysWithValues: old.themes.map { ($0.id, $0) })
        var newIDs = Set<String>()
        var updatedIDs = Set<String>()
        for entry in new.themes {
            guard let previous = oldByID[entry.id] else {
                newIDs.insert(entry.id)
                continue
            }
            if previous.version != entry.version || previous.sha256 != entry.sha256 {
                updatedIDs.insert(entry.id)
            }
        }
        return Result(newIDs: newIDs, updatedIDs: updatedIDs)
    }

    /// 刷新完成提示文案；无变化返回 nil。
    public static func noticeText(for diff: Result) -> String? {
        guard !diff.isEmpty else { return nil }
        var parts: [String] = []
        if !diff.newIDs.isEmpty { parts.append("新增 \(diff.newIDs.count) 个主题") }
        if !diff.updatedIDs.isEmpty { parts.append("\(diff.updatedIDs.count) 个主题有新版本") }
        return "市场已更新：" + parts.joined(separator: "，")
    }
}

/// 仓库市场 + 社区投稿合并（build60）：仓库条目在前、社区投稿追加，
/// 同 id 时保留仓库条目并把社区的下载/预览链并为备用链——
/// 现有 7 镜像节点与旧分享备用链都不丢；同 sha256 的社区条目
/// 视为同一主题，不重复出现。任一侧为 nil 时返回另一侧。
public enum ThemeMarketIndexMerger {
    public static func merge(repository: ThemeMarketIndex?,
                             community: ThemeMarketIndex?) -> ThemeMarketIndex? {
        guard let repository else { return community }
        guard let community else { return repository }
        var themes = repository.themes
        var indexByID = Dictionary(uniqueKeysWithValues:
            themes.enumerated().map { ($0.element.id, $0.offset) })
        let knownSHA = Set(themes.map(\.sha256).filter { !$0.isEmpty })
        for entry in community.themes {
            if let existing = indexByID[entry.id] {
                themes[existing] = themes[existing].mergingAlternates(
                    download: entry.downloadCandidates,
                    preview: entry.previewCandidates)
            } else if !entry.sha256.isEmpty, knownSHA.contains(entry.sha256) {
                continue
            } else {
                indexByID[entry.id] = themes.count
                themes.append(entry)
            }
        }
        return ThemeMarketIndex(version: repository.version,
                                updatedAt: community.updatedAt ?? repository.updatedAt,
                                themes: themes)
    }
}
