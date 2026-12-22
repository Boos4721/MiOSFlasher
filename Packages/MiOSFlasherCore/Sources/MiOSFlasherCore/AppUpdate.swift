import Foundation

/// 应用内更新检查的纯逻辑：发布 tag 解析、Release JSON 解析、强制更新标记、
/// SHA-256 摘要校验与提示策略。网络与界面留在 App 层。
public struct ParsedReleaseTag: Equatable, Sendable {
    public let versionName: String
    public let build: Int

    public init(versionName: String, build: Int) {
        self.versionName = versionName
        self.build = build
    }

    /// 规范化 tag，形如 `v<upstream>-build<N>`。
    public var canonicalTag: String { "v\(versionName)-build\(build)" }

    public var assetName: String {
        AppUpdateEndpoint.assetName(versionName: versionName, build: build)
    }

    public var releasePageURL: URL {
        AppUpdateEndpoint.releasePageURL(tag: canonicalTag)
    }

    public var downloadURL: URL {
        AppUpdateEndpoint.assetURL(tag: canonicalTag, assetName: assetName)
    }
}

/// 发布说明里的强制更新标记。
///
/// 约定（写入 README 的 Release 说明）：
/// - 单独一行 `min-build: N`（可写成列表项 / 加粗 / 行内代码）表示 build < N 的客户端强制更新；
/// - 单独一行 `[force]` 表示该 Release 对低于它的所有版本强制更新（等价于 `min-build: <本版本 build>`）；
/// - 单独一行 `min-version: <版本号>-build<N>` 表示低于该「版本号+build」的客户端强制更新
///   （build 号跨上游版本重新计数，只比 build 会漏掉旧版本线 build 号更大的旧版）；
/// - 多者同时出现时取较大值。
public struct AppReleaseMarkers: Equatable, Sendable {
    public let minimumBuild: Int?
    public let hasForceFlag: Bool
    /// `min-version:` 标记的最低版本号（点分数字），无则 nil。
    public let minimumVersionName: String?
    /// `min-version:` 标记的最低 build（裸版本号时为 0）。
    public let minimumVersionBuild: Int

    public init(minimumBuild: Int?, hasForceFlag: Bool,
                minimumVersionName: String? = nil, minimumVersionBuild: Int = 0) {
        self.minimumBuild = minimumBuild
        self.hasForceFlag = hasForceFlag
        self.minimumVersionName = minimumVersionName
        self.minimumVersionBuild = minimumVersionBuild
    }

    public static let none = AppReleaseMarkers(minimumBuild: nil, hasForceFlag: false)

    /// 针对指定最新 build 的生效最低版本号。
    public func effectiveMinimumBuild(latestBuild: Int) -> Int {
        let explicit = minimumBuild ?? 0
        let forced = hasForceFlag ? latestBuild : 0
        return Swift.max(explicit, forced)
    }

    public static func parse(_ notes: String) -> AppReleaseMarkers {
        var minimum: Int?
        var forced = false
        var minVersionName: String?
        var minVersionBuild = 0
        for rawLine in notes.components(separatedBy: .newlines) {
            let line = normalizeLine(rawLine)
            guard !line.isEmpty else { continue }
            let lower = line.lowercased()
            if lower.contains("[force]") {
                forced = true
            }
            if let value = parseMinBuild(lower) {
                minimum = Swift.max(minimum ?? 0, value)
            }
            if let value = parseMinVersion(lower) {
                let order = minVersionName.map {
                    AppUpdateInfo.compareVersionNames(value.name, $0)
                } ?? 1
                if order > 0 || (order == 0 && value.build > minVersionBuild) {
                    minVersionName = value.name
                    minVersionBuild = value.build
                }
            }
        }
        return AppReleaseMarkers(minimumBuild: minimum, hasForceFlag: forced,
                                 minimumVersionName: minVersionName,
                                 minimumVersionBuild: minVersionBuild)
    }

    /// 解析 `min-version: <版本号>-build<N>` / `min-version: <版本号>`（行首，冒号可全角）。
    private static func parseMinVersion(_ line: String) -> (name: String, build: Int)? {
        guard line.hasPrefix("min-version") else { return nil }
        var rest = line.dropFirst("min-version".count)
        rest = rest.drop(while: { $0 == " " || $0 == "\t" })
        guard let colon = rest.first, colon == ":" || colon == "：" else { return nil }
        var token = String(rest.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        if token.hasPrefix("v") { token.removeFirst() }
        if let range = token.range(of: "-build") {
            let name = String(token[..<range.lowerBound])
            let buildText = String(token[range.upperBound...])
            guard AppUpdateReleaseParser.isValidVersion(name),
                  !buildText.isEmpty, buildText.count <= 9,
                  buildText.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let build = Int(buildText) else { return nil }
            return (name, build)
        }
        guard AppUpdateReleaseParser.isValidVersion(token) else { return nil }
        return (token, 0)
    }

    /// 去掉 markdown 列表符号、引用、标题、强调与行内代码包裹，便于识别标记行。
    static func normalizeLine(_ raw: String) -> String {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let leading: Set<Character> = ["#", ">", "*", "-", "+", "•", "\t", " "]
        while let first = line.first, leading.contains(first) {
            line.removeFirst()
        }
        let trailing: Set<Character> = ["*", "_", "`", " ", "\t"]
        while let last = line.last, trailing.contains(last) {
            line.removeLast()
        }
        if line.hasPrefix("`") { line.removeFirst() }
        return line.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseMinBuild(_ line: String) -> Int? {
        guard line.hasPrefix("min-build") else { return nil }
        var rest = line.dropFirst("min-build".count)
        rest = rest.drop(while: { $0 == " " || $0 == "\t" })
        guard let colon = rest.first, colon == ":" || colon == "：" else { return nil }
        let digits = rest.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(digits), value >= 0 else { return nil }
        return value
    }

    /// 一行是否是标记行（供摘要过滤）。
    static func isMarkerLine(_ raw: String) -> Bool {
        let line = normalizeLine(raw)
        guard !line.isEmpty else { return false }
        let lower = line.lowercased()
        return lower.contains("[force]") || parseMinBuild(lower) != nil || parseMinVersion(lower) != nil
    }
}

/// 发布说明摘要：取前若干条可读行，跳过标记行、表格与分隔线，去掉标题 `#`。
public enum AppUpdateNotes {
    public static let summaryLineLimit = 6

    public static func summary(_ notes: String, maxLines: Int = summaryLineLimit) -> String {
        guard maxLines > 0 else { return "" }
        var result: [String] = []
        for rawLine in notes.components(separatedBy: .newlines) {
            guard result.count < maxLines else { break }
            if AppReleaseMarkers.isMarkerLine(rawLine) { continue }
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("|") { continue }
            if isRule(trimmed) { continue }
            var line = trimmed
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            result.append(line)
        }
        return result.joined(separator: "\n")
    }

    private static func isRule(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" || $0 == "*" || $0 == "_" || $0 == "=" }
    }
}

/// SHA-256 摘要来源：update.json 清单 / GitHub API asset digest / 无摘要。
public enum AppUpdateDigestSource: String, Equatable, Sendable {
    case manifest
    case api
    case none
}

/// 防倒卖启动弹窗：新版内置兜底文案；远程 update.json 的 `announcement`
/// 可热更新文案（旧版无此字段解析，靠更新弹窗 releaseNotes 首行同文案触达）。
public enum AntiResaleNotice {
    public static let title = "闲鱼倒卖狗死全家"
    public static let body = "本软件免费开源，禁止倒卖。闲鱼倒卖狗死全家。"
    /// 远程公告清洗：去空白、限长，空则回退内置文案。
    public static func resolved(remote: String?) -> String {
        let text = (remote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return body }
        return String(text.prefix(500))
    }
}

public struct AppUpdateInfo: Equatable, Sendable {
    public let versionName: String
    public let versionCode: Int
    public let tag: String
    public let releaseNotes: String
    public let assetName: String
    public let downloadURL: URL
    public let assetSize: Int?
    public let digest: String?
    public let digestSource: AppUpdateDigestSource
    public let releasePageURL: URL?
    /// 生效的最低版本号（已合并 `[force]` 与清单 `minBuild` / `forceUpdate` 语义）。
    public let minimumBuild: Int
    /// 清单显式声明强制更新时为 true。
    public let forceUpdateFlag: Bool
    /// 生效的最低版本号（update.json `minVersionName` / 说明 `min-version:` /
    /// `[force]` 合并后的最大值）；nil 表示只按 build 比较。
    public let minimumVersionName: String?
    /// 生效的最低版本号对应的 build。
    public let minimumVersionBuild: Int
    /// 远程公告（update.json `announcement`），无则 nil 用内置兜底。
    public let announcement: String?

    public init(versionName: String,
                versionCode: Int,
                tag: String,
                releaseNotes: String,
                assetName: String,
                downloadURL: URL,
                assetSize: Int? = nil,
                digest: String? = nil,
                releasePageURL: URL? = nil,
                digestSource: AppUpdateDigestSource? = nil,
                manifestMinBuild: Int? = nil,
                manifestForceUpdate: Bool = false,
                announcement: String? = nil,
                manifestMinVersionName: String? = nil,
                manifestMinVersionBuild: Int = 0) {
        self.versionName = versionName
        self.versionCode = versionCode
        self.tag = tag
        self.releaseNotes = releaseNotes
        self.assetName = assetName
        self.downloadURL = downloadURL
        self.assetSize = assetSize
        let normalizedDigest = AppUpdateDigest.normalize(digest)
        self.digest = normalizedDigest
        if let digestSource = digestSource {
            self.digestSource = digestSource
        } else {
            self.digestSource = normalizedDigest == nil ? .none : .api
        }
        self.releasePageURL = releasePageURL
        let markers = AppReleaseMarkers.parse(releaseNotes)
        let notesMinimum = markers.effectiveMinimumBuild(latestBuild: versionCode)
        let explicitMin = Swift.max(0, manifestMinBuild ?? 0)
        let forcedByManifest = manifestForceUpdate || markers.hasForceFlag
        let manifestMinimum = forcedByManifest ? Swift.max(versionCode, explicitMin) : explicitMin
        self.minimumBuild = Swift.max(notesMinimum, manifestMinimum)
        self.forceUpdateFlag = manifestForceUpdate || markers.hasForceFlag
        // 最低版本取各来源最大值：清单 minVersion、说明 min-version、[force]/forceUpdate（=本版本）。
        var candidates: [(name: String, build: Int)] = []
        if let manifestMinVersionName,
           AppUpdateReleaseParser.isValidVersion(manifestMinVersionName) {
            candidates.append((manifestMinVersionName, Swift.max(0, manifestMinVersionBuild)))
        }
        if let markerName = markers.minimumVersionName {
            candidates.append((markerName, markers.minimumVersionBuild))
        }
        if self.forceUpdateFlag {
            candidates.append((versionName, versionCode))
        }
        let best = candidates.max { lhs, rhs in
            let order = Self.compareVersionNames(lhs.name, rhs.name)
            return order != 0 ? order < 0 : lhs.build < rhs.build
        }
        self.minimumVersionName = best?.name
        self.minimumVersionBuild = best?.build ?? 0
        let ann = announcement?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.announcement = (ann?.isEmpty == false) ? String(ann!.prefix(500)) : nil
    }

    /// 发布是否提供可校验的 SHA-256 摘要。
    public var hasDigest: Bool { digest != nil }
    /// 下载完成后需要二次确认「无法校验完整性」。
    public var requiresIntegrityConfirmation: Bool { digest == nil }

    public init(tag: ParsedReleaseTag, releaseNotes: String = "") {
        self.init(versionName: tag.versionName,
                  versionCode: tag.build,
                  tag: tag.canonicalTag,
                  releaseNotes: releaseNotes,
                  assetName: tag.assetName,
                  downloadURL: tag.downloadURL,
                  releasePageURL: tag.releasePageURL)
    }

    public var displayVersion: String { "\(versionName) (build \(versionCode))" }
    public var notesSummary: String { AppUpdateNotes.summary(releaseNotes) }

    /// 版本比较先比 versionName 再比 build：新版起 build 号按上游版本
    /// 重新计数，仅比 build 会漏掉跨版本更新。未提供 currentVersion 时退回旧语义。
    public func updateAvailable(currentBuild: Int, currentVersion: String? = nil) -> Bool {
        if let currentVersion {
            let order = Self.compareVersionNames(versionName, currentVersion)
            if order != 0 { return order > 0 }
        }
        return versionCode > currentBuild
    }

    /// 点分数字版本比较：返回 1 / 0 / -1（lhs 大于 / 等于 / 小于 rhs）。
    public static func compareVersionNames(_ lhs: String, _ rhs: String) -> Int {
        let l = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let r = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(l.count, r.count) {
            let a = i < l.count ? l[i] : 0
            let b = i < r.count ? r[i] : 0
            if a != b { return a > b ? 1 : -1 }
        }
        return 0
    }
    public func isForceUpdate(currentBuild: Int) -> Bool { minimumBuild > currentBuild }

    /// 版本感知的强制更新判定：当前「版本号+build」低于最低版本即强制。
    /// 旧版本线 build 号可能更大，只比 build 会漏判。
    public func isForceUpdate(currentBuild: Int, currentVersion: String?) -> Bool {
        if let minimumVersionName, let currentVersion {
            let order = Self.compareVersionNames(currentVersion, minimumVersionName)
            if order != 0 { return order < 0 }
            return currentBuild < minimumVersionBuild
        }
        return isForceUpdate(currentBuild: currentBuild)
    }

    /// 最低版本展示文案（版本号 + build）；无最低版本号时退回 `build N`。
    public var minimumVersionDisplay: String {
        if let minimumVersionName {
            return minimumVersionBuild > 0
                ? "\(minimumVersionName) build \(minimumVersionBuild)"
                : minimumVersionName
        }
        return "build \(minimumBuild)"
    }
}

/// 应用更新发布数据来源常量。
public enum AppUpdateEndpoint {
    public static let owner = "Boos4721"
    public static let repo = "MiOSFlasher"
    public static let assetPrefix = "MiOSFlasher"
    public static let assetSuffix = "-adhoc-hotspot.ipa"
    /// IPA 大小上限（与参考实现同量级：128 MiB）。
    public static let ipaMaxBytes = 128 * 1024 * 1024
    public static let releaseNotesLimit = 4000
    public static let maxJSONBytes = 1024 * 1024
    public static let manifestName = "update.json"

    public static let apiURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
    public static let latestRedirectURL = URL(string: "https://github.com/\(owner)/\(repo)/releases/latest")!

    public static let repoURL = URL(string: "https://github.com/\(owner)/\(repo)")!

    public static func assetName(versionName: String, build: Int) -> String {
        "\(assetPrefix)-\(versionName)-build\(build)\(assetSuffix)"
    }

    public static func releasePageURL(tag: String) -> URL {
        repoURL.appendingPathComponent("releases/tag").appendingPathComponent(tag)
    }

    public static func assetURL(tag: String, assetName: String) -> URL {
        repoURL.appendingPathComponent("releases/download")
            .appendingPathComponent(tag)
            .appendingPathComponent(assetName)
    }

    /// `update.json` 清单位于同一 release 下载目录，可走与 IPA 相同的线路回退。
    public static func manifestURL(tag: String) -> URL {
        assetURL(tag: tag, assetName: manifestName)
    }
}

/// `update.json` 中的单个资产条目。
public struct AppUpdateManifestAsset: Equatable, Sendable {
    public let name: String
    public let size: Int
    public let sha256: String
    public let downloadURL: URL

    public init(name: String, size: Int, sha256: String, downloadURL: URL) {
        self.name = name
        self.size = size
        self.sha256 = sha256
        self.downloadURL = downloadURL
    }
}

/// Release `update.json` 清单：版本信息、强制更新标记与两个 IPA 的 SHA-256。
public struct AppUpdateManifest: Equatable, Sendable {
    public let versionName: String
    public let versionCode: Int
    public let tag: String
    public let releaseNotes: String
    public let minBuild: Int
    public let forceUpdate: Bool
    public let assets: [AppUpdateManifestAsset]
    public let announcement: String?
    /// update.json `minVersionName`：低于此版本号强制更新（远程热配置）。
    public let minVersionName: String?
    /// update.json `minVersionBuild`：最低版本号对应的 build。
    public let minVersionBuild: Int

    public init(versionName: String,
                versionCode: Int,
                tag: String,
                releaseNotes: String,
                minBuild: Int,
                forceUpdate: Bool,
                assets: [AppUpdateManifestAsset],
                announcement: String? = nil,
                minVersionName: String? = nil,
                minVersionBuild: Int = 0) {
        self.versionName = versionName
        self.versionCode = versionCode
        self.tag = tag
        self.releaseNotes = releaseNotes
        self.minBuild = minBuild
        self.forceUpdate = forceUpdate
        self.assets = assets
        self.announcement = announcement
        self.minVersionName = minVersionName
        self.minVersionBuild = minVersionBuild
    }

    /// 选择当前版本的偏好资产（adhoc-hotspot；遵循与 API 路径相同的命名规则）。
    public func preferredAsset(for parsedTag: ParsedReleaseTag) -> AppUpdateManifestAsset? {
        let expected = parsedTag.assetName
        if let exact = assets.first(where: { $0.name == expected }) { return exact }
        let buildToken = "build\(parsedTag.build)"
        return assets.first {
            $0.name.hasPrefix(AppUpdateEndpoint.assetPrefix + "-")
                && $0.name.hasSuffix(AppUpdateEndpoint.assetSuffix)
                && $0.name.contains(buildToken)
        }
    }

    /// 将清单转换为更新信息（摘要来源标记为 `.manifest`，强制更新字段生效）。
    public func updateInfo(for parsedTag: ParsedReleaseTag) -> AppUpdateInfo? {
        guard tag == parsedTag.canonicalTag,
              versionName == parsedTag.versionName,
              versionCode == parsedTag.build,
              let asset = preferredAsset(for: parsedTag) else { return nil }
        return AppUpdateInfo(versionName: versionName,
                             versionCode: versionCode,
                             tag: tag,
                             releaseNotes: releaseNotes,
                             assetName: asset.name,
                             downloadURL: asset.downloadURL,
                             assetSize: asset.size,
                             digest: asset.sha256,
                             releasePageURL: AppUpdateEndpoint.releasePageURL(tag: tag),
                             digestSource: .manifest,
                             manifestMinBuild: minBuild,
                             manifestForceUpdate: forceUpdate,
                             announcement: announcement,
                             manifestMinVersionName: minVersionName,
                             manifestMinVersionBuild: minVersionBuild)
    }
}

public enum AppUpdateReleaseParser {
    /// 解析 `v<upstream>-build<N>`（`v` 可省略）。版本段为点分数字，build 为正整数。
    public static func parseTag(_ raw: String) -> ParsedReleaseTag? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        guard let range = text.range(of: "-build") else { return nil }
        let version = String(text[..<range.lowerBound])
        let buildText = String(text[range.upperBound...])
        guard isValidVersion(version),
              !buildText.isEmpty, buildText.count <= 9,
              buildText.utf8.allSatisfy({ (48...57).contains($0) }),
              let build = Int(buildText), build >= 1 else { return nil }
        return ParsedReleaseTag(versionName: version, build: build)
    }

    static func isValidVersion(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 24 else { return false }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 6 && part.utf8.allSatisfy({ (48...57).contains($0) })
        }
    }

    /// 解析 GitHub Releases API `/releases/latest` 响应。
    public static func parseReleaseJSON(_ data: Data) -> AppUpdateInfo? {
        guard !data.isEmpty, data.count <= AppUpdateEndpoint.maxJSONBytes,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagString = json["tag_name"] as? String,
              let tag = parseTag(tagString) else { return nil }
        let notes = String((json["body"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(AppUpdateEndpoint.releaseNotesLimit))
        let assets = json["assets"] as? [[String: Any]] ?? []
        guard let asset = selectAsset(assets, tag: tag) else { return nil }
        let name = asset["name"] as? String ?? ""
        let expected = AppUpdateEndpoint.assetURL(tag: tag.canonicalTag, assetName: name)
        let download: URL
        if let urlString = asset["browser_download_url"] as? String,
           let url = URL(string: urlString),
           url == expected {
            download = url
        } else {
            download = expected
        }
        let sizeValue = (asset["size"] as? NSNumber)?.intValue
        let size = sizeValue.flatMap { $0 > 0 && $0 <= AppUpdateEndpoint.ipaMaxBytes ? $0 : nil }
        let digest = AppUpdateDigest.normalize(asset["digest"] as? String)
        let page = validatedHTTPSGitHubURL(json["html_url"] as? String)
        return AppUpdateInfo(versionName: tag.versionName,
                             versionCode: tag.build,
                             tag: tag.canonicalTag,
                             releaseNotes: notes,
                             assetName: name,
                             downloadURL: download,
                             assetSize: size,
                             digest: digest,
                             releasePageURL: page)
    }

    private static func selectAsset(_ assets: [[String: Any]], tag: ParsedReleaseTag) -> [String: Any]? {
        let entries: [(name: String, object: [String: Any])] = assets.compactMap { object in
            guard let name = object["name"] as? String,
                  !name.isEmpty, name.count <= 200,
                  !name.contains("/"), !name.contains("\\"),
                  name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return (name, object)
        }
        let expected = tag.assetName
        if let exact = entries.first(where: { $0.name == expected }) { return exact.object }
        let buildToken = "build\(tag.build)"
        return entries.first {
            $0.name.hasPrefix(AppUpdateEndpoint.assetPrefix + "-")
                && $0.name.hasSuffix(AppUpdateEndpoint.assetSuffix)
                && $0.name.contains(buildToken)
        }?.object
    }

    /// 从 `https://github.com/<owner>/<repo>/releases/tag/<tag>` 解析 tag。
    public static func parseRedirectURL(_ url: URL) -> ParsedReleaseTag? {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 5,
              parts[0].caseInsensitiveCompare(AppUpdateEndpoint.owner) == .orderedSame,
              parts[1].caseInsensitiveCompare(AppUpdateEndpoint.repo) == .orderedSame,
              parts[2].lowercased() == "releases",
              parts[3].lowercased() == "tag" else { return nil }
        return parseTag(parts[4])
    }

    public static func info(forTagRedirect url: URL) -> AppUpdateInfo? {
        guard let tag = parseRedirectURL(url) else { return nil }
        return AppUpdateInfo(tag: tag)
    }

    /// 解析 Release 资产 `update.json`。字段不合法（tag 不一致、缺少/非法
    /// SHA-256、资产大小越界或 downloadURL 被篡改）整体拒绝，回退 API 路径。
    public static func parseManifestJSON(_ data: Data) -> AppUpdateManifest? {
        guard !data.isEmpty, data.count <= AppUpdateEndpoint.maxJSONBytes,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let versionName = json["versionName"] as? String,
              isValidVersion(versionName),
              let versionCode = (json["versionCode"] as? NSNumber)?.intValue,
              versionCode >= 1, versionCode <= 999_999_999,
              let tagString = json["tag"] as? String,
              let parsedTag = parseTag(tagString),
              parsedTag.versionName == versionName,
              parsedTag.build == versionCode,
              tagString == parsedTag.canonicalTag else { return nil }
        let notesRaw = json["releaseNotes"] as? String ?? ""
        let notes = String(notesRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(AppUpdateEndpoint.releaseNotesLimit))
        let minBuildRaw = (json["minBuild"] as? NSNumber)?.intValue ?? 0
        guard minBuildRaw >= 0, minBuildRaw <= 999_999_999 else { return nil }
        let forceUpdate: Bool
        if let value = json["forceUpdate"] as? Bool {
            forceUpdate = value
        } else if let number = json["forceUpdate"] as? NSNumber {
            forceUpdate = number.boolValue
        } else if json["forceUpdate"] == nil {
            forceUpdate = false
        } else {
            return nil
        }
        guard let assetObjects = json["assets"] as? [[String: Any]], !assetObjects.isEmpty else { return nil }
        var assets: [AppUpdateManifestAsset] = []
        for object in assetObjects {
            guard let name = object["name"] as? String,
                  !name.isEmpty, name.count <= 200,
                  !name.contains("/"), !name.contains("\\"),
                  name.rangeOfCharacter(from: .controlCharacters) == nil,
                  name.lowercased().hasSuffix(".ipa"),
                  let size = (object["size"] as? NSNumber)?.intValue,
                  size > 0, size <= AppUpdateEndpoint.ipaMaxBytes,
                  let sha256 = AppUpdateDigest.normalize(object["sha256"] as? String),
                  let urlString = object["downloadURL"] as? String,
                  let url = URL(string: urlString),
                  url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == "github.com",
                  url == AppUpdateEndpoint.assetURL(tag: parsedTag.canonicalTag, assetName: name) else {
                return nil
            }
            assets.append(AppUpdateManifestAsset(name: name, size: size, sha256: sha256, downloadURL: url))
        }
        var minVersionName: String?
        var minVersionBuild = 0
        if let rawName = json["minVersionName"] as? String {
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidVersion(name) else { return nil }
            minVersionName = name
            let rawBuild = (json["minVersionBuild"] as? NSNumber)?.intValue ?? 0
            guard rawBuild >= 0, rawBuild <= 999_999_999 else { return nil }
            minVersionBuild = rawBuild
        } else if let raw = json["minVersionName"], !(raw is NSNull) {
            return nil
        }
        let announcementRaw = (json["announcement"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let announcement = (announcementRaw?.isEmpty == false)
            ? String(announcementRaw!.prefix(500)) : nil
        return AppUpdateManifest(versionName: versionName,
                                 versionCode: versionCode,
                                 tag: parsedTag.canonicalTag,
                                 releaseNotes: notes,
                                 minBuild: minBuildRaw,
                                 forceUpdate: forceUpdate,
                                 assets: assets,
                                 announcement: announcement,
                                 minVersionName: minVersionName,
                                 minVersionBuild: minVersionBuild)
    }

    /// 选择最终更新信息：清单有效且匹配 tag 时优先于 API 结果；否则回退 API 信息。
    public static func resolveUpdateInfo(tag: ParsedReleaseTag,
                                         manifest: AppUpdateManifest?,
                                         apiInfo: AppUpdateInfo?) -> AppUpdateInfo {
        if let manifestInfo = manifest?.updateInfo(for: tag) {
            return manifestInfo
        }
        if let apiInfo {
            return apiInfo
        }
        return AppUpdateInfo(tag: tag)
    }

    private static func validatedHTTPSGitHubURL(_ value: String?) -> URL? {
        guard let value, value.count <= 2048, let url = URL(string: value),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com" else { return nil }
        return url
    }
}

/// SHA-256 摘要校验（Release asset digest `sha256:<hex>`）。
public enum AppUpdateDigest {
    public enum Verification: Equatable, Sendable {
        case matched(sha256: String)
        case mismatched(expected: String, actual: String)
        case unverified(sha256: String)
    }

    /// 接受 `sha256:<64 hex>` 或裸 64 位 hex，统一小写；无效返回 nil。
    public static func normalize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("sha256:") { text.removeFirst("sha256:".count) }
        guard text.count == 64, text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        return text
    }

    public static func sha256Hex(of data: Data) -> String {
        Hex.encode(SHA256Hash.hash([UInt8](data)))
    }

    public static func verify(_ data: Data, expected: String?) -> Verification {
        let actual = sha256Hex(of: data)
        guard let expected = normalize(expected) else {
            return .unverified(sha256: actual)
        }
        guard actual == expected else {
            return .mismatched(expected: expected, actual: actual)
        }
        return .matched(sha256: actual)
    }

    /// 更新下载完整性判定：清单来源的摘要强制校验；无摘要必须二次确认。
    public enum IntegrityCheck: Equatable, Sendable {
        case matched(sha256: String)
        case mismatch(expected: String, actual: String)
        /// 缺少清单/API 摘要：不得静默通过，必须提示「无法校验完整性」并二次确认。
        case unverified(sha256: String, requiresConfirmation: Bool)
        /// 清单来源却缺少合法摘要（解析层已拦截，防御性拒绝）。
        case manifestDigestMissing(actual: String)
    }

    public static func check(_ data: Data, info: AppUpdateInfo) -> IntegrityCheck {
        let actual = sha256Hex(of: data)
        guard let expected = normalize(info.digest) else {
            if info.digestSource == .manifest {
                return .manifestDigestMissing(actual: actual)
            }
            return .unverified(sha256: actual, requiresConfirmation: true)
        }
        guard actual == expected else {
            return .mismatch(expected: expected, actual: actual)
        }
        return .matched(sha256: actual)
    }
}

/// 自动/手动检查结果是否应该弹窗提示。
public enum AppUpdatePromptPolicy: Equatable, Sendable {
    case none
    case optional
    case forced
}

/// App 更新偏好、缓存、忽略版本与上次检查时间（UserDefaults 持久化）。
/// 自动检查每次启动都会执行（不再使用 24 小时节流），仅受设置开关控制。
public struct AppUpdateStore {
    public static let autoCheckKey = "mios.appUpdate.autoCheck"
    public static let lastCheckKey = "mios.appUpdate.lastCheckAt"
    public static let ignoredBuildKey = "mios.appUpdate.ignoredBuild"
    public static let routeKey = "mios.appUpdate.downloadRoute"
    public static let cacheKey = "mios.appUpdate.cachedRelease"
    public static let cacheTimeKey = "mios.appUpdate.cachedAt"
    /// 缓存有效期：7 天（与 NinebotDebug 一致）。
    public static let cacheDuration: TimeInterval = 7 * 24 * 60 * 60

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var autoCheckEnabled: Bool {
        get {
            if defaults.object(forKey: Self.autoCheckKey) == nil { return true }
            return defaults.bool(forKey: Self.autoCheckKey)
        }
        nonmutating set { defaults.set(newValue, forKey: Self.autoCheckKey) }
    }

    public var lastCheckAt: Date? {
        let value = defaults.double(forKey: Self.lastCheckKey)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    public var ignoredBuild: Int? {
        let value = defaults.integer(forKey: Self.ignoredBuildKey)
        return value > 0 ? value : nil
    }

    public var preferredRoute: AppDownloadRoute {
        get {
            guard let raw = defaults.string(forKey: Self.routeKey),
                  let route = AppDownloadRoute(rawValue: raw) else { return .default }
            return route
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.routeKey) }
    }

    /// 启动检查策略：开启时每次启动都检查，不再按上次检查时间节流。
    public func shouldAutoCheck(now: Date = Date()) -> Bool {
        LaunchUpdatePolicy.shouldAutoCheck(autoCheckEnabled: autoCheckEnabled)
    }

    public func markChecked(at date: Date = Date()) {
        defaults.set(date.timeIntervalSince1970, forKey: Self.lastCheckKey)
    }

    public func ignore(build: Int) {
        guard build > 0 else { return }
        defaults.set(build, forKey: Self.ignoredBuildKey)
    }

    public func clearIgnored() {
        defaults.removeObject(forKey: Self.ignoredBuildKey)
    }

    public func saveCache(_ info: AppUpdateInfo, at date: Date = Date()) {
        let payload: [String: Any] = [
            "versionName": info.versionName,
            "versionCode": info.versionCode,
            "tag": info.tag,
            "releaseNotes": info.releaseNotes,
            "assetName": info.assetName,
            "downloadURL": info.downloadURL.absoluteString,
            "assetSize": info.assetSize ?? 0,
            "digest": info.digest ?? "",
            "digestSource": info.digestSource.rawValue,
            "manifestMinBuild": info.minimumBuild,
            "manifestForceUpdate": info.forceUpdateFlag,
            "releasePageURL": info.releasePageURL?.absoluteString ?? "",
            "announcement": info.announcement ?? "",
            "minVersionName": info.minimumVersionName ?? "",
            "minVersionBuild": info.minimumVersionBuild,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
            defaults.set(data, forKey: Self.cacheKey)
            defaults.set(date.timeIntervalSince1970, forKey: Self.cacheTimeKey)
        }
    }

    public func cachedInfo(now: Date = Date()) -> AppUpdateInfo? {
        let saved = defaults.double(forKey: Self.cacheTimeKey)
        guard saved > 0 else { return nil }
        let age = now.timeIntervalSince1970 - saved
        guard age >= 0, age <= Self.cacheDuration,
              let data = defaults.data(forKey: Self.cacheKey),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return decodeCache(json)
    }

    private func decodeCache(_ json: [String: Any]) -> AppUpdateInfo? {
        guard let versionName = json["versionName"] as? String,
              let versionCode = json["versionCode"] as? Int, versionCode > 0,
              let tag = json["tag"] as? String,
              let notes = json["releaseNotes"] as? String,
              let assetName = json["assetName"] as? String,
              let urlString = json["downloadURL"] as? String,
              let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com" else { return nil }
        let size = json["assetSize"] as? Int
        let digest = (json["digest"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let page = (json["releasePageURL"] as? String).flatMap { URL(string: $0) }
        let source = (json["digestSource"] as? String).flatMap { AppUpdateDigestSource(rawValue: $0) }
        return AppUpdateInfo(versionName: versionName,
                             versionCode: versionCode,
                             tag: tag,
                             releaseNotes: notes,
                             assetName: assetName,
                             downloadURL: url,
                             assetSize: size.flatMap { $0 > 0 ? $0 : nil },
                             digest: digest,
                             releasePageURL: page,
                             digestSource: source,
                             manifestMinBuild: json["manifestMinBuild"] as? Int,
                             manifestForceUpdate: (json["manifestForceUpdate"] as? NSNumber)?.boolValue ?? false,
                             announcement: (json["announcement"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                             manifestMinVersionName: (json["minVersionName"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                             manifestMinVersionBuild: (json["minVersionBuild"] as? NSNumber)?.intValue ?? 0)
    }

    public func promptPolicy(for info: AppUpdateInfo, currentBuild: Int,
                             currentVersion: String? = nil) -> AppUpdatePromptPolicy {
        guard info.updateAvailable(currentBuild: currentBuild, currentVersion: currentVersion) else { return .none }
        if info.isForceUpdate(currentBuild: currentBuild, currentVersion: currentVersion) { return .forced }
        // ignoredBuild 是旧版本线的 build 号；跨版本更新不被它压住。
        let crossVersion = currentVersion.map {
            AppUpdateInfo.compareVersionNames(info.versionName, $0) > 0
        } ?? false
        if !crossVersion, let ignored = ignoredBuild, info.versionCode <= ignored { return .none }
        return .optional
    }
}

/// 启动自动检查策略（App 更新与市场刷新共用语义）。
public enum LaunchUpdatePolicy {
    /// 每次启动都自动检查（已移除 24 小时节流）；仅受设置开关控制。
    public static func shouldAutoCheck(autoCheckEnabled: Bool) -> Bool {
        autoCheckEnabled
    }

    /// 自动检查失败必须静默（不弹窗）；仅手动检查才展示失败/缓存。
    public static func shouldSurfaceFailure(manual: Bool) -> Bool {
        manual
    }
}
