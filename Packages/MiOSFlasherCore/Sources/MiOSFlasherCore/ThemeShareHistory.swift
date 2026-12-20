import Foundation

/// 「最近分享」历史条目：主题名、线路、直链、SHA-256、时间与有效期说明。
public struct ShareHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public static let directExpiryNote = "粘贴直链（自行托管，请确认长期可用）"

    public let id: UUID
    public let themeName: String
    public let route: ShareRoute?
    public let url: String
    public let sha256: String?
    public let createdAt: Date
    public let expiryNote: String

    public init(id: UUID = UUID(),
                themeName: String,
                route: ShareRoute?,
                url: String,
                sha256: String?,
                createdAt: Date,
                expiryNote: String) {
        self.id = id
        self.themeName = themeName
        self.route = route
        self.url = url
        self.sha256 = sha256
        self.createdAt = createdAt
        self.expiryNote = expiryNote
    }

    public static func make(themeName: String,
                            route: ShareRoute?,
                            url: URL,
                            sha256: String?,
                            at date: Date = Date()) -> ShareHistoryEntry {
        ShareHistoryEntry(themeName: themeName,
                          route: route,
                          url: url.absoluteString,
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
        ThemeShareLink.make(urlString: url, sha256: sha256, name: themeName)
    }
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
