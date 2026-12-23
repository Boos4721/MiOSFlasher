import Foundation

/// W3 主题分享深链：`miosflasher://theme?url=<https-url>`（也接受 `?url=` 百分号编码值）。
///
/// 安全边界：
/// - 只接受 HTTPS URL（拒绝 http / file / data 等 scheme）；
/// - 下载后必须通过 NTM1 包校验，才展示 SHA-256 / 大小 / 主题名；
/// - 导入/预演前必须由用户显式确认，**永不自动启用或自动刷写**。
public enum ThemeShareLink {
    public static let scheme = "miosflasher"
    public static let host = "theme"
    public static let queryName = "url"
    public static let querySHA256 = "sha256"
    public static let queryThemeName = "name"
    /// 备用下载链（可重复出现多次）：接收端按顺序回退尝试，SHA-256 仍硬校验。
    public static let queryAltURL = "alt"

    public enum ParseError: Error, Equatable, Sendable {
        case wrongScheme
        case wrongHost
        case missingURL
        case invalidURL
        case insecureScheme(String)
        case invalidSHA256

        public var message: String {
            switch self {
            case .wrongScheme: return "不是 MiOSFlasher 主题分享链接（scheme 必须为 miosflasher://）"
            case .wrongHost: return "不支持的分享链接类型（仅支持 miosflasher://theme）"
            case .missingURL: return "分享链接缺少 url 参数"
            case .invalidURL: return "分享链接中的 url 参数不是合法 URL"
            case .insecureScheme(let scheme): return "仅允许 HTTPS 主题链接（拒绝 \(scheme)://）"
            case .invalidSHA256: return "分享链接中的 sha256 参数格式无效（需 64 位十六进制）"
            }
        }
    }

    /// 解析后的深链载荷：`miosflasher://theme?url=<enc>&alt=<enc>&sha256=<hex>&name=<enc>`。
    /// `alt`（备用链，可多条）、`sha256` 与 `name` 均为可选（向后兼容旧版仅含 url 的深链）。
    public struct Payload: Equatable, Sendable {
        public let url: URL
        public let altURLs: [URL]
        public let sha256: String?
        public let name: String?

        public init(url: URL, altURLs: [URL] = [], sha256: String? = nil, name: String? = nil) {
            self.url = url
            self.altURLs = altURLs
            self.sha256 = sha256
            self.name = name
        }

        public var deepLink: String? {
            ThemeShareLink.make(url: url, sha256: sha256, name: name, altURLs: altURLs)
        }

        /// 接收端下载顺序：主链（含其 jsDelivr 镜像优先）→ 各备用链（同样镜像优先），去重。
        public var downloadCandidates: [URL] {
            ShareDownloadChain.plan(primary: url, altURLs: altURLs)
        }
    }

    /// 校验单个 HTTPS 目标 URL（主链与备用链共用规则）。
    static func validatedHTTPSURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstColon = trimmed.firstIndex(of: ":"),
              trimmed[trimmed.startIndex..<firstColon].range(of: "^[A-Za-z][A-Za-z0-9+.-]*$", options: .regularExpression) != nil,
              String(trimmed[trimmed.startIndex..<firstColon]).lowercased() == "https",
              let url = URL(string: trimmed),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Parse and validate a deep link. Only HTTPS target URLs pass.
    public static func parse(_ raw: String) -> Result<URL, ParseError> {
        parsePayload(raw).map(\.url)
    }

    /// Parse the full payload (url + optional sha256 + optional name).
    public static func parsePayload(_ raw: String) -> Result<Payload, ParseError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else {
            return .failure(.invalidURL)
        }
        guard components.scheme?.lowercased() == scheme else {
            return .failure(.wrongScheme)
        }
        guard components.host?.lowercased() == host else {
            return .failure(.wrongHost)
        }
        let items = components.queryItems ?? []
        guard let rawTarget = items.first(where: { $0.name == queryName })?.value,
              !rawTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.missingURL)
        }
        guard let firstColon = rawTarget.firstIndex(of: ":"),
              rawTarget[rawTarget.startIndex..<firstColon].range(of: "^[A-Za-z][A-Za-z0-9+.-]*$", options: .regularExpression) != nil else {
            return .failure(.invalidURL)
        }
        let scheme = String(rawTarget[rawTarget.startIndex..<firstColon]).lowercased()
        guard scheme == "https" else {
            return .failure(.insecureScheme(scheme))
        }
        guard let target = URL(string: rawTarget), let host = target.host, !host.isEmpty else {
            return .failure(.invalidURL)
        }
        var sha256: String?
        if let rawSHA = items.first(where: { $0.name == querySHA256 })?.value {
            let trimmedSHA = rawSHA.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSHA.isEmpty {
                guard let normalized = ThemeShareDigest.normalize(trimmedSHA) else {
                    return .failure(.invalidSHA256)
                }
                sha256 = normalized
            }
        }
        var name: String?
        if let rawName = items.first(where: { $0.name == queryThemeName })?.value {
            let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedName.isEmpty { name = trimmedName }
        }
        // 备用链：逐条 HTTPS 校验，无效条目丢弃（主链已校验，完整性由 SHA-256 兜底）。
        var altURLs: [URL] = []
        for item in items where item.name == queryAltURL {
            guard let raw = item.value, let alt = validatedHTTPSURL(raw),
                  alt.absoluteString != target.absoluteString,
                  !altURLs.contains(where: { $0.absoluteString == alt.absoluteString }) else { continue }
            altURLs.append(alt)
            if altURLs.count >= 8 { break }
        }
        return .success(Payload(url: target, altURLs: altURLs, sha256: sha256, name: name))
    }

    /// Build a share link for an HTTPS theme URL (nil when the URL is not HTTPS
    /// or a provided sha256 is malformed).
    public static func make(url: URL, sha256: String? = nil, name: String? = nil, altURLs: [URL] = []) -> String? {
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = Self.host
        var items = [URLQueryItem(name: queryName, value: url.absoluteString)]
        for alt in altURLs where alt.scheme?.lowercased() == "https" && !(alt.host ?? "").isEmpty
            && alt.absoluteString != url.absoluteString {
            items.append(URLQueryItem(name: queryAltURL, value: alt.absoluteString))
        }
        if let rawSHA = sha256?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSHA.isEmpty {
            guard let normalized = ThemeShareDigest.normalize(rawSHA) else { return nil }
            items.append(URLQueryItem(name: querySHA256, value: normalized))
        }
        if let rawName = name?.trimmingCharacters(in: .whitespacesAndNewlines), !rawName.isEmpty {
            items.append(URLQueryItem(name: queryThemeName, value: rawName))
        }
        components.queryItems = items
        return components.string
    }

    public static func make(urlString: String, sha256: String? = nil, name: String? = nil, altURLs: [URL] = []) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        return make(url: url, sha256: sha256, name: name, altURLs: altURLs)
    }
}

/// SHA-256 规范化、计算与比对（主题分享校验）。
public enum ThemeShareDigest {
    public static let hexLength = 64

    /// 接受裸 64 位 hex（大小写不敏感）或 `sha256:<hex>`，统一返回小写；无效返回 nil。
    public static func normalize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("sha256:") { text.removeFirst("sha256:".count) }
        guard text.count == hexLength,
              text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        return text
    }

    public static func sha256Hex(of data: [UInt8]) -> String {
        Hex.encode(SHA256Hash.hash(data)).lowercased()
    }

    public static func sha256Hex(of data: Data) -> String {
        sha256Hex(of: [UInt8](data))
    }

    public static func short(_ sha: String, length: Int = 12) -> String {
        String(sha.prefix(max(0, length)))
    }
}

/// 下载接收上限：1,048,576 + 65,536 字节（1088 KB）。
public enum ThemeShareDownloadPolicy {
    public static let maxBytes = 1_048_576 + 65_536

    /// 下载请求头（所有分享线路统一使用）。
    ///
    /// filebin 等分享主机会按 User-Agent 区分浏览器与下载器：浏览器型 UA
    /// （含 iOS URLSession 默认 CFNetwork UA）返回 200 HTML 落地页，只有
    /// 含 curl 标识的下载器 UA 才返回 302 直链（2026-12-21 实测：Accept
    /// 头不改变该判定，UA 含 "curl" 子串才放行）。因此下载请求必须带
    /// 下载器 UA + Accept: application/octet-stream，否则会把 HTML 当主题包
    /// 下载下来并误报 SHA-256 不匹配。
    public static let userAgent = "MiOSFlasher (iOS; curl-compatible theme downloader)"
    /// HTML 响应时的兜底 UA（部分主机只认 curl 前缀）。
    public static let fallbackUserAgent = "curl/8.7.1"
    public static let acceptHeader = "application/octet-stream"

    public static func requestHeaders(userAgent: String = ThemeShareDownloadPolicy.userAgent) -> [String: String] {
        ["Accept": acceptHeader, "User-Agent": userAgent]
    }
}

/// 下载内容嗅探：识别「主机返回了网页而非主题文件」。
public enum ThemeShareContentSniff {
    public static func looksLikeHTML(data: [UInt8], contentType: String?) -> Bool {
        if let contentType, contentType.lowercased().contains("text/html") {
            return true
        }
        var bytes = data
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            bytes = Array(bytes.dropFirst(3))
        }
        let head = bytes.prefix(64)
        let text = String(decoding: head, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return text.hasPrefix("<!doctype html") || text.hasPrefix("<html") || text.hasPrefix("<head")
    }

    /// NTM 包魔数（NTM1）前置检查：魔数不对就不是主题包，不应误报 SHA 不匹配。
    public static func hasNTMMagic(_ data: [UInt8]) -> Bool {
        data.count >= 4 && Array(data.prefix(4)) == [0x4E, 0x54, 0x4D, 0x31] // "NTM1"
    }
}

/// Downloaded package info shown before the user confirms import.
public struct ThemeSharePreview: Equatable, Sendable {
    public let sourceURL: URL
    public let fileName: String
    public let size: Int
    public let sha256: String
    public let validation: NtmValidation

    public init(sourceURL: URL, fileName: String, size: Int, sha256: String, validation: NtmValidation) {
        self.sourceURL = sourceURL
        self.fileName = fileName
        self.size = size
        self.sha256 = sha256
        self.validation = validation
    }

    public var isValid: Bool { validation.isValid }
    public var themeName: String { validation.displayTitle(fallbackFileName: fileName) }
    public var slug: String? { validation.slugSubtitle }
    public var failureReason: String? { validation.failureReason }
    public var packageInfo: ThemePackageInfo? { validation.packageInfo }
    public var sizeLabel: String {
        if size < 1024 { return "\(size) B" }
        let kb = Double(size) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.2f MB", kb / 1024.0)
    }
}

public enum ThemeShareDownloadError: Error, Equatable, Sendable {
    case insecureScheme(String)
    case tooLarge(Int)
    case empty
    case transport(String)
    case invalidPackage(String)
    case htmlResponse
    case sha256Mismatch(expected: String, actual: String)

    public var message: String {
        switch self {
        case .insecureScheme(let scheme): return "仅允许 HTTPS 下载（拒绝 \(scheme)://）"
        case .tooLarge(let size): return "主题包超过 1088 KB 上限（\(size) B）"
        case .empty: return "下载内容为空"
        case .transport(let reason): return "下载失败: \(reason)"
        case .invalidPackage(let reason): return "主题包校验失败: \(reason)"
        case .htmlResponse:
            return "下载到网页而非主题文件（分享主机返回了 HTML 页面）"
        case .sha256Mismatch:
            return "文件校验失败：SHA-256 不匹配，已拒绝导入"
        }
    }
}

/// Decision logic for a scanned / deep-linked theme: preview + explicit import.
public enum ThemeShareImportPolicy {
    public enum Decision: Equatable, Sendable {
        case reject(reason: String)
        case `import`(ThemeSharePreview)
    }

    /// Build a preview from downloaded bytes. Invalid packages are rejected
    /// with the real validation reason; valid ones require explicit confirm.
    /// When `expectedSHA256` is provided, a mismatch is a hard reject before import.
    public static func evaluate(sourceURL: URL,
                                fileName: String,
                                data: [UInt8],
                                expectedSHA256: String? = nil,
                                contentType: String? = nil) -> Result<ThemeSharePreview, ThemeShareDownloadError> {
        guard sourceURL.scheme?.lowercased() == "https" else {
            return .failure(.insecureScheme(sourceURL.scheme ?? "unknown"))
        }
        if data.isEmpty { return .failure(.empty) }
        if data.count > ThemeShareDownloadPolicy.maxBytes { return .failure(.tooLarge(data.count)) }
        // 先识别「主机返回网页」与「非 NTM 包」，避免把 HTML 误报成 SHA-256 不匹配。
        if ThemeShareContentSniff.looksLikeHTML(data: data, contentType: contentType) {
            return .failure(.htmlResponse)
        }
        guard ThemeShareContentSniff.hasNTMMagic(data) else {
            return .failure(.invalidPackage("文件头不是 NTM1，不是有效的主题包"))
        }
        let sha = ThemeShareDigest.sha256Hex(of: data)
        if let rawExpected = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines), !rawExpected.isEmpty {
            guard let expected = ThemeShareDigest.normalize(rawExpected) else {
                return .failure(.sha256Mismatch(expected: rawExpected, actual: sha))
            }
            guard expected == sha else {
                return .failure(.sha256Mismatch(expected: expected, actual: sha))
            }
        }
        let validation = NtmValidation.evaluate(data)
        guard validation.isValid else {
            return .failure(.invalidPackage(validation.failureReason ?? "未知校验错误"))
        }
        return .success(ThemeSharePreview(sourceURL: sourceURL,
                                          fileName: fileName,
                                          size: data.count,
                                          sha256: sha,
                                          validation: validation))
    }

    /// Final gate before saving into Documents: ONLY an explicit user confirm
    /// proceeds, and only for a valid preview. Never auto-enables or auto-flashes.
    public static func importDecision(preview: ThemeSharePreview,
                                       userConfirmed: Bool) -> Decision {
        guard preview.isValid else {
            return .reject(reason: preview.failureReason ?? "主题包无效")
        }
        guard userConfirmed else {
            return .reject(reason: "用户尚未确认导入")
        }
        return .import(preview)
    }
}

/// GitHub 直链 → jsDelivr 镜像转换（国内经代理更易达；原链保留作备用）。
/// 支持 `raw.githubusercontent.com/{user}/{repo}/{branch}/{path}` 与
/// `github.com/{user}/{repo}/blob|raw/{branch}/{path}`；release 资产等不可转换返回 nil。
/// 分支名取路径首段（含斜杠的分支名不在支持范围，镜像失败时自动回退原链）。
public enum JsDelivrMirror {
    public static func convert(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let user: String, repo: String, branch: String, pathParts: ArraySlice<String>
        switch host {
        case "raw.githubusercontent.com":
            guard parts.count >= 4 else { return nil }
            user = parts[0]; repo = parts[1]; branch = parts[2]; pathParts = parts[3...]
        case "github.com":
            guard parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" else { return nil }
            user = parts[0]; repo = parts[1]; branch = parts[3]; pathParts = parts[4...]
        default:
            return nil
        }
        guard !user.isEmpty, !repo.isEmpty, !branch.isEmpty, !pathParts.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "cdn.jsdelivr.net"
        components.path = "/gh/\(user)/\(repo)@\(branch)/" + pathParts.joined(separator: "/")
        return components.url
    }
}

/// 接收端多链下载计划：主链 → 备用链，每条链的 jsDelivr 镜像排在原链之前；去重保序。
/// 任一链下载成功且 SHA-256/NTM1 校验通过即导入；全部失败才报错并逐条列明原因。
public enum ShareDownloadChain {
    public static func plan(primary: URL, altURLs: [URL]) -> [URL] {
        var ordered: [URL] = []
        var seen = Set<String>()
        func append(_ url: URL) {
            if seen.insert(url.absoluteString).inserted { ordered.append(url) }
        }
        for url in [primary] + altURLs {
            if let mirror = JsDelivrMirror.convert(url) { append(mirror) }
            append(url)
        }
        return ordered
    }

    public static func plan(payload: ThemeShareLink.Payload) -> [URL] {
        plan(primary: payload.url, altURLs: payload.altURLs)
    }

    /// 全部链失败时的汇总文案（逐条列明主机与失败原因）。
    public static func failureSummary(attempts: [(url: URL, reason: String)]) -> String {
        guard !attempts.isEmpty else { return "下载失败：无可用下载链" }
        if attempts.count == 1 {
            return "下载失败：\(attempts[0].reason)"
        }
        let lines = attempts.enumerated().map { index, attempt in
            "链 \(index + 1)（\(attempt.url.host ?? "未知主机")）：\(attempt.reason)"
        }
        return "全部 \(attempts.count) 条下载链均失败：\n" + lines.joined(separator: "\n")
    }
}

