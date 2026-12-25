import Foundation

/// 上游 mios-tft 固件版本目录（降级回退用）。
/// 数据来自 ampm801031-ux/ninebot-tft-miui-firmware GitHub Releases（2026-12-26 核对）；
/// 下载走 AppDownloadRoute 代理线路加速，下载后按 size + D2X5 结构校验。
public struct FirmwareCatalogEntry: Identifiable, Equatable, Sendable {
    public let tag: String          // 如 v1.6.2
    public let version: String      // 如 1.6.2
    public let assetName: String    // 如 mios-tft_v1.6.2.bin
    public let size: Int
    public let releasedAt: String   // yyyy-MM-dd

    public var id: String { tag }
    public var isBundled: Bool { version == FirmwareCatalog.bundledVersion }
    public var isDowngrade: Bool { FirmwareCatalog.compare(version, FirmwareCatalog.bundledVersion) < 0 }

    public var downloadURL: URL {
        URL(string: "https://github.com/\(FirmwareCatalog.repository)/releases/download/\(tag)/\(assetName)")!
    }

    public func url(route: AppDownloadRoute) -> URL { route.url(for: downloadURL) }

    /// 人类可读大小，如 "3.97 MB"。
    public var sizeText: String { FirmwareDownloadFormat.bytes(size) }
}

/// 固件下载进度文案格式化（纯函数，可单测）。
public enum FirmwareDownloadFormat {
    public static func bytes(_ count: Int) -> String {
        let mb = Double(count) / 1_048_576
        if mb >= 1 { return String(format: "%.2f MB", mb) }
        let kb = Double(count) / 1_024
        if kb >= 1 { return String(format: "%.0f KB", kb) }
        return "\(count) B"
    }

    public static func speed(bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "—" }
        return bytes(Int(bytesPerSecond)) + "/s"
    }

    /// 0...1 进度，total 未知（<=0）时返回 nil 表示不确定进度。
    public static func fraction(received: Int, total: Int) -> Double? {
        guard total > 0 else { return nil }
        return min(1, max(0, Double(received) / Double(total)))
    }

    public static func percent(received: Int, total: Int) -> String {
        guard let fraction = fraction(received: received, total: total) else { return "…" }
        return "\(Int((fraction * 100).rounded()))%"
    }

    /// 剩余时间文案；速度为 0 或已完成返回 nil。
    public static func eta(received: Int, total: Int, bytesPerSecond: Double) -> String? {
        guard bytesPerSecond > 0, total > received else { return nil }
        let seconds = Int((Double(total - received) / bytesPerSecond).rounded())
        if seconds < 60 { return "约 \(max(1, seconds)) 秒" }
        return "约 \(seconds / 60) 分 \(seconds % 60) 秒"
    }
}

public enum FirmwareCatalog {
    public static let repository = "ampm801031-ux/ninebot-tft-miui-firmware"
    /// 随 App 内置的固件版本（assets.json upstream.release 同步维护）。
    public static let bundledVersion = "1.7.0"

    public static let entries: [FirmwareCatalogEntry] = [
        .init(tag: "v1.7.0", version: "1.7.0", assetName: "mios-tft_v1.7.0.bin", size: 4_156_779, releasedAt: "2026-12-26"),
        .init(tag: "v1.6.5", version: "1.6.5", assetName: "mios-tft_v1.6.5.bin", size: 4_165_222, releasedAt: "2026-12-23"),
        .init(tag: "v1.6.4", version: "1.6.4", assetName: "mios-tft_v1.6.4.bin", size: 4_164_709, releasedAt: "2026-12-23"),
        .init(tag: "v1.6.3", version: "1.6.3", assetName: "mios-tft_v1.6.3.bin", size: 4_162_727, releasedAt: "2026-12-22"),
        .init(tag: "v1.6.2", version: "1.6.2", assetName: "mios-tft_v1.6.2.bin", size: 4_160_624, releasedAt: "2026-12-20"),
        .init(tag: "v1.6.1", version: "1.6.1", assetName: "mios-tft_v1.6.1.bin", size: 4_160_663, releasedAt: "2026-12-19"),
        .init(tag: "v1.6.0", version: "1.6.0", assetName: "mios-tft_v1.6.0.bin", size: 4_158_692, releasedAt: "2026-12-18"),
        .init(tag: "v1.5.0", version: "1.5.0", assetName: "mios-tft_v1.5.0.bin", size: 4_159_275, releasedAt: "2026-12-16"),
        .init(tag: "v1.4.0", version: "1.4.0", assetName: "mios-tft_v1.4.0.bin", size: 4_156_756, releasedAt: "2026-12-16"),
        .init(tag: "v1.3.0", version: "1.3.0", assetName: "mios-tft_v1.3.0.bin", size: 4_157_087, releasedAt: "2026-12-15"),
        .init(tag: "v1.2.0", version: "1.2.0", assetName: "mios-tft_v1.2.0.bin", size: 4_155_524, releasedAt: "2026-12-14"),
    ]

    public static func compare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}
