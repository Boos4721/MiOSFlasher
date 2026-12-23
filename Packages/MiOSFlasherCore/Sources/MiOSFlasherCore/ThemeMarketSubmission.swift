import Foundation

/// 社区投稿市场（build60）：App 内一键投稿到 Cloudflare Worker，
/// 与仓库 `themes/` 市场并存合并展示。旧分享节点（catbox / litterbox /
/// filebin / uguu + jsDelivr 镜像）与仓库市场 7 镜像竞速全部保留备用，
/// 投稿只是新增一条进市场的路，不替换任何现有节点。
///
/// 接口（后端 Worker 已上线，见 ~/workspace/theme-market/API对接说明.txt）：
/// - `GET  {base}/market/index.json`：与仓库索引同 schema 的
///   `{version:1, updatedAt, themes:[...]}`；条目可用相对路径
///   （相对 `{base}/market/` 解析），也可用绝对 `downloadUrl` /
///   `previewUrl`，备用下载链放 `altDownloadUrls`（或 `mirrors` /
///   `shareUrls`）数组，App 会与主链一起竞速下载、逐链校验。
/// - `POST {base}/market/submit`：multipart/form-data，字段
///   `theme`（.ntm 文件）、`preview`（854×480 PNG）、`name`、`author`、
///   `description`、`slug`（须与包内 slug 一致）、`version`、
///   `firmware`、`license`，更新已有 slug 时带 `ownerToken`
///   字段（或 `X-Owner-Token` 头）。sha256/crc32/size 服务端计算。
///   成功 201/200 返回 `{ok, created, entry, ownerToken（仅新建
///   返回一次）, indexUrl, downloadUrl, previewUrl}`，App 把
///   ownerToken 存入本机钥匙串；错误 `{ok:false,error,message}`。
public enum CommunityMarketEndpoint {
    /// 社区投稿 Worker 正式地址（2026-12-23 上线）。
    /// 投稿页高级设置里手动填写的地址优先于此常量（保存在本机）。
    public static let defaultWorkerBaseURLString =
        "https://ntm-theme-market.boos6.workers.dev"

    /// 规范化 Worker 基地址：必须 https、有 host；去掉尾斜杠与空白。
    public static func normalizedBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty else { return nil }
        components.scheme = "https"
        components.query = nil
        components.fragment = nil
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path
        return components.url
    }

    public static func indexURL(base: URL) -> URL {
        base.appendingPathComponent("market").appendingPathComponent("index.json")
    }

    public static func submitURL(base: URL) -> URL {
        base.appendingPathComponent("market").appendingPathComponent("submit")
    }
}

/// 一次投稿的表单数据（纯值，便于单测校验与 multipart 构造）。
public struct ThemeMarketSubmission: Equatable, Sendable {
    public var name: String
    public var author: String
    public var description: String
    public var slug: String
    public var version: String
    public var firmware: String
    public var license: String
    public var originalDeclared: Bool

    public init(name: String, author: String, description: String, slug: String,
                version: String = "1.0", firmware: String = "",
                license: String = "原创投稿", originalDeclared: Bool = false) {
        self.name = name
        self.author = author
        self.description = description
        self.slug = slug
        self.version = version
        self.firmware = firmware
        self.license = license
        self.originalDeclared = originalDeclared
    }

    /// 校验不通过时的人话原因；nil 表示可投稿。
    public var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写主题名称"
        }
        if author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写作者"
        }
        if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写主题简介"
        }
        if !ThemeMarketSlug.isValid(slug) {
            return "slug 只能是小写字母、数字与下划线（≤64），请修改"
        }
        if name.count > 64 { return "主题名称不能超过 64 字" }
        if author.count > 64 { return "作者不能超过 64 字" }
        if description.count > 500 { return "简介不能超过 500 字" }
        if version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写版本号"
        }
        if firmware.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "固件版本未知，无法投稿"
        }
        if !originalDeclared {
            return "请先勾选原创声明"
        }
        return nil
    }

    /// 从包内 slug / 文件名派生合法 slug：小写、非法字符转下划线、
    /// 合并连续下划线、去首尾下划线、截断 64；派生不出时用兜底名。
    public static func derivedSlug(packageSlug: String?, fileName: String) -> String {
        let candidates = [packageSlug, fileName.replacingOccurrences(of: ".ntm", with: "")]
        for candidate in candidates {
            guard let candidate else { continue }
            var slug = ""
            for scalar in candidate.lowercased().unicodeScalars {
                if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
                    slug.unicodeScalars.append(scalar)
                } else if !slug.isEmpty, !slug.hasSuffix("_") {
                    slug.append("_")
                }
            }
            while slug.hasSuffix("_") { slug.removeLast() }
            if slug.count > 64 { slug = String(slug.prefix(64)) }
            while slug.hasSuffix("_") { slug.removeLast() }
            if ThemeMarketSlug.isValid(slug) { return slug }
        }
        return "community_theme"
    }
}

/// multipart/form-data 构造（纯函数）：文本字段 + theme/preview 两个文件。
public enum ThemeMarketSubmissionMultipart {
    public static func contentType(boundary: String) -> String {
        "multipart/form-data; boundary=\(boundary)"
    }

    public static func body(submission: ThemeMarketSubmission,
                            themeFileName: String,
                            themeData: Data,
                            previewData: Data,
                            sha256: String,
                            ownerToken: String = "",
                            boundary: String) -> Data {
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }
        func field(_ name: String, _ value: String) {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append("\(value)\r\n")
        }
        func file(_ name: String, _ fileName: String, _ mime: String, _ data: Data) {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(fileName)\"\r\n")
            append("Content-Type: \(mime)\r\n\r\n")
            body.append(data)
            append("\r\n")
        }
        field("name", submission.name.trimmingCharacters(in: .whitespacesAndNewlines))
        field("author", submission.author.trimmingCharacters(in: .whitespacesAndNewlines))
        field("description", submission.description.trimmingCharacters(in: .whitespacesAndNewlines))
        field("slug", submission.slug)
        field("version", submission.version)
        field("firmware", submission.firmware)
        field("license", submission.license)
        field("sha256", sha256.lowercased())
        field("size", String(themeData.count))
        field("originalDeclaration", submission.originalDeclared ? "1" : "0")
        if !ownerToken.isEmpty { field("ownerToken", ownerToken) }
        file("theme", themeFileName, "application/octet-stream", themeData)
        file("preview", "preview.png", "image/png", previewData)
        append("--\(boundary)--\r\n")
        return body
    }
}

/// 投稿响应解析（容错）：后端字段命名未定稿前，常见别名都认。
public struct ThemeMarketSubmissionResponse: Equatable, Sendable {
    public let id: String?
    public let status: String?
    public let message: String?
    public let manageToken: String?

    public init(id: String?, status: String?, message: String?, manageToken: String?) {
        self.id = id
        self.status = status
        self.message = message
        self.manageToken = manageToken
    }

    public static func parse(_ data: Data) -> ThemeMarketSubmissionResponse {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ThemeMarketSubmissionResponse(id: nil, status: nil,
                                                 message: (text?.isEmpty == false) ? text : nil,
                                                 manageToken: nil)
        }
        func text(_ keys: [String]) -> String? {
            for key in keys {
                if let value = json[key] as? String {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            return nil
        }
        return ThemeMarketSubmissionResponse(
            id: text(["id", "slug"]),
            status: text(["status", "state"]),
            message: text(["message", "msg", "error"]),
            manageToken: text(["ownerToken", "manageToken", "managementToken", "token"]))
    }
}
