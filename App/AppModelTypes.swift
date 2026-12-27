import Foundation
import MiOSFlasherCore

/// AppModel 配套的独立值类型与节流工具（自 AppModel.swift 纯移动拆分，行为不变）。
/// 原 private 类型改为模块内可见，仅供 AppModel 及其 extension 使用。

final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return flag
    }
    func cancel() {
        lock.lock(); flag = true; lock.unlock()
    }
    func reset() {
        lock.lock(); flag = false; lock.unlock()
    }
}

/// 主题上传逐分片回调节流：1 MB / 384 B 约 2700 个分片，若每片都推一次主线程会刷爆界面。
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastPercent = -1
    private var lastAt = Date.distantPast

    func shouldEmit(percent: Int, force: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if force || percent != lastPercent || now.timeIntervalSince(lastAt) >= 0.2 {
            lastPercent = percent
            lastAt = now
            return true
        }
        return false
    }
}

/// 本机主题文件列表发布节流：后台逐项校验，主线程最多每 0.2 秒收到一次中间快照，最终结果强制发布。
final class ListPublishThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastAt = Date.distantPast
    private let interval: TimeInterval

    init(interval: TimeInterval = 0.2) {
        self.interval = interval
    }

    func shouldPublish(force: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if force || now.timeIntervalSince(lastAt) >= interval {
            lastAt = now
            return true
        }
        return false
    }
}

enum FirmwareChoice: String, CaseIterable, Identifiable, Sendable {
    case mios
    case stock
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mios: return AppModel.bundledAssetsManifest?.firmwareTitle ?? "mios-tft（米系主题）"
        case .stock: return "原厂 2.5.15 回滚包"
        case .custom: return "本地自定义固件"
        }
    }

    var shortTitle: String {
        switch self {
        case .mios: return AppModel.bundledAssetsManifest?.firmwareShortTitle ?? "米系固件"
        case .stock: return "原厂回滚"
        case .custom: return "自定义"
        }
    }
}

struct FirmwareAsset: Sendable {
    let resourceName: String
    let expectedSize: Int
    let expectedSha256: String
}

enum BuiltinTheme: String, CaseIterable, Identifiable, Sendable {
    case xiaomi = "xiaomi_os"
    case eva = "eva_system01"
    case bmw = "bmw_id8"
    case ktm = "ktm_track_big"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xiaomi: return "小米澎湃 OS · 光域"
        case .eva: return "EVA 战术蜂窝"
        case .bmw: return "BMW iDrive 8"
        case .ktm: return "KTM 赛道·大数字"
        }
    }

    var fileLabel: String { "\(title) (\(rawValue).ntm)" }
}

/// App 沙盒 Documents（含 Inbox）里可直接导入的文件。
struct LocalFile: Identifiable, Equatable, Sendable {
    let path: String
    let url: URL
    let name: String
    let size: Int

    var id: String { path }
    var ext: String { url.pathExtension.lowercased() }
}

struct FailureMessage: Error, Sendable {
    let message: String
}

struct ImportedFile: Sendable {
    let data: [UInt8]
    let stamp: String
    let modifiedAt: Date
}

enum ImportOutcome: Sendable {
    case success(ImportedFile)
    case tooLarge(Int)
    case failure(String)
}

enum ThemeUploadSource: Sendable {
    case builtin(BuiltinTheme)
    case imported
    case file(ThemeFileEntry)
}

struct LoadedTheme: Sendable {
    let data: [UInt8]
    let label: String
    let info: ThemePackageInfo
}

enum ThemeLoadOutcome: Sendable {
    case success(LoadedTheme)
    case failure(String)
}

struct ThemeImportResult: Sendable {
    let entry: ThemeFileEntry?
    let name: String
    let data: [UInt8]
    let validation: NtmValidation
    let renamedFrom: String?
    let copiedToDocuments: Bool
}

enum ThemeImportOutcome: Sendable {
    case success(ThemeImportResult)
    case tooLarge(Int)
    case failure(String)
}

struct LoadedFirmware: Sendable {
    let data: [UInt8]
    let label: String
}

struct FirmwareInspection: Sendable {
    let label: String
    let versionLabel: String
    let totalBytes: Int
    let firmwareVersion: Int32
    let partitionLines: [String]
}

struct ValidatedFirmware: Sendable {
    let cacheKey: String
    let choice: FirmwareChoice
    let label: String
    let data: [UInt8]
    let info: FirmwareValidator.PackageInfo
    let inspection: FirmwareInspection
}

struct WifiProbeOutcome: Sendable {
    let rtt: Int?
    let error: String?
}

struct FlashOutcome: Sendable {
    let label: String?
    let error: String?
}

struct ThemeUploadOutcome: Sendable {
    let label: String
    let slot: Int
    let catalog: MthClient.Catalog?
    let matched: Bool
    let error: String?
}

