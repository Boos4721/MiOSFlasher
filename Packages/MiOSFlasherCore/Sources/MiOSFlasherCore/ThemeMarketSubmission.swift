import Foundation

/// 社区投稿市场（build60）：App 内一键投稿到 Cloudflare Worker，与仓库 `themes/` 市场并存合并展示。
public enum CommunityMarketEndpoint {
    /// 社区投稿 Worker 种子地址（build70）：workers.dev 国内经常连不上，主域名改 market.kto.cc.cd，其余为备用。
    public static let seedBaseURLStrings = [
        "https://market.kto.cc.cd",
        "https://market.boos.lat",
        "https://market.aibo.lol",
        "https://market.boos6.cc.cd",
        "https://ntm-theme-market.boos6.workers.dev",
    ]
    public static let defaultWorkerBaseURLString = seedBaseURLStrings[0]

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

    public static func configURL(base: URL) -> URL {
        base.appendingPathComponent("config.json")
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
        // 投稿 slug 要写回包头 20 字节字段，上限 19（市场索引解析仍接受 ≤64 的既有条目，见 ThemeMarketSlug）。
        if !ThemeMarketSlug.isValid(slug) || slug.count > NtmPackage.maxSlugLength {
            return "slug 只能是大小写字母、数字、下划线与连字符（≤\(NtmPackage.maxSlugLength)），请修改"
        }
        if name.count > 64 { return "主题名称不能超过 64 字" }
        if author.count > 64 { return "作者不能超过 64 字" }
        if description.count > 500 { return "简介不能超过 500 字" }
        if version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写版本号"
        }
        if version.count > 32 { return "版本号不能超过 32 字" }
        if firmware.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "固件版本未知，无法投稿"
        }
        if !originalDeclared {
            return "请先勾选原创声明"
        }
        return nil
    }

    /// 批量投稿预检：同批 slug 重复（不分大小写）时服务端只会收第一个，其余吃 409；
    /// 返回重复的 slug 小写集合，调用方应在渲染预览/上传前就把重复项标失败。
    public static func duplicateSlugs(in slugs: [String]) -> Set<String> {
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for slug in slugs {
            let key = slug.lowercased()
            if !seen.insert(key).inserted { duplicates.insert(key) }
        }
        return duplicates
    }

    /// 从包内 slug / 文件名派生合法 slug（投稿页预填，用户可改）：包内 slug 已合法时原样保留（含大写与连字符）；合法但超包头上限 19 的（文件名派生）截断 19 并去尾部下划线/连字符；否则小写、非法字符转…
    public static func derivedSlug(packageSlug: String?, fileName: String) -> String {
        let candidates = [packageSlug, fileName.replacingOccurrences(of: ".ntm", with: "")]
        for candidate in candidates {
            guard let candidate else { continue }
            if ThemeMarketSlug.isValid(candidate) {
                var slug = String(candidate.prefix(NtmPackage.maxSlugLength))
                while slug.hasSuffix("_") || slug.hasSuffix("-") { slug.removeLast() }
                if ThemeMarketSlug.isValid(slug) { return slug }
                continue
            }
            var slug = ""
            for scalar in candidate.lowercased().unicodeScalars {
                if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
                    slug.unicodeScalars.append(scalar)
                } else if !slug.isEmpty, !slug.hasSuffix("_") {
                    slug.append("_")
                }
            }
            while slug.hasSuffix("_") { slug.removeLast() }
            if slug.count > NtmPackage.maxSlugLength {
                slug = String(slug.prefix(NtmPackage.maxSlugLength))
            }
            while slug.hasSuffix("_") { slug.removeLast() }
            if ThemeMarketSlug.isValid(slug) { return slug }
        }
        return "community_theme"
    }
}

/// 投稿页切换主题时的名称/作者预填（build61）。
public struct ThemeMarketSubmitPrefill: Equatable, Sendable {
    public let name: String
    public let author: String
    public let description: String
    public let version: String

    public init(name: String, author: String,
                description: String = "", version: String = "1.0") {
        self.name = name
        self.author = author
        self.description = description
        self.version = version
    }

    public static func resolve(selectedDisplayName: String,
                               selectedSlug: String?,
                               selectedFileName: String,
                               marketEntries: [ThemeMarketEntry],
                               rememberedAuthor: String) -> ThemeMarketSubmitPrefill {
        let slug = selectedSlug?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // slug 优先；包内 slug 与市场条目不一致时不许按文件名串到别的主题（同名文件不同包会冒用他人署名）。
        let match = slug.isEmpty
            ? marketEntries.first { $0.fileName == selectedFileName }
            : marketEntries.first { $0.id == slug }
        let marketAuthor = match?.author.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // 简介/版本同样不残留：市场有同名条目时跟随其值（更新投稿），否则清空简介、版本回 1.0 重新填。
        let marketDescription = match?.description
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let marketVersion = match?.version
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ThemeMarketSubmitPrefill(
            name: selectedDisplayName,
            author: marketAuthor.isEmpty ? rememberedAuthor : marketAuthor,
            description: marketDescription,
            version: marketVersion.isEmpty ? "1.0" : marketVersion)
    }
}

/// multipart/form-data 构造（纯函数）：文本字段 + theme/preview 两个文件。
public enum ThemeMarketSubmissionMultipart {
    /// 文件名进 Content-Disposition 前去掉引号/换行（build61），否则含 `"` 的 .ntm 文件名会拼坏 multipart 头。
    static func sanitizedFileName(_ fileName: String) -> String {
        let cleaned = fileName.unicodeScalars.filter {
            $0 != "\"" && $0.value >= 0x20 && $0.value != 0x7F
        }
        let result = String(String.UnicodeScalarView(cleaned))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? "theme.ntm" : result
    }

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
            append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(Self.sanitizedFileName(fileName))\"\r\n")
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
    /// Worker 明确返回的 ok；非 JSON 响应（如 200 挑战页）为 nil，调用方必须当失败，不能只看 HTTP 2xx 报假成功（build61）。
    public let ok: Bool?
    public let id: String?
    public let status: String?
    public let message: String?
    public let manageToken: String?

    public init(id: String?, status: String?, message: String?, manageToken: String?,
                ok: Bool? = nil) {
        self.ok = ok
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
            manageToken: text(["ownerToken", "manageToken", "managementToken"]),
            ok: json["ok"] as? Bool)
    }
}
