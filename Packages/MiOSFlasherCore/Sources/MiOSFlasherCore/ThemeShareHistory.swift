import Foundation

/// 「最近分享」历史条目：主题名、线路、直链、SHA-256、时间与有效期说明。
public struct ShareHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public static let directExpiryNote = "粘贴直链（自行托管，请确认长期可用）"

    public let id: UUID
    public let themeName: String
    public let route: ShareRoute?
    public let url: String
    /// 备用下载链（冗余上传的第二条链 / jsDelivr 镜像）；旧记录解码为 []。
    public let altURLs: [String]
    public let sha256: String?
    public let createdAt: Date
    public let expiryNote: String

    public init(id: UUID = UUID(),
                themeName: String,
                route: ShareRoute?,
                url: String,
                altURLs: [String] = [],
                sha256: String?,
                createdAt: Date,
                expiryNote: String) {
        self.id = id
        self.themeName = themeName
        self.route = route
        self.url = url
        self.altURLs = altURLs
        self.sha256 = sha256
        self.createdAt = createdAt
        self.expiryNote = expiryNote
    }

    private enum CodingKeys: String, CodingKey {
        case id, themeName, route, url, altURLs, sha256, createdAt, expiryNote
    }

    /// 容忍历史线路 rawValue（build35 已移除 litterbox/0x0.st）：未知线路解码为 nil，
    /// 条目本身（直链/SHA/有效期说明）保留，不因旧线路让整表历史丢失。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        themeName = try container.decode(String.self, forKey: .themeName)
        let rawRoute = try container.decodeIfPresent(String.self, forKey: .route)
        route = rawRoute.flatMap { ShareRoute(rawValue: $0) }
        url = try container.decode(String.self, forKey: .url)
        altURLs = try container.decodeIfPresent([String].self, forKey: .altURLs) ?? []
        sha256 = try container.decodeIfPresent(String.self, forKey: .sha256)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        expiryNote = try container.decode(String.self, forKey: .expiryNote)
    }

    public static func make(themeName: String,
                            route: ShareRoute?,
                            url: URL,
                            altURLs: [URL] = [],
                            sha256: String?,
                            at date: Date = Date()) -> ShareHistoryEntry {
        ShareHistoryEntry(themeName: themeName,
                          route: route,
                          url: url.absoluteString,
                          altURLs: altURLs.map(\.absoluteString),
                          sha256: sha256.flatMap { ThemeShareDigest.normalize($0) } ?? sha256,
                          createdAt: date,
                          expiryNote: route?.expiryNote ?? directExpiryNote)
    }

    public var routeLabel: String {
        route?.shortTitle ?? "粘贴直链"
    }

    public var shortSHA256: String? {
        sha256.map { String($0.prefix(12)) }
    }

    public var directURL: URL? {
        URL(string: url)
    }

    public var deepLink: String? {
        ThemeShareLink.make(urlString: url, sha256: sha256, name: themeName,
                            altURLs: altURLs.compactMap { URL(string: $0) })
    }

    public var altCount: Int { altURLs.count }
}

/// 本地持久化的「最近分享」列表：最多 50 条，按时间倒序。
public struct ShareHistoryStore {
    public static let storageKey = "mios.shareHistory"
    public static let maxEntries = 50

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> [ShareHistoryEntry] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let entries = try? JSONDecoder().decode([ShareHistoryEntry].self, from: data) else {
            return []
        }
        return Array(sorted(entries).prefix(Self.maxEntries))
    }

    @discardableResult
    public func add(_ entry: ShareHistoryEntry) -> [ShareHistoryEntry] {
        var entries = load()
        entries.append(entry)
        entries = Array(sorted(entries).prefix(Self.maxEntries))
        save(entries)
        return entries
    }

    @discardableResult
    public func remove(id: UUID) -> [ShareHistoryEntry] {
        var entries = load()
        entries.removeAll { $0.id == id }
        save(entries)
        return entries
    }

    public func clear() {
        defaults.removeObject(forKey: Self.storageKey)
    }

    private func sorted(_ entries: [ShareHistoryEntry]) -> [ShareHistoryEntry] {
        entries.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private func save(_ entries: [ShareHistoryEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
