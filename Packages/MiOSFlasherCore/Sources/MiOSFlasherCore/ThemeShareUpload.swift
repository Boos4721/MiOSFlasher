import Foundation

/// 匿名公共直链上传线路（无需账号）。
///
/// 诚实说明：这些主机均由第三方运营，可能随时删除或清理文件；
/// catbox 官方标注永久保存，litterbox 72 小时过期，filebin 6 天过期，uguu.se 约 3 小时过期。
/// build39：catbox/litterbox 的 WAF 会对非浏览器 UA 做 TLS 重置（表现为 SSL 错误），
/// 上传改用浏览器兼容 UA 后两条线路均恢复（2026-12-21 实测）；litterbox 重新加入。
/// uguu.se 从数据中心 IP 连不上、手机可达性未验证，仅作短时效末位兜底。
public enum ShareRoute: String, CaseIterable, Identifiable, Codable, Sendable {
    case catbox
    case litterbox
    case filebin
    case uguu

    public static let autoOrder: [ShareRoute] = [.catbox, .litterbox, .filebin, .uguu]

    /// 冗余上传的双线路（自动模式默认同时上传，互为备用链；
    /// 不足两条成功时继续尝试其余线路补齐）。
    public static let redundantPair: [ShareRoute] = [.catbox, .litterbox]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .catbox: return "catbox.moe"
        case .litterbox: return "litterbox.catbox.moe"
        case .filebin: return "filebin.net"
        case .uguu: return "uguu.se"
        }
    }

    public var shortTitle: String {
        switch self {
        case .catbox: return "catbox"
        case .litterbox: return "litterbox"
        case .filebin: return "filebin"
        case .uguu: return "uguu"
        }
    }

    /// 上传端点。filebin 的真实端点按文件构造（`/{bin}/{filename}`），
    /// 这里仅给出站点根，实际 URL 见 `FilebinUpload.uploadURL(fileName:)`。
    public var endpointURL: URL {
        switch self {
        case .catbox:
            return URL(string: "https://catbox.moe/user/api.php")!
        case .litterbox:
            return URL(string: "https://litterbox.catbox.moe/resources/internals/api.php")!
        case .filebin:
            return URL(string: "https://filebin.net")!
        case .uguu:
            return URL(string: "https://uguu.se/upload")!
        }
    }

    /// 返回直链必须匹配的域名。
    public var expectedHost: String {
        switch self {
        case .catbox: return "files.catbox.moe"
        case .litterbox: return "litter.catbox.moe"
        case .filebin: return "filebin.net"
        case .uguu: return "uguu.se"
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
        case .filebin:
            return "filebin 临时保存 · 6 天后自动过期"
        case .uguu:
            return "uguu.se 临时保存 · 约 3 小时后自动过期（短时效 · 未验证国内可达）"
        }
    }

    public var shortExpiryLabel: String {
        switch self {
        case .catbox: return "永久 · 可能清理"
        case .litterbox: return "72 小时过期"
        case .filebin: return "6 天过期"
        case .uguu: return "约 3 小时过期"
        }
    }

    /// 除文件字段外的表单字段（filebin 为原始字节 POST，无表单）。
    public var formFields: [ShareFormField] {
        switch self {
        case .catbox:
            return [ShareFormField(name: "reqtype", value: "fileupload")]
        case .litterbox:
            return [ShareFormField(name: "reqtype", value: "fileupload"),
                    ShareFormField(name: "time", value: "72h")]
        case .filebin, .uguu:
            return []
        }
    }

    public var fileFieldName: String {
        switch self {
        case .uguu: return "files[]"
        case .catbox, .litterbox, .filebin: return "fileToUpload"
        }
    }

    /// 每次上传生成随机 multipart boundary（固定 boundary + 自家 UA 是 WAF
    /// 指纹特征之一，随机化后与浏览器/curl 的请求形态一致）。
    public static func makeMultipartBoundary() -> String {
        "----MiOSFlasherBoundary" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
}

/// 上传请求头策略（与下载请求严格分离）。
///
/// catbox / litterbox 的 WAF 会对非浏览器 User-Agent 直接重置 TLS 连接
/// （iOS 表现为「发生了 SSL 错误，无法建立与该服务器的安全连接」）；
/// 2026-12-21 实测：自家 UA 上传 catbox 被重置，浏览器 UA 立即成功。
/// 因此上传统一使用浏览器兼容 UA；下载则继续使用下载器 UA
/// （见 ThemeShareDownloadPolicy，filebin 对浏览器 UA 返回 HTML 落地页）。
public enum ThemeShareUploadPolicy {
    public static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    public static let acceptHeader = "*/*"
    public static let acceptLanguageHeader = "zh-CN,zh;q=0.9,en;q=0.8"

    public static func requestHeaders() -> [String: String] {
        ["User-Agent": userAgent,
         "Accept": acceptHeader,
         "Accept-Language": acceptLanguageHeader]
    }
}

/// 上传重试策略：服务端临时错误（507 存储不足 / 5xx）与传输层错误
/// （TLS 重置、连接中断、超时）自动重试一次（间隔数秒），仍失败再换线。
public enum ShareUploadRetryPolicy {
    public static let maxAttempts = 2
    public static let delaySeconds: UInt64 = 3
}

/// filebin.net 上传：POST https://filebin.net/{bin}/{filename}，body 为文件原始字节。
/// bin 由上传文件名确定性派生（`miosflasher-{slug}-{hash8}`），同主题重复分享落同一 bin。
/// 直链即上传 URL（下载时 302 跳 storage.filebin.net，接收端跟随重定向并校验 SHA-256）。
public enum FilebinUpload {
    public static let host = "filebin.net"
    public static let redirectHost = "storage.filebin.net"

    public static func binName(fileName: String) -> String {
        let stem = (fileName as NSString).deletingPathExtension
        let slug = ThemeShareNaming.slug(from: stem)
        return "miosflasher-\(slug)"
    }

    public static func uploadURL(fileName: String) -> URL {
        let safeName = ShareMultipartBuilder.sanitizeHeaderFileName(fileName)
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/\(binName(fileName: safeName))/\(safeName)"
        return components.url!
    }

    /// 直链与上传 URL 相同。
    public static func directURL(fileName: String) -> URL {
        uploadURL(fileName: fileName)
    }

    /// 解析 filebin 响应 JSON：要求 `file.bytes` 与上传字节数一致。
    public static func parseResponse(statusCode: Int,
                                     body: String,
                                     fileName: String,
                                     expectedBytes: Int) -> Result<URL, ShareUploadError> {
        guard statusCode == 200 || statusCode == 201 else {
            return .failure(.httpStatus(statusCode))
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyBody) }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any],
              let file = dict["file"] as? [String: Any],
              let bytes = (file["bytes"] as? NSNumber)?.intValue else {
            return .failure(.invalidResponse("filebin 响应不是预期的 JSON"))
        }
        guard bytes == expectedBytes else {
            return .failure(.invalidResponse("filebin 回报大小 \(bytes) 与上传 \(expectedBytes) 不一致"))
        }
        let url = directURL(fileName: fileName)
        guard url.host?.lowercased() == host else {
            return .failure(.wrongHost(expected: host, actual: url.host ?? ""))
        }
        return .success(url)
    }
}

/// uguu.se 上传：multipart POST 到 https://uguu.se/upload，文件字段 `files[]`。
/// 响应 JSON：`{"success":true,"files":[{"url":"https://h.uguu.se/…","size":N}]}`。
/// 文件约 3 小时后自动删除；国内可达性未验证，仅作短时效兜底。
public enum UguuUpload {
    public static func isUguuHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "uguu.se" || host.hasSuffix(".uguu.se")
    }

    public static func parseResponse(statusCode: Int,
                                     body: String,
                                     expectedBytes: Int) -> Result<URL, ShareUploadError> {
        guard statusCode == 200 || statusCode == 201 else {
            return .failure(.httpStatus(statusCode))
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyBody) }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            return .failure(.invalidResponse("uguu 响应不是预期的 JSON"))
        }
        if let success = dict["success"] as? Bool, !success {
            return .failure(.invalidResponse("uguu 返回 success=false"))
        }
        guard let files = dict["files"] as? [[String: Any]],
              let first = files.first,
              let rawURL = first["url"] as? String,
              let url = URL(string: rawURL) else {
            return .failure(.invalidResponse("uguu 响应缺少 files[0].url"))
        }
        guard url.scheme?.lowercased() == "https" else {
            return .failure(.insecureURL(rawURL))
        }
        guard isUguuHost(url.host) else {
            return .failure(.wrongHost(expected: "uguu.se", actual: url.host ?? ""))
        }
        if let size = (first["size"] as? NSNumber)?.intValue, size != expectedBytes {
            return .failure(.invalidResponse("uguu 回报大小 \(size) 与上传 \(expectedBytes) 不一致"))
        }
        return .success(url)
    }
}

/// 上传请求构造（纯函数，便于单测）：catbox/uguu 走 multipart，filebin 走原始字节。
public struct ShareUploadRequestSpec: Equatable, Sendable {
    public let url: URL
    public let contentType: String
    public let body: Data
}

public enum ShareUploadRequestBuilder {
    public static func spec(route: ShareRoute, fileName: String, data: Data) -> ShareUploadRequestSpec {
        switch route {
        case .catbox, .litterbox:
            let boundary = ShareRoute.makeMultipartBoundary()
            return ShareUploadRequestSpec(
                url: route.endpointURL,
                contentType: ShareMultipartBuilder.contentType(boundary: boundary),
                body: ShareMultipartBuilder.body(route: route, fileName: fileName, fileData: data, boundary: boundary))
        case .filebin:
            return ShareUploadRequestSpec(
                url: FilebinUpload.uploadURL(fileName: fileName),
                contentType: "application/octet-stream",
                body: data)
        case .uguu:
            let boundary = ShareRoute.makeMultipartBoundary()
            return ShareUploadRequestSpec(
                url: route.endpointURL,
                contentType: ShareMultipartBuilder.contentType(boundary: boundary),
                body: ShareMultipartBuilder.body(route: route, fileName: fileName, fileData: data, boundary: boundary))
        }
    }
}

/// 接收端下载主机策略：已知分享主机（含 filebin 重定向主机）显式放行；
/// 粘贴直链仍允许任意 HTTPS 主机（GitHub/jsDelivr 等），完整性由 SHA-256 硬校验兜底。
public enum ShareDownloadHostPolicy {
    public static let knownShareHosts: Set<String> = [
        "files.catbox.moe",
        "litter.catbox.moe",
        FilebinUpload.host,
        FilebinUpload.redirectHost,
        "uguu.se",
        "h.uguu.se"
    ]

    public static func isKnownShareHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return knownShareHosts.contains(host) || UguuUpload.isUguuHost(host)
    }

    /// filebin 直链形态校验：https://filebin.net/{bin}/{file}。
    public static func isValidFilebinDirectURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == FilebinUpload.host,
              url.user == nil, url.password == nil else { return false }
        let parts = url.path.split(separator: "/")
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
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
        let boundary = boundary ?? ShareRoute.makeMultipartBoundary()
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
        case .httpStatus(let status): return "服务异常（HTTP \(status)）"
        case .emptyBody: return "服务器返回空响应"
        case .invalidResponse(let preview):
            return preview.isEmpty ? "响应不是有效的 HTTPS 直链" : "响应不是有效的 HTTPS 直链（\(preview)）"
        case .insecureURL(let raw): return "返回的链接不是 HTTPS（\(raw)）"
        case .wrongHost(let expected, let actual): return "返回链接域名不匹配（期望 \(expected)，实际 \(actual)）"
        case .cancelled: return "已取消"
        case .transport(let reason): return "网络错误: \(reason)"
        }
    }

    /// 是否值得在同一线路自动重试一次：服务端临时错误与传输层错误重试，
    /// 响应校验类错误（链接域名/格式不对）重试无意义，直接换线。
    public var isRetryable: Bool {
        switch self {
        case .httpStatus(let status):
            return status == 507 || (500...504).contains(status) || status == 429
        case .transport:
            return true
        case .emptyBody, .invalidResponse, .insecureURL, .wrongHost, .cancelled:
            return false
        }
    }

    /// 带线路上下文的失败文案（build35）：如「catbox 服务异常（HTTP 500），已自动切换下一线路」。
    public func message(route: ShareRoute, willFallback: Bool) -> String {
        let base: String
        switch self {
        case .httpStatus(let status) where status == 507:
            base = "\(route.shortTitle) 服务端存储不足（HTTP 507）"
        case .httpStatus(let status):
            base = "\(route.shortTitle) 服务异常（HTTP \(status)）"
        case .transport(let reason):
            base = "\(route.shortTitle) 网络错误: \(reason)"
        default:
            base = "\(route.shortTitle) 上传失败：\(message)"
        }
        return willFallback ? "\(base)，已自动切换下一线路" : base
    }
}

/// 上传响应校验：必须 HTTP 200，且正文是匹配线路域名的 HTTPS 直链。
/// HTML / 错误提示 / 多行文本一律视为失败。
public enum ShareUploadResponse {
    /// 线路感知校验：filebin 解析 JSON 并核对字节数；catbox 校验单行 HTTPS 直链。
    public static func validate(route: ShareRoute,
                                statusCode: Int,
                                body: String,
                                fileName: String,
                                expectedBytes: Int) -> Result<URL, ShareUploadError> {
        switch route {
        case .uguu:
            return UguuUpload.parseResponse(statusCode: statusCode, body: body, expectedBytes: expectedBytes)
        case .filebin:
            return FilebinUpload.parseResponse(statusCode: statusCode,
                                               body: body,
                                               fileName: fileName,
                                               expectedBytes: expectedBytes)
        case .catbox, .litterbox:
            return validate(route: route, statusCode: statusCode, body: body)
        }
    }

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
