import Foundation

/// Decoded `assets.json` — the single source of truth for bundled upstream
/// firmware/theme assets (used by the app and both CI workflows).
public struct AssetsManifest: Decodable, Equatable, Sendable {
    public struct Upstream: Decodable, Equatable, Sendable {
        public let repository: String
        public let release: String
        public let apkAsset: String

        public init(repository: String, release: String, apkAsset: String) {
            self.repository = repository
            self.release = release
            self.apkAsset = apkAsset
        }
    }

    public struct Asset: Decodable, Equatable, Sendable {
        public let name: String
        public let role: String
        public let size: Int
        public let sha256: String

        public init(name: String, role: String, size: Int, sha256: String) {
            self.name = name
            self.role = role
            self.size = size
            self.sha256 = sha256
        }

        public var resourceName: String {
            (name as NSString).deletingPathExtension
        }

        public var fileExtension: String {
            (name as NSString).pathExtension
        }
    }

    public let schema: Int
    public let upstream: Upstream
    public let assets: [Asset]

    public init(schema: Int, upstream: Upstream, assets: [Asset]) {
        self.schema = schema
        self.upstream = upstream
        self.assets = assets
    }

    public func asset(named name: String) -> Asset? {
        assets.first { $0.name == name }
    }

    public func assets(role: String) -> [Asset] {
        assets.filter { $0.role == role }
    }

    public var firmwareAsset: Asset? { assets(role: "firmware").first }
    public var rollbackAsset: Asset? { assets(role: "rollback").first }
    public var themeAssets: [Asset] { assets(role: "theme") }

    /// Upstream release without the leading "v" (e.g. the current upstream x.y.z).
    public var firmwareVersion: String {
        upstream.release.hasPrefix("v") ? String(upstream.release.dropFirst()) : upstream.release
    }

    /// UI labels derived from the manifest so a version bump only edits assets.json.
    public var firmwareTitle: String { "mios-tft \(upstream.release)（米系主题）" }
    public var firmwareShortTitle: String { "米系 \(upstream.release)" }
    public var firmwareLoadedLabel: String { "米系 mios-tft \(upstream.release)" }

    public var apkDownloadURL: URL? {
        URL(string: "https://github.com/\(upstream.repository)/releases/download/\(upstream.release)/\(upstream.apkAsset)")
    }

    public static func decode(_ data: Data) throws -> AssetsManifest {
        try JSONDecoder().decode(AssetsManifest.self, from: data)
    }
}
