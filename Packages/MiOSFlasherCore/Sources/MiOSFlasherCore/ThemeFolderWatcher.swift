import Foundation

/// Cheap-ish content + metadata signature of a watched `.ntm` file. The
/// SHA-256 catches rewrites that preserve size/mtime; mtime catches rebuilds
/// even when this scan skipped hashing.
public struct ThemeFileFingerprint: Equatable, Sendable {
    public let size: Int
    public let modifiedAt: Date
    public let sha256: String

    public init(size: Int, modifiedAt: Date, sha256: String) {
        self.size = size
        self.modifiedAt = modifiedAt
        self.sha256 = sha256
    }

    public static func make(data: [UInt8], modifiedAt: Date) -> ThemeFileFingerprint {
        ThemeFileFingerprint(size: data.count,
                             modifiedAt: modifiedAt,
                             sha256: Hex.encode(SHA256Hash.hash(data)).lowercased())
    }
}

/// One `.ntm` file inside the watched build folder.
public struct WatchedThemeEntry: Identifiable, Equatable, Sendable {
    public let path: String
    public let fileName: String
    public let fingerprint: ThemeFileFingerprint
    public let validation: NtmValidation
    /// When a change was last observed (drives the 「更新 HH:mm」 badge).
    public var updatedAt: Date?

    public init(path: String,
                fileName: String,
                fingerprint: ThemeFileFingerprint,
                validation: NtmValidation,
                updatedAt: Date? = nil) {
        self.path = path
        self.fileName = fileName
        self.fingerprint = fingerprint
        self.validation = validation
        self.updatedAt = updatedAt
    }

    public var id: String { path }
    public var isValid: Bool { validation.isValid }
    public var packageInfo: ThemePackageInfo? { validation.packageInfo }
    public var displayName: String { validation.displayTitle(fallbackFileName: fileName) }
    public var failureReason: String? { validation.failureReason }
    public var size: Int { fingerprint.size }
    public var modifiedAt: Date { fingerprint.modifiedAt }

    public var updatedBadgeText: String? {
        guard let updatedAt = updatedAt else { return nil }
        return "更新 \(WatchedFolderState.updatedTimeLabel(updatedAt))"
    }

    /// Snapshot as a `ThemeFileEntry` so existing preview / import helpers
    /// (`ThemeFileLibrary`) can consume it unchanged.
    public var fileEntry: ThemeFileEntry {
        ThemeFileEntry(path: path,
                       fileName: fileName,
                       size: fingerprint.size,
                       modifiedAt: fingerprint.modifiedAt,
                       validation: validation)
    }
}

public struct WatchedThemeChange: Equatable, Sendable {
    public let path: String
    public let fileName: String
    public let previous: ThemeFileFingerprint?
    public let current: ThemeFileFingerprint
    public let detectedAt: Date

    public init(path: String,
                fileName: String,
                previous: ThemeFileFingerprint?,
                current: ThemeFileFingerprint,
                detectedAt: Date) {
        self.path = path
        self.fileName = fileName
        self.previous = previous
        self.current = current
        self.detectedAt = detectedAt
    }

    public var isNewFile: Bool { previous == nil }
    public var contentHashChanged: Bool { previous?.sha256 != current.sha256 }
    public var modifiedAtChanged: Bool { previous?.modifiedAt != current.modifiedAt }
}

/// Scan input for one `.ntm` file (built by the App layer after reading bytes).
public struct WatchedThemeScanItem: Equatable, Sendable {
    public let path: String
    public let fileName: String
    public let fingerprint: ThemeFileFingerprint
    public let validation: NtmValidation

    public init(path: String,
                fileName: String,
                fingerprint: ThemeFileFingerprint,
                validation: NtmValidation) {
        self.path = path
        self.fileName = fileName
        self.fingerprint = fingerprint
        self.validation = validation
    }
}

/// Pure, timer-free state of a watched build folder: turns scanner output
/// into entries + change events, and decides whether the simulator should
/// reload a currently-open file.
public struct WatchedFolderState: Equatable, Sendable {
    public let folderName: String?
    public private(set) var entries: [WatchedThemeEntry]

    public init(folderName: String? = nil, entries: [WatchedThemeEntry] = []) {
        self.folderName = folderName
        self.entries = entries
    }

    /// Change detection: mtime, size or content hash differing counts as a
    /// rebuild. Comparing hashes catches atomic writers that preserve mtime.
    public static func isChanged(previous: ThemeFileFingerprint?, current: ThemeFileFingerprint) -> Bool {
        guard let previous = previous else { return true }
        if previous.size != current.size { return true }
        if previous.modifiedAt != current.modifiedAt { return true }
        return previous.sha256 != current.sha256
    }

    /// Apply a fresh folder scan. Returns change events for modified / new
    /// files; `updatedAt` is stamped with `now` only for those, so the badge
    /// time survives subsequent unchanged polls. Removed files drop out.
    @discardableResult
    public mutating func applyScan(_ items: [WatchedThemeScanItem],
                                   now: Date = Date()) -> [WatchedThemeChange] {
        let previousByPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0) })
        var changes: [WatchedThemeChange] = []
        var next: [WatchedThemeEntry] = []
        let sorted = items.sorted { lhs, rhs in
            let l = lhs.fileName.lowercased(), r = rhs.fileName.lowercased()
            if l != r { return l < r }
            return lhs.path < rhs.path
        }
        for item in sorted {
            let previous = previousByPath[item.path]
            let changed = WatchedFolderState.isChanged(previous: previous?.fingerprint, current: item.fingerprint)
            let updatedAt: Date?
            if changed {
                updatedAt = now
                changes.append(WatchedThemeChange(path: item.path,
                                                  fileName: item.fileName,
                                                  previous: previous?.fingerprint,
                                                  current: item.fingerprint,
                                                  detectedAt: now))
            } else {
                updatedAt = previous?.updatedAt
            }
            next.append(WatchedThemeEntry(path: item.path,
                                          fileName: item.fileName,
                                          fingerprint: item.fingerprint,
                                          validation: item.validation,
                                          updatedAt: updatedAt))
        }
        entries = next
        return changes
    }

    /// The simulator should reload in place only when the changed file is the
    /// one currently open (same standardized path).
    public static func shouldReloadSimulator(change: WatchedThemeChange,
                                             openThemePath: String?) -> Bool {
        guard let openPath = openThemePath, !openPath.isEmpty else { return false }
        return URL(fileURLWithPath: openPath).standardizedFileURL.path
            == URL(fileURLWithPath: change.path).standardizedFileURL.path
    }

    public func entry(forPath path: String) -> WatchedThemeEntry? {
        entries.first { $0.path == path }
    }

    /// Local HH:mm label used by the updated badge.
    public static func updatedTimeLabel(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

/// Persistence for the watched folder security-scoped bookmark (UserDefaults).
/// The bookmark is opaque bytes; only the display name is stored alongside.
public struct WatchedFolderPreferences {
    public static let bookmarkKey = "mios.watchFolder.bookmark"
    public static let nameKey = "mios.watchFolder.name"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var bookmarkData: Data? {
        get { defaults.data(forKey: Self.bookmarkKey) }
        nonmutating set {
            if let value = newValue {
                defaults.set(value, forKey: Self.bookmarkKey)
            } else {
                defaults.removeObject(forKey: Self.bookmarkKey)
            }
        }
    }

    public var folderName: String? {
        get { defaults.string(forKey: Self.nameKey) }
        nonmutating set {
            if let value = newValue, !value.isEmpty {
                defaults.set(value, forKey: Self.nameKey)
            } else {
                defaults.removeObject(forKey: Self.nameKey)
            }
        }
    }

    public var isConfigured: Bool { bookmarkData != nil }

    public mutating func save(bookmark: Data, name: String) {
        bookmarkData = bookmark
        folderName = name
    }

    public mutating func clear() {
        bookmarkData = nil
        folderName = nil
    }
}
