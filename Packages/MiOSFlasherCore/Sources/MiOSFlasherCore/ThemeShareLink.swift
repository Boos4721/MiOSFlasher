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

    /// 解析后的深链载荷：`miosflasher://theme?url=<enc>&sha256=<hex>&name=<enc>`。
    /// `sha256` 与 `name` 均为可选（向后兼容旧版仅含 url 的深链）。
    public struct Payload: Equatable, Sendable {
        public let url: URL
        public let sha256: String?
        public let name: String?

        public init(url: URL, sha256: String? = nil, name: String? = nil) {
            self.url = url
            self.sha256 = sha256
            self.name = name
        }

        public var deepLink: String? {
            ThemeShareLink.make(url: url, sha256: sha256, name: name)
        }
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
        return .success(Payload(url: target, sha256: sha256, name: name))
    }

    /// Build a share link for an HTTPS theme URL (nil when the URL is not HTTPS
    /// or a provided sha256 is malformed).
    public static func make(url: URL, sha256: String? = nil, name: String? = nil) -> String? {
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = Self.host
        var items = [URLQueryItem(name: queryName, value: url.absoluteString)]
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

    public static func make(urlString: String, sha256: String? = nil, name: String? = nil) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        return make(url: url, sha256: sha256, name: name)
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
    case sha256Mismatch(expected: String, actual: String)

    public var message: String {
        switch self {
        case .insecureScheme(let scheme): return "仅允许 HTTPS 下载（拒绝 \(scheme)://）"
        case .tooLarge(let size): return "主题包超过 1088 KB 上限（\(size) B）"
        case .empty: return "下载内容为空"
        case .transport(let reason): return "下载失败: \(reason)"
        case .invalidPackage(let reason): return "主题包校验失败: \(reason)"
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
                                expectedSHA256: String? = nil) -> Result<ThemeSharePreview, ThemeShareDownloadError> {
        guard sourceURL.scheme?.lowercased() == "https" else {
            return .failure(.insecureScheme(sourceURL.scheme ?? "unknown"))
        }
        if data.isEmpty { return .failure(.empty) }
        if data.count > ThemeShareDownloadPolicy.maxBytes { return .failure(.tooLarge(data.count)) }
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
