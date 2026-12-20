import Foundation

/// Thumbnail cache keying / invalidation policy (content-addressed by SHA-256).
public enum ThemeThumbnailPlan: Equatable, Sendable {
    case skipInvalid
    case useCache(key: String)
    case generate(key: String)
}

public enum ThemeThumbnailCache {
    public static func key(for data: [UInt8]) -> String {
        Hex.encode(SHA256Hash.hash(data))
    }

    public static func key(forFileAt url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return key(for: [UInt8](data))
    }

    public static func cacheFileName(for key: String) -> String {
        "\(key).png"
    }

    /// Invalid package -> no thumbnail; otherwise cache hit by content hash or generate.
    public static func plan(validation: NtmValidation,
                            data: [UInt8],
                            existingKeys: Set<String>) -> ThemeThumbnailPlan {
        guard validation.isValid else { return .skipInvalid }
        let key = key(for: data)
        return existingKeys.contains(key) ? .useCache(key: key) : .generate(key: key)
    }
}
