import Foundation

/// IPA 下载线路（参照 NinebotDebug `FirmwareDownloadRoute`）。
/// 代理线路只在原始 host 为 github.com / raw.githubusercontent.com 时改写：
/// `url = proxyBase + "/" + 原始 URL`。
public enum AppDownloadRoute: String, CaseIterable, Identifiable, Sendable {
    case github
    case ghProxyCom = "gh-proxy.com"
    case githubTbap = "github.tbap.top"
    case ghm = "ghm.078465.xyz"
    case ghProxyCDN = "cdn.gh-proxy.org"

    public static let `default`: Self = .ghProxyCom

    /// 可代理 api.github.com 的线路（实测 gh-proxy.com 与 cdn.gh-proxy.org 可用）。
    public static let apiProxyRoutes: [Self] = [.ghProxyCom, .ghProxyCDN]

    public var id: String { rawValue }
    public var title: String { self == .github ? "GitHub" : rawValue }
    public var isProxy: Bool { self != .github }
    public var supportsAPIProxy: Bool { Self.apiProxyRoutes.contains(self) }
    public var proxyBaseURL: String? { self == .github ? nil : "https://\(rawValue)" }

    public func url(for original: URL) -> URL {
        guard let base = proxyBaseURL,
              let host = original.host?.lowercased(),
              Self.proxiedHosts.contains(host) else { return original }
        return URL(string: base + "/" + original.absoluteString) ?? original
    }

    /// GitHub API 走代理 URL 形式；不支持的线路或非 api.github.com 返回 nil。
    public func apiURL(for original: URL) -> URL? {
        guard let base = proxyBaseURL, supportsAPIProxy,
              original.host?.lowercased() == "api.github.com" else { return nil }
        return URL(string: base + "/" + original.absoluteString)
    }

    /// 用户选择的线路优先，其余线路按定义顺序（`allCases`）兜底。
    public static func fallbackOrder(preferred: Self) -> [Self] {
        [preferred] + allCases.filter { $0 != preferred }
    }

    public static let proxiedHosts: Set<String> = ["github.com", "raw.githubusercontent.com"]
}

public struct AppDownloadProgress: Equatable, Sendable {
    public let route: AppDownloadRoute
    public let received: Int
    public let total: Int?
    public var verifying: Bool

    public init(route: AppDownloadRoute, received: Int, total: Int?, verifying: Bool = false) {
        self.route = route
        self.received = received
        self.total = total
        self.verifying = verifying
    }

    public var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return Swift.min(1, Swift.max(0, Double(received) / Double(total)))
    }
}

/// 更新下载的文件落盘位置（Documents/Updates，文件 App 可见）。
public enum AppUpdateFiles {
    public static let folderName = "Updates"
    public static let maxSavedFiles = 3

    public static func directory(documents: URL) -> URL {
        documents.appendingPathComponent(folderName, isDirectory: true)
    }

    public static func destination(for assetName: String, documents: URL) -> URL? {
        guard !assetName.isEmpty, assetName.count <= 200,
              !assetName.contains("/"), !assetName.contains("\\"),
              assetName.lowercased().hasSuffix(".ipa"),
              assetName.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return directory(documents: documents).appendingPathComponent(assetName)
    }

    /// 写盘前清理旧 IPA，仅保留最近 `maxSavedFiles` 个（含本次）。
    public static func prune(directory: URL, keeping keep: Int = maxSavedFiles, fileManager: FileManager = .default) {
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return }
        let ipas = names.filter { $0.lowercased().hasSuffix(".ipa") }.compactMap { name -> (String, Date)? in
            let url = directory.appendingPathComponent(name)
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (name, date)
        }.sorted { $0.1 == $1.1 ? $0.0 > $1.0 : $0.1 > $1.1 }
        for (name, _) in ipas.dropFirst(Swift.max(1, keep)) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}
