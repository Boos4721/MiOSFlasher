import Foundation

/// 可自动更新的内置主题清单条目。
///
/// `pure_minimal` 当前随 App 内置；`pure_island` 为预留槽位，
/// 仅当其内置文件（`pure_island.ntm`）存在时才进入可更新列表。
public struct BundledThemeCatalogEntry: Equatable, Identifiable, Sendable {
    public let name: String
    public let title: String
    /// 预留槽位标记：文件未随包提供前不激活。
    public let isReserved: Bool

    public init(name: String, title: String, isReserved: Bool = false) {
        self.name = name
        self.title = title
        self.isReserved = isReserved
    }

    public var id: String { name }
    public var bundledFileName: String { "\(name).ntm" }
    public var manifestFileName: String { "\(name).json" }
    public var manifestURL: URL { BundledThemeUpdateEndpoint.manifestURL(name: name) }
    public var assetURL: URL { BundledThemeUpdateEndpoint.assetURL(name: name) }
}

public enum BundledThemeCatalog {
    public static let pureMinimal = BundledThemeCatalogEntry(name: "pure_minimal",
                                                             title: "简约 · pure_minimal")
    public static let pureIsland = BundledThemeCatalogEntry(name: "pure_island",
                                                            title: "岛屿 · pure_island",
                                                            isReserved: true)
    public static let all: [BundledThemeCatalogEntry] = [pureMinimal, pureIsland]

    /// 返回当前随包存在、可检查更新的内置主题。
    /// `pure_island` 只有在其内置文件存在时才会激活。
    public static func updatableThemes(bundledFileExists: (String) -> Bool) -> [BundledThemeCatalogEntry] {
        all.filter { bundledFileExists($0.bundledFileName) }
    }

    public static func entry(named name: String) -> BundledThemeCatalogEntry? {
        all.first { $0.name == name }
    }

    /// 主题名只允许小写字母、数字与下划线，避免路径穿越。
    public static func isValidThemeName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64 else { return false }
        return name.utf8.allSatisfy { byte in
            (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 95
        }
    }
}

/// 内置主题更新清单与文件的固定仓库地址（`main` 分支）。
public enum BundledThemeUpdateEndpoint {
    public static let owner = AppUpdateEndpoint.owner
    public static let repo = AppUpdateEndpoint.repo
    public static let branch = "main"
    public static let directory = "builtin-themes"
    public static let maxManifestBytes = 64 * 1024
    public static let maxTitleLength = 80
    public static let maxVersionLength = 64

    public static let baseURL = URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/\(directory)")!

    public static func manifestURL(name: String) -> URL {
        baseURL.appendingPathComponent("\(name).json")
    }

    public static func assetURL(name: String) -> URL {
        baseURL.appendingPathComponent("\(name).ntm")
    }
}

/// `builtin-themes/<name>.json` 清单。
public struct BundledThemeManifest: Equatable, Sendable {
    public let name: String
    public let title: String
    public let version: String
    public let size: Int
    public let sha256: String
    public let crc32: String
    public let crc32Value: UInt32
    public let url: URL

    public init(name: String,
                title: String,
                version: String,
                size: Int,
                sha256: String,
                crc32: String,
                url: URL) {
        self.name = name
        self.title = title
        self.version = version
        self.size = size
        self.sha256 = AppUpdateDigest.normalize(sha256) ?? sha256.lowercased()
        self.crc32 = crc32.lowercased()
        self.crc32Value = BundledThemeManifestParser.parseCRC32(crc32) ?? 0
        self.url = url
    }

    public var displayVersion: String { "v\(version)" }

    /// 清单 SHA-256 与当前生效主题不同时视为有更新。
    public func updateAvailable(effectiveSHA256: String) -> Bool {
        let effective = AppUpdateDigest.normalize(effectiveSHA256) ?? effectiveSHA256.lowercased()
        return sha256 != effective
    }
}

public enum BundledThemeManifestParser {
    /// 解析并严格校验清单；`expectedName` 不匹配时返回 nil。
    public static func parse(_ data: Data, expectedName: String? = nil) -> BundledThemeManifest? {
        guard !data.isEmpty, data.count <= BundledThemeUpdateEndpoint.maxManifestBytes,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        guard let name = json["name"] as? String,
              BundledThemeCatalog.isValidThemeName(name) else { return nil }
        if let expectedName, expectedName != name { return nil }

        guard let rawTitle = json["title"] as? String else { return nil }
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= BundledThemeUpdateEndpoint.maxTitleLength,
              title.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }

        guard let version = json["version"] as? String,
              isValidVersion(version) else { return nil }

        guard let sizeNumber = json["size"] as? NSNumber,
              !(json["size"] is Bool),
              sizeNumber.doubleValue == Double(sizeNumber.intValue) else { return nil }
        let size = sizeNumber.intValue
        guard size > 0, size <= NtmPackage.maxBytes else { return nil }

        guard let sha256 = AppUpdateDigest.normalize(json["sha256"] as? String) else { return nil }
        guard let crcRaw = json["crc32"] as? String,
              parseCRC32(crcRaw) != nil else { return nil }

        guard let urlString = json["url"] as? String,
              let url = URL(string: urlString),
              url == BundledThemeUpdateEndpoint.assetURL(name: name) else { return nil }

        return BundledThemeManifest(name: name,
                                    title: title,
                                    version: version,
                                    size: size,
                                    sha256: sha256,
                                    crc32: crcRaw,
                                    url: url)
    }

    static func isValidVersion(_ version: String) -> Bool {
        guard !version.isEmpty, version.count <= BundledThemeUpdateEndpoint.maxVersionLength else { return false }
        return version.utf8.allSatisfy { byte in
            (byte >= 48 && byte <= 57)
                || (byte >= 65 && byte <= 90)
                || (byte >= 97 && byte <= 122)
                || byte == 45 || byte == 46 || byte == 95
        }
    }

    /// 接受 `0x` 前缀的 8 位十六进制 CRC32。
    static func parseCRC32(_ raw: String) -> UInt32? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("0x") { text.removeFirst(2) }
        guard text.count == 8, text.utf8.allSatisfy({ byte in
            (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)
        }) else { return nil }
        return UInt32(text, radix: 16)
    }
}

/// 按下载线路回退顺序生成清单与主题包的候选 URL（与 App 更新一致）。
public struct BundledThemeRouteCandidate: Equatable, Sendable {
    public let route: AppDownloadRoute
    public let url: URL

    public init(route: AppDownloadRoute, url: URL) {
        self.route = route
        self.url = url
    }
}

public enum BundledThemeUpdateRoutes {
    public static func manifestCandidates(name: String,
                                          preferred: AppDownloadRoute) -> [BundledThemeRouteCandidate] {
        let original = BundledThemeUpdateEndpoint.manifestURL(name: name)
        return AppDownloadRoute.fallbackOrder(preferred: preferred).map {
            BundledThemeRouteCandidate(route: $0, url: $0.url(for: original))
        }
    }

    public static func assetCandidates(manifest: BundledThemeManifest,
                                       preferred: AppDownloadRoute) -> [BundledThemeRouteCandidate] {
        AppDownloadRoute.fallbackOrder(preferred: preferred).map {
            BundledThemeRouteCandidate(route: $0, url: $0.url(for: manifest.url))
        }
    }
}

public enum BundledThemeUpdateVerificationError: Error, Equatable, LocalizedError, Sendable {
    case sizeMismatch(expected: Int, actual: Int)
    case sha256Mismatch(expected: String, actual: String)
    case crc32Mismatch(expected: String, actual: String)
    case invalidPackage(String)

    public var errorDescription: String? {
        switch self {
        case .sizeMismatch(let expected, let actual):
            return "主题包大小不符（期望 \(expected) B，实际 \(actual) B），已拒绝保存"
        case .sha256Mismatch(let expected, let actual):
            return "SHA-256 与清单不符（期望 \(expected.prefix(12))…，实际 \(actual.prefix(12))…），已拒绝保存"
        case .crc32Mismatch(let expected, let actual):
            return "CRC32 与清单不符（期望 \(expected)，实际 \(actual)），已拒绝保存"
        case .invalidPackage(let message):
            return "NTM 主题包校验失败：\(message)"
        }
    }
}

/// 下载后校验：大小 + SHA-256 硬拒绝，再验证 NTM 包结构与 CRC32。
public enum BundledThemeUpdateVerifier {
    public static func verify(data: Data, manifest: BundledThemeManifest) throws -> NtmPackage {
        guard data.count == manifest.size else {
            throw BundledThemeUpdateVerificationError.sizeMismatch(expected: manifest.size,
                                                                   actual: data.count)
        }
        let actualSHA = AppUpdateDigest.sha256Hex(of: data)
        guard actualSHA == manifest.sha256 else {
            throw BundledThemeUpdateVerificationError.sha256Mismatch(expected: manifest.sha256,
                                                                     actual: actualSHA)
        }
        let bytes = [UInt8](data)
        let package: NtmPackage
        do {
            package = try NtmPackage.validate(bytes)
        } catch {
            throw BundledThemeUpdateVerificationError.invalidPackage(error.localizedDescription)
        }
        let actualCRC = String(format: "0x%08x", CRC32.checksum(bytes))
        guard actualCRC == manifest.crc32.lowercased() else {
            throw BundledThemeUpdateVerificationError.crc32Mismatch(expected: manifest.crc32,
                                                                    actual: actualCRC)
        }
        return package
    }
}

/// 主题更新提示策略：与 App 更新一致的忽略版本语义（按主题分别忽略版本）。
public enum BundledThemeUpdatePromptPolicy: Equatable, Sendable {
    case none
    case optional
    case ignored(version: String)
}

public struct BundledThemeUpdatePreferences {
    public static let ignoredVersionKeyPrefix = "mios.bundledThemeUpdate.ignoredVersion."

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func ignoredVersion(for name: String) -> String? {
        guard let value = defaults.string(forKey: Self.ignoredVersionKeyPrefix + name),
              !value.isEmpty else { return nil }
        return value
    }

    public func ignore(version: String, for name: String) {
        guard !version.isEmpty else { return }
        defaults.set(version, forKey: Self.ignoredVersionKeyPrefix + name)
    }

    public func clearIgnored(for name: String) {
        defaults.removeObject(forKey: Self.ignoredVersionKeyPrefix + name)
    }

    public func promptPolicy(for manifest: BundledThemeManifest,
                             effectiveSHA256: String) -> BundledThemeUpdatePromptPolicy {
        guard manifest.updateAvailable(effectiveSHA256: effectiveSHA256) else { return .none }
        if let ignored = ignoredVersion(for: manifest.name), ignored == manifest.version {
            return .ignored(version: ignored)
        }
        return .optional
    }
}

/// 启动自动检查策略（App 更新与内置主题更新共用）。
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

/// 沙盒中保存的主题更新记录（`BundledThemeUpdates/<name>.json`）。
public struct BundledThemeStoredRecord: Codable, Equatable, Sendable {
    public let name: String
    public let title: String
    public let version: String
    public let size: Int
    public let sha256: String
    public let crc32: String
    public let updatedAt: Date
    public let url: String

    public init(name: String,
                title: String,
                version: String,
                size: Int,
                sha256: String,
                crc32: String,
                updatedAt: Date,
                url: String = "") {
        self.name = name
        self.title = title
        self.version = version
        self.size = size
        self.sha256 = sha256
        self.crc32 = crc32
        self.updatedAt = updatedAt
        self.url = url
    }

    public init(manifest: BundledThemeManifest, updatedAt: Date = Date()) {
        self.init(name: manifest.name,
                  title: manifest.title,
                  version: manifest.version,
                  size: manifest.size,
                  sha256: manifest.sha256,
                  crc32: manifest.crc32,
                  updatedAt: updatedAt,
                  url: manifest.url.absoluteString)
    }
}

/// 当前生效的内置主题来源解析结果（沙盒更新优先，内置副本回退）。
public struct BundledThemeResolution: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case bundled
        case updated
    }

    public let name: String
    public let url: URL
    public let source: Source
    public let version: String?
    public let size: Int
    public let sha256: String
    public let crc32: String

    public var isUpdated: Bool { source == .updated }
}

public enum BundledThemeUpdateStoreError: Error, Equatable, LocalizedError, Sendable {
    case invalidThemeName
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidThemeName:
            return "主题名称无效，已拒绝写入沙盒"
        case .writeFailed(let message):
            return "主题更新写入沙盒失败：\(message)"
        }
    }
}

/// 沙盒更新存储：Application Support/MiOSFlasher/BundledThemeUpdates/<name>.ntm + metadata。
public struct BundledThemeUpdateStore: Sendable {
    public static let folderName = "BundledThemeUpdates"
    public static let metadataSuffix = ".json"
    public static let themeSuffix = ".ntm"

    public let directory: URL

    public init(directory: URL = BundledThemeUpdateStore.defaultDirectory()) {
        self.directory = directory
    }

    public static func defaultDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        return base.appendingPathComponent("MiOSFlasher", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    public func fileURL(for name: String) -> URL? {
        guard BundledThemeCatalog.isValidThemeName(name) else { return nil }
        return directory.appendingPathComponent("\(name)\(Self.themeSuffix)")
    }

    public func metadataURL(for name: String) -> URL? {
        guard BundledThemeCatalog.isValidThemeName(name) else { return nil }
        return directory.appendingPathComponent("\(name)\(Self.metadataSuffix)")
    }

    /// 读取并校验元数据（不校验主题文件本身）。
    public func storedMetadata(for name: String) -> BundledThemeStoredRecord? {
        guard let url = metadataURL(for: name),
              let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(BundledThemeStoredRecord.self, from: data),
              record.name == name,
              Self.isValidRecord(record) else { return nil }
        return record
    }

    /// 沙盒副本有效（元数据 + 文件大小/SHA-256/CRC32/NTM 包结构全部匹配）时返回记录与数据。
    public func validStoredData(for name: String) -> (record: BundledThemeStoredRecord, data: Data)? {
        guard let fileURL = fileURL(for: name),
              let record = storedMetadata(for: name),
              let data = try? Data(contentsOf: fileURL),
              data.count == record.size,
              AppUpdateDigest.sha256Hex(of: data) == record.sha256,
              String(format: "0x%08x", CRC32.checksum([UInt8](data))) == record.crc32.lowercased(),
              (try? NtmPackage.validate([UInt8](data))) != nil else { return nil }
        return (record, data)
    }

    public func validStoredRecord(for name: String) -> BundledThemeStoredRecord? {
        validStoredData(for: name)?.record
    }

    public func validStoredURL(for name: String) -> URL? {
        guard validStoredData(for: name) != nil else { return nil }
        return fileURL(for: name)
    }

    public func effectiveURL(for name: String, bundledURL: URL?) -> URL? {
        if let updated = validStoredURL(for: name) { return updated }
        return bundledURL
    }

    /// 解析当前生效副本：优先使用校验通过的沙盒更新，损坏/缺失时回退内置副本。
    public func resolve(name: String, bundledURL: URL?) -> BundledThemeResolution? {
        if let updated = validStoredData(for: name), let fileURL = fileURL(for: name) {
            return BundledThemeResolution(name: name,
                                          url: fileURL,
                                          source: .updated,
                                          version: updated.record.version,
                                          size: updated.record.size,
                                          sha256: updated.record.sha256,
                                          crc32: updated.record.crc32)
        }
        guard let bundledURL, let data = try? Data(contentsOf: bundledURL) else { return nil }
        let bytes = [UInt8](data)
        return BundledThemeResolution(name: name,
                                      url: bundledURL,
                                      source: .bundled,
                                      version: nil,
                                      size: data.count,
                                      sha256: AppUpdateDigest.sha256Hex(of: data),
                                      crc32: String(format: "0x%08x", CRC32.checksum(bytes)))
    }

    @discardableResult
    public func save(data: Data,
                     manifest: BundledThemeManifest,
                     at date: Date = Date()) throws -> BundledThemeStoredRecord {
        guard BundledThemeCatalog.isValidThemeName(manifest.name),
              let fileURL = fileURL(for: manifest.name),
              let metadataURL = metadataURL(for: manifest.name) else {
            throw BundledThemeUpdateStoreError.invalidThemeName
        }
        _ = try BundledThemeUpdateVerifier.verify(data: data, manifest: manifest)
        let record = BundledThemeStoredRecord(manifest: manifest, updatedAt: date)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(record).write(to: metadataURL, options: .atomic)
        } catch {
            try? fm.removeItem(at: fileURL)
            throw BundledThemeUpdateStoreError.writeFailed(error.localizedDescription)
        }
        return record
    }

    public func removeStored(for name: String) {
        let fm = FileManager.default
        if let fileURL = fileURL(for: name) { try? fm.removeItem(at: fileURL) }
        if let metadataURL = metadataURL(for: name) { try? fm.removeItem(at: metadataURL) }
    }

    private static func isValidRecord(_ record: BundledThemeStoredRecord) -> Bool {
        guard BundledThemeCatalog.isValidThemeName(record.name),
              !record.title.isEmpty, record.title.count <= BundledThemeUpdateEndpoint.maxTitleLength,
              BundledThemeManifestParser.isValidVersion(record.version),
              record.size > 0, record.size <= NtmPackage.maxBytes,
              AppUpdateDigest.normalize(record.sha256) == record.sha256,
              BundledThemeManifestParser.parseCRC32(record.crc32) != nil else { return false }
        return true
    }
}
