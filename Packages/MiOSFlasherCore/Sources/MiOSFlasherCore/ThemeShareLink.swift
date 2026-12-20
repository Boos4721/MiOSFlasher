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

    public enum ParseError: Error, Equatable, Sendable {
        case wrongScheme
        case wrongHost
        case missingURL
        case invalidURL
        case insecureScheme(String)

        public var message: String {
            switch self {
            case .wrongScheme: return "不是 MiOSFlasher 主题分享链接（scheme 必须为 miosflasher://）"
            case .wrongHost: return "不支持的分享链接类型（仅支持 miosflasher://theme）"
            case .missingURL: return "分享链接缺少 url 参数"
            case .invalidURL: return "分享链接中的 url 参数不是合法 URL"
            case .insecureScheme(let scheme): return "仅允许 HTTPS 主题链接（拒绝 \(scheme)://）"
            }
        }
    }

    /// Parse and validate a deep link. Only HTTPS target URLs pass.
    public static func parse(_ raw: String) -> Result<URL, ParseError> {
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
        guard let rawTarget = components.queryItems?.first(where: { $0.name == queryName })?.value,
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
        return .success(target)
    }

    /// Build a share link for an HTTPS theme URL (nil when the URL is not HTTPS).
    public static func make(url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = Self.host
        components.queryItems = [URLQueryItem(name: queryName, value: url.absoluteString)]
        return components.string
    }

    public static func make(urlString: String) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        return make(url: url)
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

    public var message: String {
        switch self {
        case .insecureScheme(let scheme): return "仅允许 HTTPS 下载（拒绝 \(scheme)://）"
        case .tooLarge(let size): return "主题包超过 1024 KB 上限（\(size) B）"
        case .empty: return "下载内容为空"
        case .transport(let reason): return "下载失败: \(reason)"
        case .invalidPackage(let reason): return "主题包校验失败: \(reason)"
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
    public static func evaluate(sourceURL: URL,
                                fileName: String,
                                data: [UInt8]) -> Result<ThemeSharePreview, ThemeShareDownloadError> {
        guard sourceURL.scheme?.lowercased() == "https" else {
            return .failure(.insecureScheme(sourceURL.scheme ?? "unknown"))
        }
        if data.isEmpty { return .failure(.empty) }
        if data.count > 1_048_576 { return .failure(.tooLarge(data.count)) }
        let validation = NtmValidation.evaluate(data)
        guard validation.isValid else {
            return .failure(.invalidPackage(validation.failureReason ?? "未知校验错误"))
        }
        let sha = Hex.encode(SHA256Hash.hash(data)).lowercased()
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
