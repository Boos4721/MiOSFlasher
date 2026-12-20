import Foundation

/// 匿名公共直链上传线路（无需账号）。
///
/// 诚实说明：这些主机均由第三方运营，可能随时删除或清理文件；
/// catbox 官方标注永久保存，litterbox 为临时保存（72 小时过期），0x0.st 可能被清理。
public enum ShareRoute: String, CaseIterable, Identifiable, Codable, Sendable {
    case catbox
    case litterbox
    case zeroXZero = "0x0.st"

    public static let autoOrder: [ShareRoute] = [.catbox, .litterbox, .zeroXZero]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .catbox: return "catbox.moe"
        case .litterbox: return "litterbox.catbox.moe"
        case .zeroXZero: return "0x0.st"
        }
    }

    public var shortTitle: String {
        switch self {
        case .catbox: return "catbox"
        case .litterbox: return "litterbox"
        case .zeroXZero: return "0x0.st"
        }
    }

    /// Multipart POST 端点。
    public var endpointURL: URL {
        switch self {
        case .catbox:
            return URL(string: "https://catbox.moe/user/api.php")!
        case .litterbox:
            return URL(string: "https://litterbox.catbox.moe/resources/internals/api.php")!
        case .zeroXZero:
            return URL(string: "https://0x0.st")!
        }
    }

    /// 返回直链必须匹配的域名。
    public var expectedHost: String {
        switch self {
        case .catbox: return "files.catbox.moe"
        case .litterbox: return "litter.catbox.moe"
        case .zeroXZero: return "0x0.st"
        }
    }

    public var isPermanent: Bool { self == .catbox }

    /// UI / 历史记录里的有效期说明（诚实文案）。
    public var expiryNote: String {
        switch self {
        case .catbox:
            return "catbox 标注永久保存（匿名主机仍可能随时清理）"
        case .litterbox:
            return "litterbox 临时保存 · 72 小时后自动过期"
        case .zeroXZero:
            return "0x0.st 匿名托管 · 可能被清理（通常保留数周）"
        }
    }

    public var shortExpiryLabel: String {
        switch self {
        case .catbox: return "永久 · 匿名主机可能清理"
        case .litterbox: return "72 小时过期"
        case .zeroXZero: return "匿名托管 · 可能清理"
        }
    }

    /// 除文件字段外的表单字段。
    public var formFields: [ShareFormField] {
        switch self {
        case .catbox:
            return [ShareFormField(name: "reqtype", value: "fileupload")]
        case .litterbox:
            return [ShareFormField(name: "reqtype", value: "fileupload"),
                    ShareFormField(name: "time", value: "72h")]
        case .zeroXZero:
            return []
        }
    }

    public var fileFieldName: String {
        switch self {
        case .zeroXZero: return "file"
        case .catbox, .litterbox: return "fileToUpload"
        }
    }

    /// 0x0.st 要求浏览器风格 User-Agent，否则会返回错误页。
    public var userAgent: String? {
        switch self {
        case .zeroXZero:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        case .catbox, .litterbox:
            return nil
        }
    }

    public var multipartBoundary: String {
        "MiOSFlasherBoundary-\(rawValue.replacingOccurrences(of: ".", with: "_"))"
    }
}

public struct ShareFormField: Equatable, Sendable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// 纯 multipart/form-data 构造（便于单元测试，不依赖网络）。
public enum ShareMultipartBuilder {
    public static func contentType(boundary: String) -> String {
        "multipart/form-data; boundary=\(boundary)"
    }

    public static func sanitizeHeaderFileName(_ raw: String) -> String {
        let filtered = raw.filter { !$0.isNewline && $0 != "\"" && $0 != "\\" && $0 != "/" }
        let trimmed = filtered.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "theme.ntm" : trimmed
    }

    public static func body(route: ShareRoute,
                            fileName: String,
                            fileData: Data,
                            boundary: String? = nil) -> Data {
        let boundary = boundary ?? route.multipartBoundary
        let crlf = "\r\n"
        var body = Data()
        func append(_ text: String) {
            body.append(Data(text.utf8))
        }
        for field in route.formFields {
            append("--\(boundary)\(crlf)")
            append("Content-Disposition: form-data; name=\"\(field.name)\"\(crlf)\(crlf)")
            append(field.value)
            append(crlf)
        }
        let safeName = sanitizeHeaderFileName(fileName)
        append("--\(boundary)\(crlf)")
        append("Content-Disposition: form-data; name=\"\(route.fileFieldName)\"; filename=\"\(safeName)\"\(crlf)")
        append("Content-Type: application/octet-stream\(crlf)\(crlf)")
        body.append(fileData)
        append("\(crlf)--\(boundary)--\(crlf)")
        return body
    }
}

public enum ShareUploadError: Error, Equatable, Sendable {
    case httpStatus(Int)
    case emptyBody
    case invalidResponse(String)
    case insecureURL(String)
    case wrongHost(expected: String, actual: String)
    case cancelled
    case transport(String)

    public var message: String {
        switch self {
        case .httpStatus(let status): return "HTTP \(status)"
        case .emptyBody: return "服务器返回空响应"
        case .invalidResponse(let preview):
            return preview.isEmpty ? "响应不是有效的 HTTPS 直链" : "响应不是有效的 HTTPS 直链（\(preview)）"
        case .insecureURL(let raw): return "返回的链接不是 HTTPS（\(raw)）"
        case .wrongHost(let expected, let actual): return "返回链接域名不匹配（期望 \(expected)，实际 \(actual)）"
        case .cancelled: return "已取消"
        case .transport(let reason): return "网络错误: \(reason)"
        }
    }
}

/// 上传响应校验：必须 HTTP 200，且正文是匹配线路域名的 HTTPS 直链。
/// HTML / 错误提示 / 多行文本一律视为失败。
public enum ShareUploadResponse {
    public static func validate(route: ShareRoute,
                                statusCode: Int,
                                body: String) -> Result<URL, ShareUploadError> {
        guard statusCode == 200 else { return .failure(.httpStatus(statusCode)) }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyBody) }
        let looksLikeSingleURL = trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            && !trimmed.contains("<")
            && !trimmed.contains(">")
            && !trimmed.contains("\"")
            && trimmed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
        guard looksLikeSingleURL, let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return .failure(.invalidResponse(preview(trimmed)))
        }
        guard scheme == "https" else {
            return .failure(.insecureURL(preview(trimmed)))
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return .failure(.invalidResponse(preview(trimmed)))
        }
        guard host == route.expectedHost else {
            return .failure(.wrongHost(expected: route.expectedHost, actual: host))
        }
        guard url.path.count > 1, url.user == nil, url.password == nil else {
            return .failure(.invalidResponse(preview(trimmed)))
        }
        return .success(url)
    }

    private static func preview(_ text: String) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(collapsed.prefix(80))
    }
}

/// 上传文件名构造：`<slug>-<sha256 前 8 位>.ntm`。
public enum ThemeShareNaming {
    public static let maxSlugLength = 32

    public static func slug(from raw: String) -> String {
        var result = ""
        var lastWasDash = false
        for scalar in raw.lowercased().unicodeScalars {
            let value = scalar.value
            let isAlpha = value >= 97 && value <= 122
            let isDigit = value >= 48 && value <= 57
            if isAlpha || isDigit || scalar == "_" {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !result.isEmpty && !lastWasDash {
                result.append("-")
                lastWasDash = true
            }
        }
        while result.hasPrefix("-") { result.removeFirst() }
        while result.hasSuffix("-") { result.removeLast() }
        if result.count > maxSlugLength {
            result = String(result.prefix(maxSlugLength))
            while result.hasSuffix("-") { result.removeLast() }
        }
        return result.isEmpty ? "theme" : result
    }

    public static func uploadFileName(slug: String?, sha256: String) -> String {
        let rawSlug = (slug?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? slug! : "theme"
        let safeSlug = Self.slug(from: rawSlug)
        let normalized = ThemeShareDigest.normalize(sha256) ?? sha256.lowercased()
        let prefix = String(normalized.prefix(8))
        let safePrefix = prefix.isEmpty ? "00000000" : prefix
        return "\(safeSlug)-\(safePrefix).ntm"
    }
}
