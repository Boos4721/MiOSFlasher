import Foundation
import SwiftUI
import CoreBluetooth
import Combine
import MiOSFlasherCore

/// Simple thread-safe cancellation flag shared with the worker thread.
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

private struct ImportedFile: Sendable {
    let data: [UInt8]
    let stamp: String
    let modifiedAt: Date
}

private enum ImportOutcome: Sendable {
    case success(ImportedFile)
    case tooLarge(Int)
    case failure(String)
}

private enum ThemeUploadSource: Sendable {
    case builtin(BuiltinTheme)
    case imported
    case file(ThemeFileEntry)
}

private struct LoadedTheme: Sendable {
    let data: [UInt8]
    let label: String
    let info: ThemePackageInfo
}

private enum ThemeLoadOutcome: Sendable {
    case success(LoadedTheme)
    case failure(String)
}

private struct ThemeImportResult: Sendable {
    let entry: ThemeFileEntry?
    let name: String
    let data: [UInt8]
    let validation: NtmValidation
    let renamedFrom: String?
    let copiedToDocuments: Bool
}

private enum ThemeImportOutcome: Sendable {
    case success(ThemeImportResult)
    case tooLarge(Int)
    case failure(String)
}

private struct LoadedFirmware: Sendable {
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

private struct WifiProbeOutcome: Sendable {
    let rtt: Int?
    let error: String?
}

private struct FlashOutcome: Sendable {
    let label: String?
    let error: String?
}

private struct ThemeUploadOutcome: Sendable {
    let label: String
    let slot: Int
    let catalog: MthClient.Catalog?
    let matched: Bool
    let error: String?
}

@MainActor
final class AppModel: ObservableObject {
    // MARK: BLE
    @Published var devices: [DiscoveredDevice] = []
    @Published var scanning = false
    @Published var showAllDevices = false
    @Published var bluetoothReady = false
    /// 最近一次系统蓝牙状态（连接自查用，区分未开启/未授权/重置中）。
    @Published var bluetoothManagerState: CBManagerState = .unknown
    @Published var statusText = "未连接车辆"
    @Published var statusColor = Palette.muted
    @Published var identity: VehicleIdentity?
    @Published var tftVersionRaw: Int?
    @Published var disVersionRaw: Int?
    @Published var authenticated = false
    @Published var mtus = "-"
    @Published var busy = false
    @Published var savedKeyCount = 0
    @Published var rememberedVehicleSerial: String?
    @Published var autoConnectRememberedVehicle = false

    // MARK: Wi-Fi
    @Published var wifiInfo: TftWifiInfo?
    @Published var tftIP = "" {
        didSet {
            // 手动改 IP 后旧车目录/容量//data 条目全部失效（build61），防拿旧车统计在新 IP 上执行删除/清理。
            guard oldValue != tftIP else { return }
            catalog = nil
            dataStat = nil
            dataStatUnsupported = false
            dataFileEntries = []
            dataFileHost = nil
            dataFileError = nil
            dataFileUnsupported = false
            connectionSelfCheckItems = []
        }
    }
    @Published var tftPort = "16868"
    @Published var wifiStatus = "Wi-Fi 通道状态: 待建立"
    @Published var wifiBusy = false
    /// 「读取后自动连接热点」默认开启。
    @Published var autoJoinHotspotAfterRead = true
    @Published private(set) var hotspotStage: HotspotAutoJoinStage = .idle
    @Published private(set) var hotspotFailure: HotspotJoinClassification?
    @Published private(set) var hotspotFallbackReason: String?
    @Published private(set) var hotspotFallbackPasswordCopied = false
    @Published private(set) var hotspotManualPollingActive = false
    @Published private(set) var hotspotFallbackTimedOut = false

    // MARK: Firmware
    @Published var firmwareChoice: FirmwareChoice = AppModel.hasBundledMios ? .mios : .custom
    @Published var importedFirmwareName: String?
    @Published var importedFirmwareData: [UInt8]?
    /// 固件版本列表下载状态（降级回退，build2）：nil 空闲。
    @Published var firmwareDownloadState: FirmwareDownloadState?
    var firmwareDownloadTask: Task<Void, Never>?
    @Published var flashStage = "状态: 待命" { didSet { syncLiveActivity() } }
    @Published var flashProgress: Double = 0 { didSet { syncLiveActivity() } }
    @Published var flashStats = "进度: 0% | 速率: - | 剩余: -" { didSet { syncLiveActivity() } }
    @Published var flashing = false
    /// build49 非标准固件头强警告（手动刷机二次确认）；nil = 无待确认警告。
    @Published var nonstandardFirmwareWarning: String?
    /// build62 强制刷入开关：仅本地自定义 bin，不检查包头/结构/分区。
    @Published var forceFlashEnabled = false
    /// build62 强制刷入免责弹窗文案；nil = 无待确认免责。
    @Published var forceFlashWarning: String?
    /// build62 免责倒计时剩余秒数，>0 时确认按钮禁用。
    @Published var forceFlashCountdown = 0
    @Published var flashFailed = false
    @Published private(set) var cooldownRemaining = 0
    @Published var pendingPostFlashVerify = false
    @Published var postFlashVerifyResult: String?

    // MARK: Themes
    @Published var catalog: MthClient.Catalog?
    /// /data 分区容量（FS_STAT）；旧固件不支持时为 nil 且 dataStatUnsupported=true。
    @Published var dataStat: MthClient.FsStat?
    @Published var dataStatUnsupported = false
    /// build59 连接自查向导状态。
    @Published var showConnectionSelfCheck = false
    @Published var connectionSelfCheckItems: [ConnectionSelfCheck.Item] = []
    @Published var connectionSelfCheckRunning = false
    @Published var connectionSelfCheckCheckedAt: Date?
    /// build59 /data 文件管理器状态（FS_LIST/FS_DELETE）。
    @Published var showDataFileManager = false
    @Published var dataFilePath = "/data/mios"
    @Published var dataFileEntries: [MthClient.FsEntry] = []
    @Published var dataFileLoading = false
    @Published var dataFileError: String?
    @Published var dataFileUnsupported = false
    @Published var dataFileNotice: String?
    /// 当前 dataFileEntries 是从哪台车机 IP 读的；删除前必须与当前一致。
    var dataFileHost: String?
    /// 分享下载代际（build61）：新链接/取消递增，旧下载完成不覆盖。
    var shareDownloadGeneration = 0
    @Published var themeStage = "主题传输状态: 待命" { didSet { syncLiveActivity() } }
    @Published var themeProgress: Double = 0 { didSet { syncLiveActivity() } }
    @Published var themeBusy = false
    @Published var themeFailed = false
    @Published var importedThemeName: String?
    @Published var importedThemeData: [UInt8]?

    // MARK: Operation coordination
    @Published private(set) var operation: OperationState = .idle

    // MARK: Flash interruption guard (F1)
    /// Active guard state while firmware flash / theme upload is running.
    @Published private(set) var flashGuardActive: FlashGuard.Operation?
    @Published private(set) var flashGuardWarnings: [FlashGuard.Warning] = []
    @Published private(set) var flashGuardResumeMessage: String?
    @Published private(set) var flashGuardBackgrounded = false
    @Published private(set) var flashGuardLowBattery = false
    @Published private(set) var flashGuardResumeStatus: FlashGuard.ResumeStatus = .idle
    private var flashGuard = FlashGuard()
    private let flashGuardObserver = FlashGuardSystemObserver()

    // MARK: One-tap flash pipeline
    @Published private(set) var pipelineActive = false
    @Published private(set) var pipelineStage: FlashPipelineStage?
    @Published private(set) var pipelineCompleted: Set<FlashPipelineStage> = []
    @Published private(set) var pipelineFailure: FlashPipelineFailure?
    @Published private(set) var pipelineAwaitingConfirmation = false
    @Published private(set) var pipelineConfirmationTarget: FlashPipelineTarget?
    @Published private(set) var pipelineConfirmed = false
    @Published private(set) var pipelineFinished = false
    @Published private(set) var pipelineStatus = "一键刷机: 待命"

    // MARK: Log
    @Published var logs: [LogEntry] = []

    // MARK: Local import
    /// App 沙盒 Documents 里的 .bin / .ntm（免选择器直接导入用）。
    @Published var localFiles: [LocalFile] = []
    /// App 沙盒 Documents（含 Inbox）里的 .ntm 主题文件（后台校验后发布）。
    @Published var localThemeFiles: [ThemeFileEntry] = []
    @Published var localThemeFilesLoading = false
    /// 批量导入/删除进行中的进度文案；非 nil 时拒绝新的批量操作，避免并发改同一批文件。
    @Published private(set) var batchThemeOperation: String?
    /// 离线主题模拟器请求：非 nil 时弹出全屏模拟器（不触碰车辆/网络）。
    @Published var simulatorRequest: ThemeSimulatorRequest?
    /// F5 主题体检请求：非 nil 时弹出体检报告页。
    @Published var healthCheckRequest: ThemeHealthCheckRequest?
    /// N3 刷前 / 一键启用前只读车辆体检（非 nil 时弹出结果清单）。
    @Published var vehicleHealthCheckRequest: VehicleHealthCheckRequest?
    @Published var vehicleHealthCheckReport: VehicleHealthReport?
    @Published var vehicleHealthCheckRunning = false
    /// build47 只读车况页状态。
    @Published var showVehicleStatus = false
    @Published var vehicleStatusSnapshot: VehicleStatusSnapshot?
    @Published var vehicleStatusRefreshing = false
    @Published var vehicleStatusError: String?
    var vehicleStatusRequestID: UUID?
    /// 车况历史读数（电量/电压小曲线），落盘于 Documents/vehicle-info-history.json。
    var vehicleInfoHistory: [VehicleInfoHistoryEntry] = []
    var vehicleInfoHistoryLoaded = false
    /// F7 演示视频导出请求（非 nil 时弹出导出面板）。
    @Published var tourExportRequest: TourExportRequest?
    /// W3 主题分享状态：下载中 / 预览（校验后待确认导入）/ 错误与提示。
    @Published var shareDownloading = false
    @Published var sharePreview: ThemeSharePreview?
    @Published var sharePreviewData = Data()
    @Published var shareError: String?
    @Published var shareNotice: String?
    @Published var showShareScanner = false
    /// 深链中携带的分享主题名（接收页头部展示，可选）。
    @Published var shareIncomingName: String?
    /// 主题分享面板请求（分享 / 扫码接收）。
    @Published var shareSheetRequest: ThemeShareSheet.Mode?
    /// build32 分享上传状态（进度 / 各线路结果 / 取消）与最近分享历史。
    @Published var shareUploading = false
    @Published var shareUploadStates: [ShareRoute: ShareRouteUploadState] = [:]
    @Published var shareUploadResult: ShareUploadOutcome?
    @Published var shareUploadError: String?
    @Published var shareUploadAssetID: String?
    /// 自动模式冗余上传：catbox+filebin 同时上传互为备用链（可关）。
    @Published var shareRedundantUpload = true
    @Published var shareHistory: [ShareHistoryEntry] = []
    let shareHistoryStore = ShareHistoryStore()
    var shareUploaders: [ThemeShareUploader] = []
    var shareUploadGeneration = 0
    /// 仅 DEBUG 截图演示用：分享面板初始标签 / 粘贴预填等。
    @Published var shareDemoConfig: ShareSheetDemoConfig?
    /// 主题市场状态（build44）：缓存索引、竞速刷新、下载中条目与提示。
    @Published var marketIndex: ThemeMarketIndex?
    @Published var marketLoading = false
    @Published var marketError: String?
    @Published var marketNotice: String?
    @Published var marketFetchedAt: Date?
    @Published var marketOffline = false
    @Published var marketDownloadingID: String?
    /// 市场竞速下载进度（0...1）与速度文案（build47）。
    @Published var marketDownloadProgress: Double?
    @Published var marketDownloadSpeedLabel: String?
    /// 打开自动刷新后相对旧索引的新增/更新条目标记（build47）。
    @Published var marketNewEntryIDs: Set<String> = []
    @Published var marketUpdatedEntryIDs: Set<String> = []
    /// 导入结果提示：非 nil 时界面上弹窗，避免「点了没反应」看不出失败原因。
    @Published var notice: String?

    // MARK: App update check (build31)
    @Published var appUpdateState: AppUpdateState = .idle
    /// 远程公告文案（update.json announcement 热更新，缓存跨启动）；nil 用内置兜底。
    @Published var remoteAnnouncement: String?
    /// 热更新配置（build70）：启动弹窗/市场域名/投稿开关/市场横幅，启动读缓存同步生效，后台拉 /config.json 更新。
    @Published var remoteConfig: RemoteAppConfig = RemoteConfigStore.cached()
    @Published var appUpdatePrompt: AppUpdatePromptRequest?
    @Published var appUpdateDownload: AppUpdateDownloadState = .idle
    @Published var appUpdateAutoCheck = true
    @Published var appUpdateRoute: AppDownloadRoute = .default
    @Published var appUpdateLastCheckAt: Date?
    let appUpdateStore = AppUpdateStore()
    var appUpdateDownloadTask: Task<Void, Never>?
    var appUpdatePromptedBuilds: Set<String> = []

    // MARK: internals
    private let session = VehicleSession()
    private let keyStore = PairingKeyStore()
    private let vehicleMemory = VehicleMemoryStore()
    private let hotspotPreferences = HotspotAutoJoinStore()
    private var hotspotMachine = HotspotAutoJoinMachine()
    /// 刷机流水线（Item 3）可在热点连通后接管后续阶段；nil 时自动刷新主题目录。
    var hotspotReadyHandler: (() -> Void)?
    /// 流水线在热点加入失败时用于停在该阶段。
    var hotspotFailureHandler: ((String) -> Void)?
    private var onWifiInfoRead: ((TftWifiInfo?, String?, Bool) -> Void)?
    private var pipelineMachine = FlashPipelineMachine()
    private var pipelineValidatedFirmware: ValidatedFirmware?
    private var pipelineSerial: String?
    private var pipelineTftVersionRaw: Int?
    private var lastConnectedDevice: DiscoveredDevice?
    private var pipelineReconnectName: String?
    private var pipelineReconnectAttemptedName: String?
    private var logBuffer = LogBuffer(capacity: AppModel.maxLogLines)
    private var autoConnectAttemptedSerial: String?
    private var flashToken: CancelToken?
    private var gate = OperationGate()
    private var cooldownTask: Task<Void, Never>?
    private var validatedFirmwareCache: ValidatedFirmware?
    /// build49 已二次确认的非标准固件 cacheKey；startFlash 据此放行。
    private var confirmedNonstandardCacheKey: String?
    /// build62 已完成免责倒计时确认的强制固件 cacheKey。
    private var confirmedForceFlashCacheKey: String?
    private var forceFlashCountdownTask: Task<Void, Never>?
    private var forceFlashPendingPipeline = false
    var importedFirmwareStamp: String?
    private var importedThemePath: String?
    private var firmwareValidationGeneration = 0
    private var hotspotJoiner: HotspotJoiner?
    /// 本轮认证后是否已自动触发读 Wi-Fi→连热点（防失败循环重试，换车/断开重置）。
    private var autoHotspotChainAttempted = false
    private var localThemeFileGeneration = 0
    private var localThemeFilePublishStep = 0
    #if DEBUG
    var demoPinsLocalThemeFiles = false
    #endif

    nonisolated static let postFlashCooldownSeconds: TimeInterval = 45
    nonisolated static let maxLogLines = 600

    /// assets.json（仓库根目录，随 App 打包）是内置固件/主题元数据的唯一来源。
    nonisolated static let bundledAssetsManifest: AssetsManifest? = {
        let candidates = [
            Bundle.main.url(forResource: "assets", withExtension: "json"),
            Bundle.main.url(forResource: "assets", withExtension: "json", subdirectory: "Resources"),
        ].compactMap { $0 }
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let manifest = try? AssetsManifest.decode(data) {
                return manifest
            }
        }
        return nil
    }()
    nonisolated static let miosAsset: FirmwareAsset = {
        let asset = bundledAssetsManifest?.firmwareAsset
        return FirmwareAsset(resourceName: asset?.resourceName ?? "mios-tft",
                             expectedSize: asset?.size ?? 0,
                             expectedSha256: asset?.sha256 ?? "")
    }()
    nonisolated static let stockAsset: FirmwareAsset = {
        let asset = bundledAssetsManifest?.rollbackAsset
        return FirmwareAsset(resourceName: asset?.resourceName ?? "Stock_TFT_2.5.15_FullAB_Rollback",
                             expectedSize: asset?.size ?? 0,
                             expectedSha256: asset?.sha256 ?? "")
    }()
    nonisolated static func bundledURL(_ name: String, _ ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources")
    }
    nonisolated static var hasBundledMios: Bool {
        bundledAssetsManifest?.firmwareAsset != nil && bundledURL(miosAsset.resourceName, "bin") != nil
    }
    nonisolated static var hasBundledStock: Bool {
        bundledAssetsManifest?.rollbackAsset != nil && bundledURL(stockAsset.resourceName, "bin") != nil
    }
    /// 随 App 内置的自制主题清单（builtin-themes/builtin-themes.json），与上游 assets.json 分开维护：上游清单管固件与上游主题，本清单管自制内置主题。
    nonisolated static func effectiveBuiltinThemeURL(for theme: BuiltinTheme) -> URL? {
        bundledURL(theme.rawValue, "ntm")
    }

    nonisolated static func hasBundledTheme(_ theme: BuiltinTheme) -> Bool {
        guard bundledURL(theme.rawValue, "ntm") != nil else { return false }
        return bundledAssetsManifest?.asset(named: "\(theme.rawValue).ntm") != nil
    }
    nonisolated static var availableBuiltinThemes: [BuiltinTheme] {
        BuiltinTheme.allCases.filter { AppModel.hasBundledTheme($0) }
    }
    nonisolated static var hasBundledTheme: Bool { !availableBuiltinThemes.isEmpty }
    var availableFirmwareChoices: [FirmwareChoice] {
        FirmwareChoice.allCases.filter { choice in
            switch choice {
            case .mios: return AppModel.hasBundledMios
            case .stock: return AppModel.hasBundledStock
            case .custom: return true
            }
        }
    }
    /// 本地导入上限：TFT 整包 4 MB 量级，留足余量；主题受 MTH1 单包 1 MB 限制。
    nonisolated static let maxFirmwareImportBytes = 16 * 1024 * 1024
    nonisolated static let maxThemeImportBytes = 1_048_576

    init() {
        session.onLog = { [weak self] message in
            Task { @MainActor in self?.log(message) }
        }
        session.onStatus = { [weak self] message in
            Task { @MainActor in self?.statusText = message }
        }
        session.onDevices = { [weak self] list in
            Task { @MainActor in self?.handleDiscoveredDevices(list) }
        }
        session.onScanStopped = { [weak self] in
            Task { @MainActor in self?.scanning = false }
        }
        session.onIdentity = { [weak self] identity in
            Task { @MainActor in self?.handleIdentity(identity) }
        }
        session.onAuthenticated = { [weak self] in
            Task { @MainActor in self?.handleAuthenticated() }
        }
        session.onDisconnected = { [weak self] reason in
            Task { @MainActor in self?.handleDisconnected(reason) }
        }
        session.onBluetoothState = { [weak self] state in
            Task { @MainActor in
                self?.bluetoothReady = (state == .poweredOn)
                self?.bluetoothManagerState = state
                self?.log("蓝牙状态: \(AppModel.describe(state))")
            }
        }
        flashGuardObserver.onBatteryLevel = { [weak self] percent in
            self?.handleBatteryLevel(percent)
        }
        handleBatteryLevel(flashGuardObserver.currentBatteryPercent)
        session.start()
        savedKeyCount = keyStore.count()
        rememberedVehicleSerial = vehicleMemory.rememberedSerial
        autoConnectRememberedVehicle = vehicleMemory.autoConnectEnabled
        autoJoinHotspotAfterRead = hotspotPreferences.autoJoinEnabled
        loadAppUpdatePreferences()
        shareHistory = shareHistoryStore.load()
        FlashLiveActivityController.shared.onLog = { [weak self] message in
            self?.log(message)
        }
        log("miosflasher iOS v\(AppModel.appVersion) 初始化完成")
        if AppModel.bundledAssetsManifest == nil {
            log("[WARN] 未找到 assets.json：内置固件/主题视为未内置，请重新生成工程或本地导入")
        }
        log(AppModel.hasBundledMios
            ? "内置固件 #1: mios-tft.bin (\(AppModel.miosAsset.expectedSize) B)"
            : "未内置 mios-tft.bin，请从本地导入固件")
        log(AppModel.hasBundledStock
            ? "内置固件 #2: Stock_TFT_2.5.15_FullAB_Rollback.bin (\(AppModel.stockAsset.expectedSize) B)"
            : "未内置原厂回滚包，请从本地导入固件")
        if AppModel.availableBuiltinThemes.isEmpty {
            log("未内置主题包，请在「导入 .ntm」或 Documents 目录导入主题")
        } else {
            for theme in AppModel.availableBuiltinThemes {
                log("内置主题: \(theme.rawValue).ntm (\(theme.title))")
            }
        }
        log("社区主题（含简约 pure_minimal）请到「主题」页的主题市场下载")
    }

    /// 供只读寄存器探测访问。
    var registerProbeSession: VehicleSession { session }

    // MARK: - Logging

    /// 任何线程都可调用；追加日志始终回到主线程执行。
    nonisolated func log(_ message: String) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.appendLog(message)
            }
        } else {
            Task { @MainActor [weak self] in
                self?.appendLog(message)
            }
        }
    }

    private func appendLog(_ message: String) {
        let safeMessage = redactedLogMessage(message)
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        logBuffer.append("[\(stamp)] \(safeMessage)")
        logs = logBuffer.entries
    }

    private func redactedLogMessage(_ message: String) -> String {
        LogExportFormatter.redact(message, password: wifiInfo?.password)
    }

    func clearLog() {
        logBuffer.clear()
        logs = []
    }

    /// 导出/复制用文本：对每一行再次应用 Wi-Fi 密码脱敏。
    var logLines: [String] { logs.map(\.text) }

    func logExportText() -> String {
        LogExportFormatter.format(entries: logs, password: wifiInfo?.password)
    }

    /// 写入临时 .txt 文件并返回 URL 供分享面板导出。
    func writeLogExportFile() -> URL? {
        let content = logExportText()
        let name = LogExportFormatter.suggestedFileName()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try Data(content.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            log("[ERR] 导出日志失败: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Local files

    /// App 营销版本（Info.plist CFBundleShortVersionString），界面版本号一律从这里派生。
    nonisolated static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// App 构建号（Info.plist CFBundleVersion），更新比较以它为准。
    nonisolated static var appBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// 上游固件版本标签（如上游 release 名），从 assets.json 派生，禁止硬编码版本号。
    nonisolated static var firmwareReleaseLabel: String {
        bundledAssetsManifest?.upstream.release ?? "（版本未知）"
    }

    /// 界面上显示的构建号，用来确认手机上装的是哪一版。
    var buildLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "build \(version)"
    }


    /// 扫描 App 自己的 Documents（含 Inbox）目录，列出可直接导入的 .bin / .ntm。
    func refreshLocalFiles() {
        Task {
            let found = await Task.detached(priority: .utility) {
                AppModel.listLocalFiles()
            }.value
            self.localFiles = found
            self.log("本机文件目录已刷新: \(found.count) 个可用文件 (.bin/.ntm)")
        }
    }

    nonisolated private static func listLocalFiles() -> [LocalFile] {
        let fm = FileManager.default
        var roots: [URL] = []
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            roots.append(docs)
            let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
            if fm.fileExists(atPath: inbox.path) { roots.append(inbox) }
        }
        var found: [LocalFile] = []
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in items {
                let ext = url.pathExtension.lowercased()
                guard ext == "bin" || ext == "ntm" else { continue }
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                found.append(LocalFile(path: url.path,
                                       url: url,
                                       name: url.lastPathComponent,
                                       size: values.fileSize ?? 0))
            }
        }
        found.sort { $0.name.lowercased() < $1.name.lowercased() }
        return found
    }

    func importLocalFile(_ file: LocalFile, asTheme: Bool) {
        if asTheme {
            pickThemeFile(url: file.url)
        } else {
            pickFirmwareFile(url: file.url)
        }
    }

    /// build62 删除本机文件（Documents/Inbox 内的 .bin/.ntm）：此前 bin列表只有导入入口、无删除入口。
    func deleteLocalFile(_ file: LocalFile) {
        guard !flashing, !themeBusy else {
            notice = "刷机/主题传输进行中，不能删除本机文件"
            return
        }
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return FailureMessage(message: "找不到 App Documents 目录")
                }
                let target = file.url.standardizedFileURL
                let root = docs.standardizedFileURL.path + "/"
                guard target.path.hasPrefix(root),
                      ["bin", "ntm"].contains(target.pathExtension.lowercased()) else {
                    return FailureMessage(message: "只能删除 App 本机目录内的 .bin/.ntm 文件")
                }
                do {
                    try fm.removeItem(at: target)
                    return nil
                } catch {
                    return FailureMessage(message: error.localizedDescription)
                }
            }.value
            if let failure {
                self.log("[ERR] 删除本机文件失败: \(file.name) - \(failure.message)")
                self.notice = "删除失败: \(failure.message)"
                return
            }
            self.localFiles.removeAll { $0.path == file.path }
            self.localThemeFiles.removeAll { $0.path == file.path }
            if let stamp = self.importedFirmwareStamp, stamp.hasPrefix(file.path + "|") {
                self.importedFirmwareData = nil
                self.importedFirmwareName = nil
                self.importedFirmwareStamp = nil
                self.forceFlashEnabled = false
                self.confirmedForceFlashCacheKey = nil
            }
            if self.importedThemePath == file.path {
                self.importedThemeData = nil
                self.importedThemeName = nil
                self.importedThemePath = nil
            }
            self.log("已删除本机文件: \(file.name)")
            self.notice = "已删除 \(file.name)"
        }
    }

    /// build62 重命名本机文件（管理本地固件/主题）：保留扩展名，禁止路径分隔符与重名；已载入文件同步更新名称/路径标记。
    func renameLocalFile(_ file: LocalFile, to newBaseName: String) {
        guard !flashing, !themeBusy else {
            notice = "刷机/主题传输进行中，不能重命名本机文件"
            return
        }
        let base = newBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !base.contains("/"), !base.contains("\\"), base != ".", base != ".." else {
            notice = "文件名不合法"
            return
        }
        let ext = file.url.pathExtension
        let dest = file.url.deletingLastPathComponent()
            .appendingPathComponent(base).appendingPathExtension(ext)
        guard dest.path != file.path else { return }
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return FailureMessage(message: "找不到 App Documents 目录")
                }
                let root = docs.standardizedFileURL.path + "/"
                guard file.url.standardizedFileURL.path.hasPrefix(root),
                      dest.standardizedFileURL.path.hasPrefix(root) else {
                    return FailureMessage(message: "只能管理 App 本机目录内的文件")
                }
                guard !fm.fileExists(atPath: dest.path) else {
                    return FailureMessage(message: "已存在同名文件")
                }
                do { try fm.moveItem(at: file.url, to: dest); return nil }
                catch { return FailureMessage(message: error.localizedDescription) }
            }.value
            if let failure {
                self.notice = "重命名失败: \(failure.message)"
                self.log("[ERR] 重命名本机文件失败: \(file.name) - \(failure.message)")
                return
            }
            if let stamp = self.importedFirmwareStamp, stamp.hasPrefix(file.path + "|") {
                self.importedFirmwareName = dest.lastPathComponent
                self.importedFirmwareStamp = dest.path + String(stamp.dropFirst(file.path.count))
                self.confirmedForceFlashCacheKey = nil
            }
            if self.importedThemePath == file.path {
                self.importedThemeName = dest.lastPathComponent
                self.importedThemePath = dest.path
            }
            self.log("已重命名本机文件: \(file.name) -> \(dest.lastPathComponent)")
            self.notice = "已重命名为 \(dest.lastPathComponent)"
            self.refreshLocalFiles()
        }
    }

    // MARK: - Force flash (build62)

    /// 强制刷入仅适用于本地自定义 bin（内置/回滚包不走强制）。
    var canForceFlash: Bool {
        firmwareChoice == .custom && importedFirmwareData != nil && importedFirmwareName != nil
    }

    var forceFlashActive: Bool { forceFlashEnabled && canForceFlash }

    func setForceFlashEnabled(_ enabled: Bool) {
        if enabled, !canForceFlash {
            notice = "先导入/选择本地自定义 bin，再开启强制刷入"
            return
        }
        forceFlashEnabled = enabled
        if !enabled {
            confirmedForceFlashCacheKey = nil
            cancelForceFlashDisclaimer(logCancel: false)
        } else {
            log("[WARN] 已开启强制刷入：本地 bin 将不检查包头/结构/分区，刷前需免责倒计时确认")
        }
    }

    /// 当前强制包是否已完成免责确认（换文件后 cacheKey 变化自动失效）。
    var forceFlashConfirmed: Bool {
        confirmedForceFlashCacheKey != nil && confirmedForceFlashCacheKey == currentFirmwareCacheKey()
    }

    /// 弹出免责声明并开始倒计时；pipeline=true 为一键刷机确认入口。
    func beginForceFlashDisclaimer(pipeline: Bool) {
        guard forceFlashActive, let name = importedFirmwareName,
              let data = importedFirmwareData else { return }
        forceFlashPendingPipeline = pipeline
        forceFlashWarning = FirmwareValidator.forceFlashDisclaimer(fileName: name, size: data.count)
        forceFlashCountdown = FirmwareValidator.forceFlashWaitSeconds
        forceFlashCountdownTask?.cancel()
        log("[WARN] 强制刷入免责确认：\(name)（\(data.count) B），等待 \(forceFlashCountdown) 秒")
        forceFlashCountdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.forceFlashWarning != nil else { return }
                if self.forceFlashCountdown > 0 { self.forceFlashCountdown -= 1 }
                if self.forceFlashCountdown <= 0 { return }
            }
        }
    }

    func confirmForceFlashDisclaimer() {
        guard forceFlashWarning != nil, forceFlashCountdown <= 0 else { return }
        let pipeline = forceFlashPendingPipeline
        confirmedForceFlashCacheKey = currentFirmwareCacheKey()
        forceFlashWarning = nil
        forceFlashCountdownTask?.cancel()
        log("[WARN] 用户已阅读免责声明并自担风险，确认强制刷入 \(importedFirmwareName ?? "")")
        if pipeline {
            proceedPipelineHealthCheckAfterForceConfirm()
        } else {
            proceedPreFlashHealthCheckAfterForceConfirm()
        }
    }

    func cancelForceFlashDisclaimer(logCancel: Bool = true) {
        if forceFlashWarning != nil, logCancel {
            log("用户取消强制刷入免责确认")
        }
        forceFlashWarning = nil
        forceFlashCountdown = 0
        forceFlashCountdownTask?.cancel()
    }

    // MARK: - Local theme files

    /// 后台扫描 Documents（含 Inbox）中的 .ntm，逐项校验并按 0.2 s 节流发布。
    func refreshLocalThemeFiles() {
        localThemeFileGeneration += 1
        let generation = localThemeFileGeneration
        localThemeFilePublishStep = 0
        localThemeFilesLoading = true
        let throttle = ListPublishThrottle()
        Task {
            let found = await Task.detached(priority: .utility) { () -> [ThemeFileEntry] in
                let urls = AppModel.themeFileURLs()
                var entries: [ThemeFileEntry] = []
                entries.reserveCapacity(urls.count)
                for (index, url) in urls.enumerated() {
                    entries.append(AppModel.probeThemeFile(url: url))
                    if throttle.shouldPublish(force: false) {
                        let snapshot = entries
                        let step = index + 1
                        Task { @MainActor [weak self] in
                            self?.applyThemeFileSnapshot(snapshot, generation: generation, step: step, final: false)
                        }
                    }
                }
                return entries
            }.value
            #if DEBUG
            if self.demoPinsLocalThemeFiles { return }
            #endif
            guard generation == self.localThemeFileGeneration else { return }
            self.applyThemeFileSnapshot(found, generation: generation, step: Int.max, final: true)
            self.log("本机主题文件已刷新: \(found.count) 个 .ntm")
        }
    }

    private func applyThemeFileSnapshot(_ entries: [ThemeFileEntry],
                                        generation: Int,
                                        step: Int,
                                        final: Bool) {
        #if DEBUG
        if demoPinsLocalThemeFiles { return }
        #endif
        guard generation == localThemeFileGeneration else { return }
        if !final && step < localThemeFilePublishStep { return }
        localThemeFilePublishStep = max(step, localThemeFilePublishStep)
        localThemeFiles = entries
        localThemeFilesLoading = !final
    }

    private func replaceLocalThemeFile(_ entry: ThemeFileEntry, removing oldPath: String? = nil) {
        var updated = localThemeFiles
        if let oldPath = oldPath {
            updated.removeAll { $0.path == oldPath }
        }
        updated.removeAll { $0.path == entry.path }
        updated.append(entry)
        localThemeFiles = updated
    }

    nonisolated private static func themeFileRoots() -> [URL] {
        let fm = FileManager.default
        var roots: [URL] = []
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            roots.append(docs)
            let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
            if fm.fileExists(atPath: inbox.path) { roots.append(inbox) }
        }
        return roots
    }

    nonisolated private static func themeFileURLs() -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
        for root in themeFileRoots() {
            guard let items = try? fm.contentsOfDirectory(at: root,
                                                          includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in items where url.pathExtension.lowercased() == "ntm" {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                found.append(url.standardizedFileURL)
            }
        }
        found.sort { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        return found
    }

    nonisolated private static func isManagedThemeURL(_ url: URL) -> Bool {
        let parent = url.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().path
        return themeFileRoots().contains { root in
            root.standardizedFileURL.resolvingSymlinksInPath().path == parent
        }
    }

    /// 任意线程可调用：读取文件元信息与内容并在后台完成 `NtmPackage.validate`。
    nonisolated static func probeThemeFile(url: URL) -> ThemeFileEntry {
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey])
        let size = values?.fileSize ?? 0
        let modifiedAt = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
        let validation: NtmValidation
        if size > NtmPackage.maxBytes {
            validation = .invalid(reason: NtmValidation.oversizeReason)
        } else {
            do {
                let data = try Data(contentsOf: url)
                validation = NtmValidation.evaluate([UInt8](data))
            } catch {
                validation = .invalid(reason: "读取失败: \(error.localizedDescription)")
            }
        }
        return ThemeFileEntry(path: url.standardizedFileURL.path,
                              fileName: name,
                              size: size,
                              modifiedAt: modifiedAt,
                              validation: validation)
    }

    /// 后台执行：选择器/分享/AirDrop 传入的 .ntm 复制进 Documents（重名加时间戳后缀）；已在 Documents/Inbox 里的文件原地载入，不重复复制。
    nonisolated private static func importThemeFile(from url: URL) -> ThemeImportOutcome {
        let originalName = url.lastPathComponent
        let isNtm = url.pathExtension.lowercased() == "ntm"
        switch readImportedFile(url: url, maxBytes: maxThemeImportBytes) {
        case .tooLarge(let size):
            return .tooLarge(size)
        case .failure(let detail):
            return .failure(detail)
        case .success(let file):
            let validation = NtmValidation.evaluate(file.data)
            guard isNtm else {
                return .success(ThemeImportResult(entry: nil,
                                                  name: originalName,
                                                  data: file.data,
                                                  validation: validation,
                                                  renamedFrom: nil,
                                                  copiedToDocuments: false))
            }
            if isManagedThemeURL(url) {
                let normalized = url.standardizedFileURL
                let entry = ThemeFileEntry(path: normalized.path,
                                           fileName: originalName,
                                           size: file.data.count,
                                           modifiedAt: file.modifiedAt,
                                           validation: validation)
                return .success(ThemeImportResult(entry: entry,
                                                  name: originalName,
                                                  data: file.data,
                                                  validation: validation,
                                                  renamedFrom: nil,
                                                  copiedToDocuments: false))
            }
            let fm = FileManager.default
            guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                return .failure("无法定位 App Documents 目录")
            }
            var existing = Set(themeFileURLs().map { $0.lastPathComponent })
            var destName = ThemeFileNaming.uniqueImportFileName(original: originalName,
                                                                existing: existing,
                                                                date: Date())
            var destURL = docs.appendingPathComponent(destName)
            while fm.fileExists(atPath: destURL.path) {
                existing.insert(destName)
                destName = ThemeFileNaming.uniqueImportFileName(original: originalName,
                                                                existing: existing,
                                                                date: Date())
                destURL = docs.appendingPathComponent(destName)
            }
            do {
                try Data(file.data).write(to: destURL, options: .atomic)
                let modified = (try? destURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                let entry = ThemeFileEntry(path: destURL.standardizedFileURL.path,
                                           fileName: destName,
                                           size: file.data.count,
                                           modifiedAt: modified,
                                           validation: validation)
                return .success(ThemeImportResult(entry: entry,
                                                  name: destName,
                                                  data: file.data,
                                                  validation: validation,
                                                  renamedFrom: destName == originalName ? nil : originalName,
                                                  copiedToDocuments: true))
            } catch {
                return .failure(error.localizedDescription)
            }
        }
    }

    /// 重新在后台校验并更新列表中的条目。
    func revalidateThemeFile(_ entry: ThemeFileEntry) async -> ThemeFileEntry {
        let updated = await Task.detached(priority: .userInitiated) {
            AppModel.probeThemeFile(url: entry.url)
        }.value
        replaceLocalThemeFile(updated)
        if updated.isValid, let info = updated.packageInfo {
            log("重新校验主题文件: \(updated.fileName) 有效 · \(info.displayLabel) · CRC \(info.crcLabel)")
        } else {
            log("[WARN] 重新校验主题文件: \(updated.fileName) 无效 · \(updated.failureReason ?? "未知原因")")
        }
        return updated
    }

    /// 重命名本机主题文件：纯校验在 Core 完成，文件系统改名为后台 I/O。
    func renameThemeFile(_ entry: ThemeFileEntry, to newName: String) {
        let existing = Set(localThemeFiles.map { $0.fileName })
        let validation = ThemeFileNaming.validateRename(newName,
                                                        currentFileName: entry.fileName,
                                                        existing: existing)
        guard let validName = validation.validName else {
            let message = validation.errorMessage ?? "文件名不合法"
            log("[ERR] 重命名失败: \(message)")
            notice = "重命名失败: \(message)"
            return
        }
        Task {
            let outcome: Result<ThemeFileEntry, FailureMessage> = await Task.detached(priority: .userInitiated) {
                let destURL = entry.url.deletingLastPathComponent().appendingPathComponent(validName)
                do {
                    let caseOnlyRename = validName.lowercased() == entry.fileName.lowercased()
                    guard caseOnlyRename || !FileManager.default.fileExists(atPath: destURL.path) else {
                        return .failure(FailureMessage(message: "已存在同名主题文件: \(validName)"))
                    }
                    try FileManager.default.moveItem(at: entry.url, to: destURL)
                    let renamed = ThemeFileEntry(path: destURL.standardizedFileURL.path,
                                                 fileName: validName,
                                                 size: entry.size,
                                                 modifiedAt: entry.modifiedAt,
                                                 validation: entry.validation)
                    return .success(renamed)
                } catch {
                    return .failure(FailureMessage(message: error.localizedDescription))
                }
            }.value
            switch outcome {
            case .success(let renamed):
                if self.importedThemePath == entry.path {
                    self.importedThemePath = renamed.path
                    self.importedThemeName = renamed.fileName
                }
                self.replaceLocalThemeFile(renamed, removing: entry.path)
                self.log("本机主题文件已重命名: \(entry.fileName) -> \(renamed.fileName)")
            case .failure(let failure):
                self.log("[ERR] 重命名失败: \(failure.message)")
                self.notice = "重命名失败: \(failure.message)"
            }
        }
    }

    func deleteThemeFile(_ entry: ThemeFileEntry) {
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                do {
                    try FileManager.default.removeItem(atPath: entry.path)
                    return nil
                } catch {
                    return FailureMessage(message: error.localizedDescription)
                }
            }.value
            if let failure = failure {
                self.log("[ERR] 删除本机主题文件失败: \(failure.message)")
                self.notice = "删除失败: \(failure.message)"
                return
            }
            if self.importedThemePath == entry.path {
                self.importedThemeData = nil
                self.importedThemeName = nil
                self.importedThemePath = nil
            }
            self.localThemeFiles.removeAll { $0.path == entry.path }
            self.log("已删除本机主题文件: \(entry.fileName)")
        }
    }

    // MARK: - Operation coordination

    private func operationTitle(_ state: OperationState) -> String {
        switch state {
        case .idle: return "空闲"
        case .connecting: return "蓝牙连接/配对"
        case .wifi: return "Wi-Fi 操作"
        case .flashing: return "刷机"
        case .theme: return "主题操作"
        }
    }

    func conflictReason(for target: OperationState) -> String? {
        if gate.current != .idle && gate.current != target {
            return "\(operationTitle(gate.current))进行中，请等待完成后再操作"
        }
        if (target == .flashing || target == .theme) && gate.inCooldown() {
            let remaining = cooldownRemaining > 0 ? cooldownRemaining : Int(ceil(gate.cooldownRemaining()))
            return "仪表重启校验中，请等待冷却倒计时结束（剩余 \(remaining) 秒）"
        }
        return nil
    }

    var flashConflictReason: String? { conflictReason(for: .flashing) }
    var themeConflictReason: String? { conflictReason(for: .theme) }
    var wifiConflictReason: String? { conflictReason(for: .wifi) }

    var disconnectBlockReason: String? {
        switch operation {
        case .flashing: return "刷机进行中，暂不可断开蓝牙连接"
        case .theme: return "主题操作进行中，暂不可断开蓝牙连接"
        default: return nil
        }
    }

    @discardableResult
    func beginOperation(_ target: OperationState) -> Bool {
        guard gate.begin(target) else { return false }
        operation = target
        return true
    }

    func endOperation(_ target: OperationState) {
        gate.end(target)
        operation = gate.current
    }

    @discardableResult
    func rejectOperation(_ target: OperationState, action: String) -> String {
        let reason = conflictReason(for: target)
            ?? (gate.current == target ? "\(operationTitle(target))正在进行中，请稍候" : "当前无法执行\(action)")
        log("[ERR] \(reason)")
        return reason
    }

    // MARK: - Flash interruption guard (F1)

    /// True while a guarded operation (firmware flash / theme upload) runs.
    var isFlashGuardActive: Bool { flashGuardActive != nil }

    var flashGuardActiveTitle: String { flashGuardActive?.title ?? "" }

    /// Honest warning shown as a strong banner during guarded operations.
    var flashGuardBannerText: String? {
        guard let active = flashGuardActive else { return nil }
        var parts: [String] = []
        switch active {
        case .firmwareFlash:
            parts.append("固件刷写进行中：已临时关闭自动锁屏。")
        case .themeUpload:
            parts.append("主题上传进行中：已临时关闭自动锁屏。")
        }
        if flashGuardLowBattery {
            parts.append("设备电量低于 20%，请立即连接电源。")
        }
        if flashGuardBackgrounded {
            parts.append("App 已进入过后台/锁屏，连接可能已中断，返回后将如实显示会话状态。")
        }
        parts.append(FlashGuard.honestLimitationCopy)
        return parts.joined(separator: " ")
    }

    var flashGuardBackConfirmation: String? {
        flashGuard.backConfirmationMessage
    }

    private func applyGuardSideEffects() {
        let guarding = flashGuard.shouldDisableIdleTimer
        FlashGuardSystemObserver.setIdleTimerDisabled(guarding)
        if guarding {
            FlashGuardNotifier.shared.requestAuthorizationIfNeeded()
        }
        flashGuardActive = flashGuard.activeOperation
        flashGuardWarnings = flashGuard.warnings
        flashGuardBackgrounded = flashGuard.isInBackground
        flashGuardLowBattery = flashGuard.lowBatteryWarned
    }

    private func beginFlashGuard(_ operation: FlashGuard.Operation) {
        _ = flashGuard.begin(operation)
        FlashLiveActivityController.shared.start(
            operation: operation,
            stage: operation == .firmwareFlash ? flashStage : themeStage,
            progress: operation == .firmwareFlash ? flashProgress : themeProgress,
            detail: operation == .firmwareFlash ? flashStats : "")
        flashGuardResumeMessage = nil
        flashGuardResumeStatus = .idle
        applyGuardSideEffects()
        log("中断守护已启用: \(operation.title)（临时关闭自动锁屏；iOS 无法阻止锁屏/来电/系统中断）")
    }

    private func finishFlashGuardSuccess(_ operation: FlashGuard.Operation, detail: String) {
        guard flashGuard.activeOperation == operation else { return }
        let notification = flashGuard.complete()
        FlashLiveActivityController.shared.finish(success: true, detail: detail)
        applyGuardSideEffects()
        log("\(operation.title)完成: \(detail)")
        if let notification = notification {
            log("本地通知: \(notification.title) — \(notification.body)")
            FlashGuardNotifier.shared.deliver(notification)
        }
    }

    private func finishFlashGuardFailure(_ operation: FlashGuard.Operation, reason: String) {
        guard flashGuard.activeOperation == operation else { return }
        let notification = flashGuard.fail(reason: reason)
        FlashLiveActivityController.shared.finish(success: false, detail: reason)
        applyGuardSideEffects()
        if let notification = notification {
            log("[WARN] 本地通知: \(notification.title) — \(notification.body)")
            FlashGuardNotifier.shared.deliver(notification)
        }
    }

    /// Called from scenePhase transitions in the App layer.
    func handleScenePhaseChange(isActive: Bool) {
        if isActive {
            guard flashGuard.isInBackground else { return }
            let status = flashGuard.noteReturnedToForeground()
            applyGuardSideEffects()
            flashGuardResumeStatus = status
            flashGuardResumeMessage = status.message
            if let message = status.message {
                log("[守护] \(message)")
            }
        } else {
            guard let warning = flashGuard.noteLeftForeground() else { return }
            applyGuardSideEffects()
            log("[WARN] \(warning.message)")
        }
    }

    private func handleBatteryLevel(_ percent: Double) {
        if let warning = flashGuard.batteryLevelChanged(percent) {
            applyGuardSideEffects()
            log("[WARN] \(warning.message)")
        }
    }

    /// Pushes the current flash/theme progress to the Live Activity (Dynamic Island / Lock Screen, build54).
    private func syncLiveActivity() {
        guard let operation = flashGuardActive else { return }
        switch operation {
        case .firmwareFlash:
            FlashLiveActivityController.shared.update(
                stage: flashStage, progress: flashProgress, detail: flashStats)
        case .themeUpload:
            FlashLiveActivityController.shared.update(
                stage: themeStage, progress: themeProgress, detail: "")
        }
    }

    /// Clears the post-return resume banner once acknowledged.
    func acknowledgeFlashGuardResume() {
        flashGuardResumeMessage = nil
        flashGuardResumeStatus = .idle
    }

    #if DEBUG
    /// Screenshot / preview demo state for the interruption guard.
    func applyDemoFlashGuard(_ mode: String) {
        switch mode {
        case "active":
            beginFlashGuard(.firmwareFlash)
        case "lowbattery":
            beginFlashGuard(.firmwareFlash)
            handleBatteryLevel(14)
        case "background":
            beginFlashGuard(.firmwareFlash)
            handleScenePhaseChange(isActive: false)
        case "background_low":
            beginFlashGuard(.themeUpload)
            handleScenePhaseChange(isActive: false)
            handleBatteryLevel(12)
        case "resumed_active":
            beginFlashGuard(.firmwareFlash)
            _ = flashGuard.noteLeftForeground()
            applyGuardSideEffects()
            handleScenePhaseChange(isActive: true)
        case "resumed_failed":
            beginFlashGuard(.themeUpload)
            _ = flashGuard.noteLeftForeground()
            applyGuardSideEffects()
            handleScenePhaseChange(isActive: true)
            finishFlashGuardFailure(.themeUpload, reason: "TCP 连接车机 192.168.1.1:16868 超时")
            flashGuardResumeStatus = .failed(.themeUpload, reason: "TCP 连接车机 192.168.1.1:16868 超时")
            flashGuardResumeMessage = flashGuardResumeStatus.message
        default:
            break
        }
    }
    #endif

    // MARK: - BLE actions

    func toggleScan() {
        if scanning {
            session.stopScan()
            scanning = false
            return
        }
        devices = []
        autoConnectAttemptedSerial = nil
        session.startScan()
        scanning = true
        statusText = "正在扫描附近九号车辆..."
        statusColor = Palette.blue
    }

    /// 设备列表更新：把「我的车」置顶；自动连接开启且操作互斥锁空闲时自动连接并尝试自动登录。
    private func handleDiscoveredDevices(_ list: [DiscoveredDevice]) {
        devices = VehicleMemory.pinOrder(list,
                                         advertisedName: { $0.name },
                                         rememberedSerial: rememberedVehicleSerial)
        if pipelineMachine.isRunning,
           pipelineMachine.stage == .reconnectVerify,
           operation == .idle, !busy, !authenticated,
           let expected = pipelineReconnectName,
           pipelineReconnectAttemptedName != expected,
           let device = list.first(where: {
               VehicleMemory.matches(advertisedName: $0.name, rememberedSerial: expected) || $0.name == expected
           }) {
            pipelineReconnectAttemptedName = expected
            log("一键刷机: 发现仪表 \(device.name)，自动重连以核对 TFT 版本")
            connect(device)
            return
        }
        guard let serial = VehicleMemory.shouldAutoConnect(autoConnectEnabled: autoConnectRememberedVehicle,
                                                           rememberedSerial: rememberedVehicleSerial,
                                                           advertisedNames: list.map(\.name),
                                                           isIdle: operation == .idle && !busy && identity == nil && !authenticated,
                                                           alreadyAttempted: autoConnectAttemptedSerial == rememberedVehicleSerial) else {
            return
        }
        guard let device = list.first(where: { VehicleMemory.matches(advertisedName: $0.name, rememberedSerial: serial) }) else {
            return
        }
        autoConnectAttemptedSerial = serial
        log("检测到「我的车」\(serial)，按开关设置自动连接...")
        connect(device)
    }

    private func rememberVehicle(_ serial: String) {
        guard let normalized = VehicleMemory.normalizeSerial(serial) else { return }
        guard vehicleMemory.rememberedSerial != normalized else { return }
        vehicleMemory.rememberedSerial = normalized
        rememberedVehicleSerial = normalized
        log("已记住我的车: \(normalized)")
    }

    func forgetRememberedVehicle() {
        vehicleMemory.rememberedSerial = nil
        rememberedVehicleSerial = nil
        autoConnectAttemptedSerial = nil
        log("已忘记我的车，扫描到该车辆时不再置顶或自动连接")
    }

    func setAutoConnectRememberedVehicle(_ enabled: Bool) {
        vehicleMemory.autoConnectEnabled = enabled
        autoConnectRememberedVehicle = enabled
        log(enabled ? "已开启「自动连接我的车」" : "已关闭「自动连接我的车」")
    }

    func connect(_ device: DiscoveredDevice) {
        guard beginOperation(.connecting) else {
            _ = rejectOperation(.connecting, action: "连接")
            return
        }
        lastConnectedDevice = device
        scanStop()
        resetVehicleScopedState()
        busy = true
        statusText = "正在连接 \(device.name)..."
        statusColor = Palette.blue
        Task {
            do {
                try await session.connect(device)
            } catch {
                self.busy = false
                self.endOperation(.connecting)
                self.statusText = error.localizedDescription
                self.statusColor = Palette.red
                self.log("[ERR] \(error.localizedDescription)")
                self.pipelineHandleConnectFailure(error.localizedDescription)
            }
        }
    }

    private func scanStop() {
        session.stopScan()
        scanning = false
    }

    /// 换车/断开后清空与上一台车绑定的状态，避免用旧车 IP/主题目录误操作。
    private func resetVehicleScopedState() {
        authenticated = false
        identity = nil
        tftVersionRaw = nil
        disVersionRaw = nil
        vehicleStatusSnapshot = nil
        restoreCachedVehicleStatusIfNeeded()
        vehicleStatusRefreshing = false
        vehicleStatusError = nil
        vehicleStatusRequestID = nil
        wifiInfo = nil
        dataFileEntries = []
        dataFileHost = nil
        dataFileError = nil
        dataFileUnsupported = false
        dataFileNotice = nil
        dataFilePath = "/data/mios"
        connectionSelfCheckItems = []
        autoHotspotChainAttempted = false
        tftIP = ""
        tftPort = "16868"
        wifiStatus = "Wi-Fi 通道状态: 待建立"
        resetHotspotFlow()
        if !themeBusy {
            catalog = nil
            dataStat = nil
            dataStatUnsupported = false
            themeStage = "主题传输状态: 待命"
            themeProgress = 0
            themeFailed = false
        }
        if !flashing {
            flashStage = "状态: 待命"
            flashProgress = 0
            flashStats = "进度: 0% | 速率: - | 剩余: -"
            flashFailed = false
        }
    }

    func disconnect() {
        if let reason = disconnectBlockReason {
            log("[ERR] \(reason)")
            return
        }
        if let joiner = hotspotJoiner {
            joiner.cancel()
            hotspotJoiner = nil
        }
        if wifiBusy {
            wifiBusy = false
            endOperation(.wifi)
        }
        if operation == .connecting {
            endOperation(.connecting)
        }
        session.disconnect()
        resetVehicleScopedState()
        busy = false
        statusText = "已断开车辆连接"
        statusColor = Palette.muted
    }

    private func handleIdentity(_ identity: VehicleIdentity) {
        self.identity = identity
        busy = false
        rememberVehicle(identity.serial)
        if let saved = keyStore.load(identifier: identity.serial), identity.savedKeyOnVehicle {
            log("检测到本机已保存密钥，尝试自动认证...")
            pipelineHandleIdentity(identity, hasSavedKey: true)
            attemptAutoLogin(identity: identity, key: saved)
        } else {
            statusText = "已识别车辆，请点击「临时配对」并按车把键确认"
            statusColor = Palette.amber
            endOperation(.connecting)
            pipelineHandleIdentity(identity, hasSavedKey: false)
        }
    }

    private func attemptAutoLogin(identity: VehicleIdentity, key: [UInt8]) {
        Task {
            do {
                try await session.login(identity: identity, key: key)
            } catch {
                let kind = AutoLoginPolicy.classify(error)
                self.log("[ERR] 自动认证未通过 (\(kind)): \(error.localizedDescription)")
                // 若连接已断开（handleDisconnected 已清空 identity 并设置状态），不要覆盖断开状态。
                let disconnected = self.identity == nil || self.identity?.serial != identity.serial
                if AutoLoginPolicy.shouldDeleteSavedKey(for: error) {
                    self.keyStore.remove(identifier: identity.serial)
                    self.savedKeyCount = self.keyStore.count()
                    if !disconnected {
                        self.statusText = "已清除无效密钥，请直接点击「临时配对」并按车把键确认"
                        self.statusColor = Palette.amber
                    }
                } else if !disconnected {
                    self.statusText = AutoLoginPolicy.retryStatusText(for: error)
                    self.statusColor = Palette.amber
                }
                self.endOperation(.connecting)
                self.pipelineHandleAuthFailure(error)
            }
        }
    }

    func pair() {
        guard let identity = identity else { return }
        guard !busy, beginOperation(.connecting) else {
            _ = rejectOperation(.connecting, action: "临时配对")
            return
        }
        busy = true
        statusText = "正在临时配对，请准备按车把键..."
        statusColor = Palette.amber
        Task {
            do {
                let key = try await session.pair(identity: identity)
                self.keyStore.save(identifier: identity.serial, key: key)
                self.savedKeyCount = self.keyStore.count()
                self.log("临时配对成功，密钥已保存到钥匙串")
                self.scheduleAutoHotspotAfterPairing()
            } catch {
                self.busy = false
                self.endOperation(.connecting)
                self.statusText = "临时配对失败: \(error.localizedDescription)"
                self.statusColor = Palette.red
                self.log("[ERR] \(error.localizedDescription)")
                self.pipelineHandlePairFailure(error.localizedDescription)
            }
        }
    }

    private func handleAuthenticated() {
        authenticated = true
        busy = false
        statusText = "已认证连接 (Encryption2 就绪)"
        statusColor = Palette.green
        log("Encryption2 认证成功！正在探测 DIS 0x01 与 TFT 0x23 版本...")
        Task {
            let versions = await session.probeVersions()
            self.tftVersionRaw = versions.tft
            self.disVersionRaw = versions.dis
            if let tft = versions.tft {
                self.log("TFT (0x23) reg 0x01 = 0x\(AppModel.hex4(tft)) (\(NinebotVersion.format(tft)))")
            }
            if let dis = versions.dis {
                self.log("DIS (0x01) reg 0x1A = 0x\(AppModel.hex4(dis)) (\(NinebotVersion.format(dis)))")
            }
            self.endOperation(.connecting)
            if self.pendingPostFlashVerify {
                self.evaluatePostFlashVerify()
            }
            self.pipelineHandleAuthenticated()
            self.maybeAutoReadWifiAfterAuth()
        }
    }

    /// build3：扫描到车机自动连接、自动认证后，自动读 Wi-Fi 参数并连热点，不用手动点。
    private func maybeAutoReadWifiAfterAuth() {
        guard ScanAutoHotspotPolicy.shouldAutoReadWifiAfterAuth(
            autoJoinEnabled: autoJoinHotspotAfterRead,
            pipelineRunning: pipelineMachine.isRunning,
            pendingPostFlashVerify: pendingPostFlashVerify,
            alreadyAttempted: autoHotspotChainAttempted,
            hotspotStage: hotspotMachine.stage) else { return }
        guard authenticated, operation == .idle, !wifiBusy else { return }
        autoHotspotChainAttempted = true
        log("[热点] 已认证，自动读取车机 Wi-Fi 参数并连接热点（无需手动点）...")
        readWifiInfo()
    }

    /// 配对成功后自动读 Wi-Fi 参数并加入热点，不用手动点「通过蓝牙读取车机 Wi-Fi 参数」。
    private func scheduleAutoHotspotAfterPairing() {
        autoHotspotChainAttempted = false
        Task {
            for _ in 0..<40 {
                if authenticated, operation == .idle, !wifiBusy { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            guard authenticated, operation == .idle, !wifiBusy else { return }
            guard ScanAutoHotspotPolicy.shouldAutoReadWifiAfterPairing(
                autoJoinEnabled: autoJoinHotspotAfterRead,
                pipelineRunning: pipelineMachine.isRunning,
                pendingPostFlashVerify: pendingPostFlashVerify,
                hotspotStage: hotspotMachine.stage) else {
                if !autoJoinHotspotAfterRead {
                    log("[热点] 配对成功；「读取后自动连接热点」已关闭，等待手动读取 Wi-Fi 参数")
                }
                return
            }
            autoHotspotChainAttempted = true
            log("[热点] 配对成功，自动读取车机 Wi-Fi 参数并加入热点（无需手动点读取）...")
            readWifiInfo()
        }
    }

    private func handleDisconnected(_ reason: String) {
        resetVehicleScopedState()
        busy = false
        if operation == .connecting {
            endOperation(.connecting)
        }
        if let joiner = hotspotJoiner {
            joiner.cancel()
            hotspotJoiner = nil
        }
        if wifiBusy {
            wifiBusy = false
            endOperation(.wifi)
        }
        statusText = reason
        statusColor = Palette.muted
        pipelineHandleDisconnected(reason)
    }

    // MARK: - Wi-Fi

    func setAutoJoinHotspotAfterRead(_ enabled: Bool) {
        autoJoinHotspotAfterRead = enabled
        hotspotPreferences.autoJoinEnabled = enabled
        log(enabled ? "已开启「读取后自动连接热点」" : "已关闭「读取后自动连接热点」")
    }

    #if DEBUG
    /// 截图/预览用：把热点状态机放到指定阶段，仅 DEBUG 构建存在。
    func applyDemoHotspot(stage: HotspotAutoJoinStage,
                          detail: String,
                          fallbackReason: String? = nil,
                          passwordCopied: Bool = false,
                          manualPolling: Bool = false,
                          timedOut: Bool = false,
                          busy: Bool = false) {
        hotspotStage = stage
        hotspotFailure = nil
        hotspotFallbackReason = fallbackReason
        hotspotFallbackPasswordCopied = passwordCopied
        hotspotManualPollingActive = manualPolling
        hotspotFallbackTimedOut = timedOut
        wifiBusy = busy
        wifiStatus = hotspotStatusText(stage, detail: detail)
    }
    #endif

    private func hotspotStatusText(_ stage: HotspotAutoJoinStage, detail: String) -> String {
        switch stage {
        case .idle:
            return "Wi-Fi 通道状态: 待建立"
        case .parametersRead:
            return "Wi-Fi 通道状态: [已读取参数] \(detail)"
        case .connecting:
            return "Wi-Fi 通道状态: [正在连接热点] \(detail)"
        case .verifying:
            return "Wi-Fi 通道状态: [已连接/验证中] \(detail)"
        case .ready:
            return "Wi-Fi 通道状态: [可刷机/可传主题] \(detail)"
        case .fallback:
            return "Wi-Fi 通道状态: [已读取参数] 自动连接未成功，等待手动连接：\(detail)"
        case .failed:
            return "Wi-Fi 通道状态: [已读取参数] 等待手动连接超时：\(detail)"
        }
    }

    private func syncHotspotStage() {
        hotspotStage = hotspotMachine.stage
        hotspotFailure = hotspotMachine.failure
        hotspotManualPollingActive = hotspotMachine.manualPollingActive
    }

    private func resetHotspotFlow() {
        hotspotMachine.reset()
        hotspotFallbackReason = nil
        hotspotFallbackPasswordCopied = false
        hotspotFallbackTimedOut = false
        syncHotspotStage()
    }

    func readWifiInfo() {
        guard authenticated else {
            log("[ERR] 请先完成蓝牙连接与认证")
            return
        }
        guard beginOperation(.wifi) else {
            let reason = rejectOperation(.wifi, action: "读取 Wi-Fi 参数")
            wifiStatus = "Wi-Fi 通道状态: \(reason)"
            return
        }
        if let joiner = hotspotJoiner {
            joiner.cancel()
            hotspotJoiner = nil
        }
        resetHotspotFlow()
        wifiBusy = true
        wifiStatus = "Wi-Fi 通道状态: 正在读取车机 Wi-Fi 参数..."
        Task {
            var startedAutoJoin = false
            var readInfo: TftWifiInfo?
            var readError: String?
            do {
                let info = try await session.readTftWifiInfo()
                readInfo = info
                self.wifiInfo = info
                self.tftIP = info.ip
                self.tftPort = String(info.otaPort)
                self.log("[Wi-Fi 信息] SSID: \(info.ssid.isEmpty ? "(空)" : info.ssid) | 密码: \(info.password.isEmpty ? "(空)" : "****") | IP: \(info.ip) | 端口: \(info.otaPort)")
                let autoJoinWanted = self.hotspotMachine.parametersRead(autoJoinEnabled: self.autoJoinHotspotAfterRead)
                self.syncHotspotStage()
                let host = info.ip.trimmingCharacters(in: .whitespaces)
                if autoJoinWanted {
                    let eligible = HotspotAutoJoinPolicy.shouldAutoJoin(enabled: true,
                                                                       ssid: info.ssid,
                                                                       host: host,
                                                                       port: info.otaPort)
                    if !eligible {
                        self.wifiStatus = self.hotspotStatusText(.parametersRead, detail: "已读取参数，但 SSID 为空或 IP/端口无效，无法自动连接热点；请检查后点「加入热点」")
                        self.log("[WARN] 已读取参数，但 SSID 为空或 IP/端口无效，跳过自动连接热点")
                    } else if self.operation != .wifi {
                        let reason = self.conflictReason(for: .wifi) ?? "操作互斥锁被占用"
                        self.wifiStatus = self.hotspotStatusText(.parametersRead, detail: "自动连接热点已跳过：\(reason)")
                        self.log("[WARN] 自动连接热点已跳过：\(reason)")
                    } else {
                        self.wifiStatus = self.hotspotStatusText(.parametersRead, detail: "SSID \(info.ssid) · 即将自动连接热点...")
                        self.log("[热点] 已读取参数，自动连接热点已开启，无需手动确认")
                        self.startHotspotJoin(info: info, automatic: true)
                        startedAutoJoin = true
                    }
                } else {
                    self.wifiStatus = self.hotspotStatusText(.parametersRead, detail: "SSID \(info.ssid) · 自动连接热点已关闭；点「加入热点」或手动连接")
                    self.log("已读取参数；「读取后自动连接热点」已关闭，等待手动加入热点")
                }
            } catch {
                readError = error.localizedDescription
                self.wifiStatus = "读取车机 Wi-Fi 信息失败: \(error.localizedDescription)"
                self.log("[ERR] \(error.localizedDescription)")
            }
            if !startedAutoJoin {
                self.wifiBusy = false
                self.endOperation(.wifi)
            }
            self.onWifiInfoRead?(readInfo, readError, startedAutoJoin)
        }
    }

    /// 一键加入车机热点并实测是否真的连上（系统 API 需要签名带 HotspotConfiguration entitlement）。
    func joinHotspot() {
        guard let info = wifiInfo, !info.ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            wifiStatus = "Wi-Fi 通道状态: 还没有车机 SSID，请先点「通过蓝牙读取车机 Wi-Fi 参数」"
            log("[ERR] 未读到车机 SSID，无法加入热点")
            return
        }
        guard beginOperation(.wifi) else {
            let reason = rejectOperation(.wifi, action: "加入热点")
            wifiStatus = "Wi-Fi 通道状态: \(reason)"
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard HotspotAutoJoinPolicy.isValidIPv4(host) else {
            endOperation(.wifi)
            let message = "车机 IP「\(host.isEmpty ? "(空)" : host)」无效，请先读取车机 Wi-Fi 参数或填写正确的 IPv4 地址"
            wifiStatus = "Wi-Fi 通道状态: \(message)"
            log("[ERR] \(message)")
            return
        }
        let port = Int(tftPort.trimmingCharacters(in: .whitespaces)) ?? 16868
        guard (1...65535).contains(port) else {
            endOperation(.wifi)
            let message = "车机端口 \(port) 无效，请先读取车机 Wi-Fi 参数"
            wifiStatus = "Wi-Fi 通道状态: \(message)"
            log("[ERR] \(message)")
            return
        }
        hotspotFallbackReason = nil
        hotspotFallbackPasswordCopied = false
        hotspotFallbackTimedOut = false
        if hotspotMachine.stage == .idle || hotspotMachine.stage == .ready || hotspotMachine.stage == .failed {
            hotspotMachine.parametersRead(autoJoinEnabled: autoJoinHotspotAfterRead)
        }
        startHotspotJoin(info: info, automatic: false)
    }

    private func startHotspotJoin(info: TftWifiInfo, automatic: Bool) {
        let host = info.ip.trimmingCharacters(in: .whitespaces)
        let port = info.otaPort
        if let existing = hotspotJoiner {
            existing.cancel()
            hotspotJoiner = nil
        }
        hotspotMachine.beginConnecting()
        syncHotspotStage()
        hotspotFallbackReason = nil
        hotspotFallbackPasswordCopied = false
        hotspotFallbackTimedOut = false
        wifiBusy = true
        wifiStatus = hotspotStatusText(.connecting, detail: "\(automatic ? "自动" : "")加入热点 \(info.ssid) → \(host):\(port) ...")
        log("[热点] \(automatic ? "自动" : "手动")请求加入 SSID=\(info.ssid)，随后等待 Wi-Fi 关联并实测 \(host):\(port)")

        let joiner = HotspotJoiner()
        joiner.onProgress = { [weak self, weak joiner] msg in
            Task { @MainActor in
                guard let self, let joiner, self.hotspotJoiner === joiner else { return }
                self.log("[热点] \(msg)")
                if self.hotspotStage == .connecting || self.hotspotStage == .verifying {
                    self.wifiStatus = self.hotspotStatusText(self.hotspotStage, detail: msg)
                }
            }
        }
        joiner.onAssociated = { [weak self, weak joiner] address in
            Task { @MainActor in
                guard let self, let joiner, self.hotspotJoiner === joiner else { return }
                if self.hotspotMachine.stage == .fallback || self.hotspotMachine.stage == .failed {
                    self.hotspotMachine.manualConnectionDetected()
                } else {
                    self.hotspotMachine.beginVerifying()
                }
                self.syncHotspotStage()
                self.wifiStatus = self.hotspotStatusText(.verifying, detail: "检测到车机 Wi-Fi 地址 \(address)，正在验证 \(host):\(port)...")
            }
        }
        joiner.onFallback = { [weak self, weak joiner] fallback in
            Task { @MainActor in
                guard let self, let joiner, self.hotspotJoiner === joiner else { return }
                self.hotspotMachine.enterFallback(fallback.classification)
                self.syncHotspotStage()
                self.hotspotFallbackReason = fallback.reason
                self.hotspotFallbackPasswordCopied = fallback.passwordCopied
                self.hotspotFallbackTimedOut = false
                let copiedText = fallback.passwordCopied ? "密码已自动复制；" : ""
                self.wifiStatus = self.hotspotStatusText(.fallback, detail: "\(fallback.reason)。\(copiedText)点「打开 Wi-Fi 设置」手动连接 \(fallback.ssid)，App 将在最多 \(Int(fallback.timeout)) 秒内自动检测并继续")
                self.log("[WARN] [热点] 自动加入未成功（\(fallback.reason)），进入手动兜底：已复制密码=\(fallback.passwordCopied)，等待手动连接最长时间 \(Int(fallback.timeout)) 秒")
            }
        }
        hotspotJoiner = joiner
        joiner.join(ssid: info.ssid, password: info.password, host: host, port: port) { [weak self, weak joiner] outcome in
            Task { @MainActor in
                guard let self, let joiner, self.hotspotJoiner === joiner else { return }
                self.hotspotJoiner = nil
                self.finishHotspotJoin(outcome: outcome, info: info, automatic: automatic)
            }
        }
    }

    private func finishHotspotJoin(outcome: HotspotJoiner.Outcome, info: TftWifiInfo, automatic: Bool) {
        wifiBusy = false
        endOperation(.wifi)
        if outcome.joined {
            hotspotMachine.reachable()
            syncHotspotStage()
            hotspotFallbackReason = nil
            hotspotFallbackPasswordCopied = false
            hotspotFallbackTimedOut = false
            let address = outcome.address.map { " · 手机地址 \($0)" } ?? ""
            wifiStatus = hotspotStatusText(.ready, detail: outcome.message + address)
            log("[热点] 连通验证通过: \(outcome.message)")
            continueAfterHotspotReady(info: info)
        } else {
            hotspotMachine.manualPollingTimedOut(outcome.classification)
            syncHotspotStage()
            hotspotFallbackTimedOut = true
            hotspotFallbackReason = outcome.message
            wifiStatus = hotspotStatusText(.failed, detail: outcome.message)
            log("[WARN] [热点] 加入失败/等待手动连接超时: \(outcome.message)")
            hotspotFailureHandler?(outcome.message)
        }
    }

    /// 热点连通后的统一出口：流水线在等待时由流水线继续；否则自动刷新主题目录。
    private func continueAfterHotspotReady(info: TftWifiInfo) {
        if let handler = hotspotReadyHandler {
            hotspotReadyHandler = nil
            handler()
            return
        }
        guard !tftIP.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        log("[热点] 热点已就绪，自动刷新主题目录...")
        refreshCatalog()
    }

    /// 打开本 App 的系统设置页，「本地网络」权限开关在那里。
    func openAppSettings() {
        HotspotJoiner.openAppSettings()
    }

    /// 直接跳到系统「无线局域网」设置页。
    func openWifiSettings() {
        HotspotJoiner.openWifiSettings()
    }

    func testWifiChannel() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        let port = UInt16(tftPort.trimmingCharacters(in: .whitespaces)) ?? 16868
        guard !host.isEmpty else { return }
        guard beginOperation(.wifi) else {
            let reason = rejectOperation(.wifi, action: "测试 Wi-Fi 连通")
            wifiStatus = "Wi-Fi 通道状态: \(reason)"
            return
        }
        wifiBusy = true
        wifiStatus = "Wi-Fi 通道状态: 正在测试 TCP \(host):\(port) ..."
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> WifiProbeOutcome in
                let started = Date()
                let link = TcpOtaLink(host: host, port: port)
                do {
                    try link.open(timeout: 4.5)
                    let rtt = Int(Date().timeIntervalSince(started) * 1000)
                    link.close()
                    return WifiProbeOutcome(rtt: rtt, error: nil)
                } catch {
                    link.close()
                    return WifiProbeOutcome(rtt: nil, error: error.localizedDescription)
                }
            }.value
            self.wifiBusy = false
            self.endOperation(.wifi)
            if let rtt = outcome.rtt {
                self.wifiStatus = "Wi-Fi 通道已就绪: \(host):\(port) (延迟 \(rtt) ms) [可直接刷机]"
                self.log("TCP \(host):\(port) 已连通，延迟 \(rtt) ms")
            } else {
                let message = outcome.error ?? "未知错误"
                self.wifiStatus = "TCP 未连通 (\(message))"
                self.log("[ERR] \(message)")
            }
        }
    }

    // MARK: - Firmware

    nonisolated private static func readImportedFile(url: URL, maxBytes: Int) -> ImportOutcome {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey])
            if let size = values.fileSize, size > maxBytes {
                return .tooLarge(size)
            }
            let data = [UInt8](try Data(contentsOf: url))
            guard data.count <= maxBytes else {
                return .tooLarge(data.count)
            }
            let modified = values.contentModificationDate ?? values.creationDate ?? Date.distantPast
            let mtime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
            let stamp = "\(url.standardizedFileURL.path)|\(data.count)|\(mtime)"
            return .success(ImportedFile(data: data, stamp: stamp, modifiedAt: modified))
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    func pickFirmwareFile(url: URL) {
        guard !url.hasDirectoryPath else {
            let message = "选到的是文件夹，请选择 .bin 固件文件"
            log("[ERR] \(message)")
            notice = message
            return
        }
        let name = url.lastPathComponent
        let maxBytes = AppModel.maxFirmwareImportBytes
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                AppModel.readImportedFile(url: url, maxBytes: maxBytes)
            }.value
            switch outcome {
            case .success(let file):
                self.importedFirmwareData = file.data
                self.importedFirmwareName = name
                self.importedFirmwareStamp = file.stamp
                self.firmwareChoice = .custom
                self.confirmedForceFlashCacheKey = nil
                if file.data.count >= 4, Array(file.data[0..<4]) == Array("D2X5".utf8) {
                    let message = "已载入本地固件 \(name) (\(file.data.count) B)"
                    self.log(message)
                    self.notice = message
                } else {
                    let message = "已载入 \(name) (\(file.data.count) B)，但不是明文 D2X5 包；可点「校验固件包」查看原因，或开启「强制刷入」不检查包头（需免责确认）"
                    self.log(message)
                    self.notice = message
                }
            case .tooLarge(let size):
                let message = "固件过大 (\(size) B)，上限 \(maxBytes) B"
                self.log("[ERR] \(message)")
                self.notice = message
            case .failure(let detail):
                let message = "读取固件失败: \(detail)"
                self.log("[ERR] \(message)")
                self.notice = message
            }
        }
    }

    nonisolated private static func loadFirmware(_ choice: FirmwareChoice,
                                                 customData: [UInt8]?,
                                                 customName: String?) throws -> LoadedFirmware {
        switch choice {
        case .mios:
            return LoadedFirmware(data: try loadBundled(miosAsset), label: AppModel.bundledAssetsManifest?.firmwareLoadedLabel ?? "米系 mios-tft")
        case .stock:
            return LoadedFirmware(data: try loadBundled(stockAsset), label: "原厂 2.5.15 回滚包")
        case .custom:
            guard let data = customData, let name = customName else {
                throw NinebotError.validation("请先选择本地固件文件")
            }
            return LoadedFirmware(data: data, label: name)
        }
    }

    nonisolated private static func loadBundled(_ asset: FirmwareAsset) throws -> [UInt8] {
        guard let url = bundledURL(asset.resourceName, "bin") else {
            throw NinebotError.validation("内置固件 \(asset.resourceName).bin 缺失，请改用本地导入")
        }
        let data = [UInt8](try Data(contentsOf: url))
        guard data.count == asset.expectedSize else {
            throw NinebotError.validation("文件大小不匹配: \(data.count) != \(asset.expectedSize)")
        }
        let sha = Hex.encode(SHA256Hash.hash(data))
        guard sha.caseInsensitiveCompare(asset.expectedSha256) == .orderedSame else {
            throw NinebotError.validation("SHA-256 校验失败: \(sha)")
        }
        return data
    }

    nonisolated private static func firmwareCacheKey(choice: FirmwareChoice,
                                                     customStamp: String?,
                                                     customName: String?,
                                                     customDataCount: Int) -> String {
        switch choice {
        case .mios:
            return "mios|\(miosAsset.resourceName)|\(miosAsset.expectedSize)|\(miosAsset.expectedSha256)"
        case .stock:
            return "stock|\(stockAsset.resourceName)|\(stockAsset.expectedSize)|\(stockAsset.expectedSha256)"
        case .custom:
            return "custom|\(customStamp ?? "")|\(customName ?? "")|\(customDataCount)"
        }
    }

    /// 在后台线程完成读盘 + SHA-256 + ZIP/D2X5/分区 MD5 校验；key 命中时直接复用结果。
    nonisolated private static func validateFirmware(choice: FirmwareChoice,
                                                     customData: [UInt8]?,
                                                     customName: String?,
                                                     cacheKey: String,
                                                     cached: ValidatedFirmware?,
                                                     force: Bool = false) -> Result<ValidatedFirmware, FailureMessage> {
        if let cached, cached.choice == choice, cached.cacheKey == cacheKey,
           cached.info.isForced == force {
            return .success(cached)
        }
        do {
            let loaded = try loadFirmware(choice, customData: customData, customName: customName)
            let info = force
                ? try FirmwareValidator.forcedPackageInfo(loaded.data)
                : try FirmwareValidator.validate(loaded.data)
            let partitionLines = force
                ? ["强制刷入：未检查包头/结构/分区/内部 MD5，仅整包 MD5 \(Hex.encode(info.md5))"]
                : info.partitions.map { "\($0.name): \($0.size) B, md5=\(Hex.encode($0.md5))" }
            let inspection = FirmwareInspection(label: loaded.label,
                                                versionLabel: info.versionLabel,
                                                totalBytes: info.totalBytes,
                                                firmwareVersion: info.firmwareVersion,
                                                partitionLines: partitionLines)
            return .success(ValidatedFirmware(cacheKey: cacheKey,
                                              choice: choice,
                                              label: loaded.label,
                                              data: loaded.data,
                                              info: info,
                                              inspection: inspection))
        } catch {
            return .failure(FailureMessage(message: error.localizedDescription))
        }
    }

    // build49：供 VehicleHealthSupport 手动入口预校验/二次确认使用。
    func currentFirmwareCacheKeyForHealth() -> String { currentFirmwareCacheKey() }
    func validatedFirmwareCacheForHealth() -> ValidatedFirmware? { validatedFirmwareCache }
    func storeValidatedFirmwareForHealth(_ validated: ValidatedFirmware) { storeValidatedFirmware(validated) }
    func confirmedNonstandardCacheKeyForHealth() -> String? { confirmedNonstandardCacheKey }
    func confirmedNonstandardCacheKeyForHealthSet(_ key: String?) { confirmedNonstandardCacheKey = key }
    nonisolated static func validateFirmwareForHealth(choice: FirmwareChoice,
                                                      customData: [UInt8]?,
                                                      customName: String?,
                                                      cacheKey: String,
                                                      cached: ValidatedFirmware?) -> Result<ValidatedFirmware, FailureMessage> {
        validateFirmware(choice: choice, customData: customData, customName: customName,
                         cacheKey: cacheKey, cached: cached)
    }

    private func currentFirmwareCacheKey() -> String {
        AppModel.firmwareCacheKey(choice: firmwareChoice,
                                  customStamp: importedFirmwareStamp,
                                  customName: importedFirmwareName,
                                  customDataCount: importedFirmwareData?.count ?? 0)
    }

    private func storeValidatedFirmware(_ validated: ValidatedFirmware) {
        if validated.cacheKey == currentFirmwareCacheKey() {
            validatedFirmwareCache = validated
        }
    }

    /// Parses + fully validates the selected firmware package and dumps the partition table into the log, exactly lik…
    func inspectFirmware() {
        if gate.current != .idle {
            let message = "\(operationTitle(gate.current))进行中，请等待完成后再校验固件"
            flashStage = "状态: \(message)"
            log("[ERR] \(message)")
            return
        }
        let choice = firmwareChoice
        let customData = importedFirmwareData
        let customName = importedFirmwareName
        let cacheKey = currentFirmwareCacheKey()
        let cached = validatedFirmwareCache
        let force = forceFlashActive
        firmwareValidationGeneration += 1
        let generation = firmwareValidationGeneration
        flashStage = force ? "状态: 强制模式：不检查包头，仅计算整包 MD5..." : "状态: 正在解析并校验固件包..."
        flashFailed = false
        Task {
            let outcome: Result<ValidatedFirmware, FailureMessage> = await Task.detached(priority: .userInitiated) {
                AppModel.validateFirmware(choice: choice,
                                          customData: customData,
                                          customName: customName,
                                          cacheKey: cacheKey,
                                          cached: cached,
                                          force: force)
            }.value
            guard generation == self.firmwareValidationGeneration, !self.flashing else { return }
            switch outcome {
            case .success(let validated):
                self.storeValidatedFirmware(validated)
                let info = validated.inspection
                self.flashFailed = false
                if validated.info.isForced {
                    self.flashStage = "强制包信息: \(info.label) | 未检查包头 | \(info.totalBytes) B | MD5 \(Hex.encode(Array(validated.info.md5[0..<6])))…"
                    self.log("[WARN] 强制模式包信息: \(info.label), 总长 \(info.totalBytes) B，未检查包头/结构/分区")
                } else {
                    self.flashStage = "包信息: \(info.label) | 版本 \(info.versionLabel) | \(info.totalBytes) B"
                    self.log("固件包校验通过: \(info.label), fwVer=\(validated.info.firmwareVersionHex), 总长 \(info.totalBytes) B")
                }
                if let warning = FirmwareValidator.nonstandardWarning(info: validated.info, fileName: validated.label) {
                    self.log("[WARN] 非标准固件头：\(warning)")
                    self.flashStage = "包信息: \(info.label) | 版本 \(info.versionLabel)（非标准头 \(validated.info.firmwareVersionHex)，刷机需二次确认）| \(info.totalBytes) B"
                }
                for line in info.partitionLines { self.log("  · \(line)") }
            case .failure(let failure):
                self.flashFailed = true
                self.flashProgress = 0
                self.flashStats = "进度: 失败 | 速率: - | 剩余: -"
                self.flashStage = "固件包校验失败: \(failure.message)"
                self.log("[ERR] 固件包校验失败: \(failure.message)")
            }
        }
    }

    func startFlash() {
        guard !flashing else {
            log("[ERR] 当前有任务正在进行中，请稍候")
            return
        }
        if let reason = conflictReason(for: .flashing) {
            flashStage = "状态: \(reason)"
            flashFailed = false
            log("[ERR] \(reason)")
            return
        }
        if busy {
            let reason = "蓝牙连接/配对进行中，请等待完成后再刷机"
            flashStage = "状态: \(reason)"
            flashFailed = false
            log("[ERR] \(reason)")
            return
        }
        if let gateMessage = FlashPipelinePolicy.tftGateError(versionRaw: tftVersionRaw) {
            flashStage = "状态: \(gateMessage)"
            flashFailed = true
            flashProgress = 0
            flashStats = "进度: 失败 | 速率: - | 剩余: -"
            log("[ERR] \(gateMessage)")
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else {
            flashStage = "状态: 请先读取车机 Wi-Fi 参数并填入 IP"
            flashFailed = true
            flashProgress = 0
            flashStats = "进度: 失败 | 速率: - | 剩余: -"
            return
        }
        let port = UInt16(tftPort.trimmingCharacters(in: .whitespaces)) ?? 16868
        let choice = firmwareChoice
        let customData = importedFirmwareData
        let customName = importedFirmwareName
        let cacheKey = currentFirmwareCacheKey()
        let cached = validatedFirmwareCache
        let force = forceFlashActive
        if force, !forceFlashConfirmed {
            flashStage = "状态: 强制刷入未经免责倒计时确认，已拒绝刷机"
            flashFailed = true
            log("[ERR] 强制刷入未经免责确认，已拒绝")
            return
        }
        guard beginOperation(.flashing) else {
            let reason = rejectOperation(.flashing, action: "刷机")
            flashStage = "状态: \(reason)"
            return
        }
        flashing = true
        flashFailed = false
        flashProgress = 0
        flashStats = "进度: 0% | 速率: - | 剩余: -"
        flashStage = force ? "状态: 强制刷入：不检查包头，准备传输..." : "状态: 正在校验固件包..."
        beginFlashGuard(.firmwareFlash)
        firmwareValidationGeneration += 1
        let token = CancelToken()
        flashToken = token
        log("开始刷机: \(choice.shortTitle) -> \(host):\(port)")

        Task {
            let resolution = await Task.detached(priority: .userInitiated) {
                AppModel.validateFirmware(choice: choice,
                                          customData: customData,
                                          customName: customName,
                                          cacheKey: cacheKey,
                                          cached: cached,
                                          force: force)
            }.value
            let validated: ValidatedFirmware
            switch resolution {
            case .success(let value):
                self.storeValidatedFirmware(value)
                validated = value
            case .failure(let failure):
                self.finishFlashFailure(failure.message)
                return
            }
            if validated.info.isForced {
                self.log("[WARN] 强制刷入已免责确认：\(validated.label)（\(validated.inspection.totalBytes) B），不检查包头/结构/分区，风险自担")
            }
            // build49：非标准头未经二次确认一律拒绝（回滚包为标准头不受影响）。
            if !validated.info.isForced, !validated.info.isStandardFirmwareVersion,
               self.confirmedNonstandardCacheKey != validated.cacheKey {
                self.finishFlashFailure("非 2.5.15 固件头（fwVer=\(validated.info.firmwareVersionHex)，版本 \(validated.inspection.versionLabel)）未经强警告二次确认，已拒绝刷机")
                return
            }
            if !validated.info.isForced, !validated.info.isStandardFirmwareVersion {
                self.log("[WARN] 用户已二次确认非标准固件头 fwVer=\(validated.info.firmwareVersionHex)（\(validated.label)），继续刷写")
            }
            self.log(validated.info.isForced
                ? "强制刷入准备完成: \(validated.label) | \(validated.inspection.totalBytes) B | MD5 \(Hex.encode(Array(validated.info.md5[0..<6])))"
                : "固件校验通过: \(validated.label) | \(validated.inspection.versionLabel) | \(validated.inspection.totalBytes) B | MD5 \(Hex.encode(Array(validated.info.md5[0..<6])))")
            self.flashStage = "状态: 正在连接车机 \(host):\(port) ..."

            let outcome = await Task.detached(priority: .userInitiated) { () -> FlashOutcome in
                let link = TcpOtaLink(host: host, port: port)
                do {
                    try link.open(timeout: 4.5)
                    let session = TftOtaSession(link: link, firmware: validated.data, packageInfo: validated.info)
                    try session.run(stage: { message in
                        Task { @MainActor [weak self] in
                            self?.flashStage = "状态: \(message)"
                            self?.log(message)
                        }
                    }, progress: { progress in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.flashProgress = Double(progress.percent) / 100.0
                            let speed = Int(progress.bytesPerSecond / 1024.0)
                            let remaining = progress.totalPackets - progress.packetIndex
                            let rate = progress.bytesPerSecond > 0 ? Double(remaining) * 128.0 / progress.bytesPerSecond : 0
                            let retransmitTag = progress.isRetransmitting ? " | 重传中" : ""
                            self.flashStats = "进度: \(progress.percent)% (\(progress.packetIndex)/\(progress.totalPackets)) | 速率: \(speed) KB/s | 剩余: \(String(format: "%.1f", rate)) s\(retransmitTag)"
                        }
                    }, isCancelled: { token.isCancelled })
                    link.close()
                    return FlashOutcome(label: validated.label, error: nil)
                } catch {
                    link.close()
                    return FlashOutcome(label: nil, error: error.localizedDescription)
                }
            }.value
            self.flashing = false
            self.flashToken = nil
            self.endOperation(.flashing)
            if let label = outcome.label {
                self.flashFailed = false
                self.flashProgress = 1
                self.flashStage = "状态: 刷机指令完成，等待仪表写入并重启（30-60 秒）"
                self.log("刷机完成: \(label)")
                self.finishFlashGuardSuccess(.firmwareFlash, detail: label)
                self.startPostFlashCooldown()
                self.pipelineHandleFlashSuccess()
            } else {
                self.finishFlashFailure(outcome.error ?? "未知错误")
            }
        }
    }

    private func finishFlashFailure(_ message: String) {
        flashing = false
        flashToken = nil
        endOperation(.flashing)
        flashFailed = true
        flashProgress = 0
        flashStats = "进度: 失败 | 速率: - | 剩余: -"
        flashStage = "状态: 刷机失败 - \(message)"
        log("[ERR] 刷机失败: \(message)")
        finishFlashGuardFailure(.firmwareFlash, reason: message)
        pipelineHandleFlashFailure(message)
    }

    func cancelFlash() {
        flashToken?.cancel()
        log("已请求取消刷机（当前包发送完成后停止）")
    }

    // MARK: - Post-flash cooldown & verification

    private func startPostFlashCooldown() {
        gate.startCooldown(seconds: AppModel.postFlashCooldownSeconds)
        pendingPostFlashVerify = true
        postFlashVerifyResult = nil
        cooldownTask?.cancel()
        cooldownRemaining = Int(AppModel.postFlashCooldownSeconds.rounded(.up))
        log("刷后冷却开始：约 \(cooldownRemaining) 秒内仪表重启并校验分区，期间禁止再次刷机/主题操作")
        cooldownTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let remaining = Int(ceil(self.gate.cooldownRemaining()))
                if remaining <= 0 { break }
                if self.cooldownRemaining != remaining {
                    self.cooldownRemaining = remaining
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.cooldownRemaining = 0
            self.gate.clearCooldown()
            self.log("刷后冷却结束：仪表应已完成重启校验，请核对 TFT 版本")
            self.pipelineHandleCooldownFinished()
            if self.pendingPostFlashVerify && self.authenticated {
                let started = self.verifyPostFlashVersion()
                if !started, self.pipelineMachine.isRunning, self.pipelineMachine.stage == .reconnectVerify {
                    self.pipelineFail("核对版本失败: \(self.postFlashVerifyResult ?? "无法启动版本核对")")
                }
            }
        }
    }

    private func evaluatePostFlashVerify() {
        guard pendingPostFlashVerify else { return }
        guard let tft = tftVersionRaw else {
            postFlashVerifyResult = "暂未读到 TFT 版本寄存器；请确认仪表已重启并重新连接蓝牙后再核对"
            pipelineHandlePostFlashResult(postFlashVerifyResult ?? "")
            return
        }
        pendingPostFlashVerify = false
        if tft == NinebotVersion.tft215Raw {
            postFlashVerifyResult = "刷后核对通过：TFT 版本仍为 \(NinebotVersion.format(tft)) (0x025F)"
            log("[核对] \(postFlashVerifyResult!)")
        } else {
            postFlashVerifyResult = "警告：刷后 TFT 版本为 \(NinebotVersion.format(tft)) (0x\(AppModel.hex4(tft)))，不是预期的 2.5.15，请重新校验或回滚"
            log("[ERR] \(postFlashVerifyResult!)")
        }
        pipelineHandlePostFlashResult(postFlashVerifyResult ?? "")
    }

    /// 刷后核对引导：重新连接认证后会自动调用；按钮也可手动触发。
    @discardableResult
    func verifyPostFlashVersion() -> Bool {
        guard authenticated else {
            postFlashVerifyResult = "请先在卡片 1 重新连接车机蓝牙；认证后会自动核对 TFT 版本，也可再点此按钮"
            log("[核对] \(postFlashVerifyResult!)")
            return false
        }
        guard beginOperation(.connecting) else {
            let reason = rejectOperation(.connecting, action: "核对 TFT 版本")
            postFlashVerifyResult = reason
            return false
        }
        postFlashVerifyResult = "正在重新读取 TFT 版本..."
        Task {
            let versions = await session.probeVersions()
            self.tftVersionRaw = versions.tft
            self.disVersionRaw = versions.dis
            self.endOperation(.connecting)
            self.evaluatePostFlashVerify()
        }
        return true
    }

    // MARK: - Themes

    /// 打开主题通道：与 Android `ThemeUploadClient.openSession(ctx, host, false)` 一致 ——UDP 16869 优先、TCP 16869 兜底。
    nonisolated private func openThemeChannel(host: String, probeTimeout: TimeInterval = 0.6) throws -> RpcChannel {
        let udp = UdpRpcChannel(host: host, attempts: 2)
        do {
            try udp.open(timeout: 2.0)
            _ = try MthClient(channel: udp).hello(timeout: probeTimeout)
            log("主题通道: UDP 16869 已连通")
            return udp
        } catch {
            udp.close()
            log("UDP 16869 不可用（\(error.localizedDescription)），改用 TCP 16869...")
        }
        let tcp = TcpRpcChannel(host: host)
        do {
            try tcp.open(timeout: 2.5)
            _ = try MthClient(channel: tcp).hello(timeout: 3.0)
            log("主题通道: TCP 16869 已连通")
            return tcp
        } catch {
            tcp.close()
            throw NinebotError.transport("连接车机 \(host):16869 失败（UDP/TCP 均无响应）。若刚刷完固件，请先在卡片 2 重新读取 Wi-Fi 参数并测试连通。")
        }
    }

    /// 每个会话都带 `channelFactory`：上传中途断链时重开通道并从已确认偏移续传，而不是像旧版那样在 52.1% 处直接失败。
    nonisolated func makeThemeClient(host: String) throws -> MthClient {
        let client = MthClient(channel: try openThemeChannel(host: host))
        client.channelFactory = { [weak self] in
            guard let self else { throw NinebotError.transport("会话已结束，无法重连") }
            return try self.openThemeChannel(host: host)
        }
        return client
    }

    func refreshCatalog() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "查询主题目录")
            self.themeFailed = true
            self.themeStage = "主题查询失败: \(reason)"
            return
        }
        themeBusy = true
        themeFailed = false
        themeStage = "主题传输状态: 正在查询 /data/mios 目录..."
        Task {
            let outcome: Result<(MthClient.Catalog, MthClient.FsStat?), FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let catalog = try client.catalog()
                    let stat = try? client.fsStat()
                    client.close()
                    return .success((catalog, stat))
                } catch {
                    return .failure(FailureMessage(message: error.localizedDescription))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let (catalog, stat)):
                self.catalog = catalog
                self.dataStat = stat
                self.dataStatUnsupported = stat == nil
                let activeLabel = catalog.activeSlot == MthClient.builtinSlot ? "内置" : "#\(catalog.activeSlot)"
                self.themeStage = "主题传输状态: 目录刷新完成 (seq=\(catalog.seq), 激活槽位 \(activeLabel))"
                self.log("目录刷新: 激活=\(catalog.activeSlot) seq=\(catalog.seq) 上限=\(catalog.maxThemeBytes) B")
            case .failure(let failure):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "主题查询失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }


    /// 一键清理 /data/mios 残留（旧 A/B 主题与 stage.tmp，FS_STAT cleanOrphans）。
    func cleanDataOrphans() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "清理 /data 残留")
            self.themeFailed = true
            self.themeStage = "清理残留失败: \(reason)"
            return
        }
        themeBusy = true
        themeFailed = false
        themeStage = "正在扫描并清理 /data/mios 旧残留与临时文件..."
        Task {
            let outcome: Result<MthClient.FsStat, FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let stat = try client.fsStat(cleanOrphans: true)
                    client.close()
                    return .success(stat)
                } catch {
                    return .failure(FailureMessage(message: error.localizedDescription))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let stat):
                self.dataStat = stat
                self.dataStatUnsupported = false
                if stat.reclaimedFiles > 0 {
                    self.themeStage = "已清理 \(stat.reclaimedFiles) 个残留文件，释放 \(FileSizeText.format(stat.reclaimedBytes))"
                } else {
                    self.themeStage = "/data/mios 当前无残留临时文件"
                }
                self.log("清理 /data 残留: \(stat.reclaimedFiles) 个文件, \(stat.reclaimedBytes) B")
                self.refreshCatalog()
            case .failure(let failure):
                self.themeFailed = true
                self.themeStage = "清理残留失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }

    func pickThemeFile(url: URL) {
        guard !url.hasDirectoryPath else {
            let message = "选到的是文件夹，请选择 .ntm 主题文件"
            log("[ERR] \(message)")
            notice = message
            return
        }
        let maxBytes = AppModel.maxThemeImportBytes
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                AppModel.importThemeFile(from: url)
            }.value
            switch outcome {
            case .success(let result):
                self.importedThemeData = result.data
                self.importedThemeName = result.name
                self.importedThemePath = result.entry?.path
                if let entry = result.entry {
                    self.replaceLocalThemeFile(entry)
                }
                let validationText: String
                if let info = result.validation.packageInfo {
                    validationText = "校验通过 · \(info.displayLabel)"
                } else {
                    validationText = "校验无效: \(result.validation.failureReason ?? "未知原因")"
                }
                let prefix: String
                if let original = result.renamedFrom {
                    prefix = "已导入为 \(result.name)（与 \(original) 重名，保留两份并追加时间戳后缀）"
                } else if result.copiedToDocuments {
                    prefix = "已导入到 Documents: \(result.name)"
                } else if result.entry != nil {
                    prefix = "已载入本机主题 \(result.name)"
                } else {
                    prefix = "已载入 \(result.name)"
                }
                let message = "\(prefix) (\(result.data.count) B)，\(validationText)"
                self.log(message)
                self.notice = message
                if result.entry != nil {
                    self.refreshLocalThemeFiles()
                }
            case .tooLarge(let size):
                let message = "主题包过大 (\(size) B)，上限 \(maxBytes) B"
                self.log("[ERR] \(message)")
                self.notice = message
            case .failure(let detail):
                let message = "读取主题失败: \(detail)"
                self.log("[ERR] \(message)")
                self.notice = message
            }
        }
    }

    /// 批量结果汇总：日志记全量，弹窗只列前 5 条失败，避免几十个文件把提示撑爆。
    private func batchSummary(_ headline: String, failures: [String]) -> String {
        guard !failures.isEmpty else { return headline }
        let shown = failures.prefix(5).joined(separator: "；")
        let rest = failures.count > 5 ? "；等共 \(failures.count) 个失败，详情见日志" : ""
        return "\(headline)，失败 \(failures.count) 个（\(shown)\(rest)）"
    }

    /// 批量导入 .ntm：去重后逐个校验复制，汇总成功/失败，不因单个坏包中断；进行中拒绝重入。
    func pickThemeFiles(urls: [URL]) {
        guard batchThemeOperation == nil else {
            notice = "批量操作进行中（\(batchThemeOperation ?? "")），请等它完成"
            return
        }
        var seen: Set<String> = []
        let unique = urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
        guard !unique.isEmpty else { return }
        if unique.count == 1, let first = unique.first { pickThemeFile(url: first); return }
        batchThemeOperation = "导入 .ntm 文件 0/\(unique.count)"
        Task {
            defer { self.batchThemeOperation = nil }
            var ok: [String] = []
            var bad: [String] = []
            for (index, url) in unique.enumerated() {
                self.batchThemeOperation = "导入 .ntm 文件 \(index + 1)/\(unique.count)：\(url.lastPathComponent)"
                if url.hasDirectoryPath { bad.append("\(url.lastPathComponent)：是文件夹"); continue }
                guard url.pathExtension.lowercased() == "ntm" else {
                    bad.append("\(url.lastPathComponent)：不是 .ntm 主题包"); continue
                }
                let outcome = await Task.detached(priority: .userInitiated) {
                    AppModel.importThemeFile(from: url)
                }.value
                switch outcome {
                case .success(let result):
                    if let entry = result.entry { self.replaceLocalThemeFile(entry) }
                    if result.validation.packageInfo != nil {
                        ok.append(result.renamedFrom == nil ? result.name
                                  : "\(result.name)（重名改名）")
                    } else {
                        bad.append("\(result.name)：校验无效（\(result.validation.failureReason ?? "未知原因")，已保留在列表）")
                    }
                case .tooLarge(let size):
                    bad.append("\(url.lastPathComponent)：过大 \(size) B")
                case .failure(let detail):
                    bad.append("\(url.lastPathComponent)：\(detail)")
                }
            }
            self.refreshLocalThemeFiles()
            let detail = "导入完成：成功 \(ok.count) 个"
                + (bad.isEmpty ? "" : "，失败 \(bad.count) 个（\(bad.joined(separator: "；"))）")
            self.log(detail)
            self.notice = self.batchSummary("导入完成：成功 \(ok.count) 个", failures: bad)
        }
    }

    /// 批量删除本机主题文件：按路径结构化回收结果（不解析文案猜成败），进行中拒绝重入。
    func deleteThemeFiles(_ entries: [ThemeFileEntry]) {
        guard batchThemeOperation == nil else {
            notice = "批量操作进行中（\(batchThemeOperation ?? "")），请等它完成"
            return
        }
        var seen: Set<String> = []
        let unique = entries.filter { seen.insert($0.path).inserted }
        guard !unique.isEmpty else { return }
        batchThemeOperation = "批量删除 \(unique.count) 个文件…"
        Task {
            defer { self.batchThemeOperation = nil }
            let paths = unique.map(\.path)
            // path -> 失败原因；已不存在视为已删除，不算失败。
            let failureByPath: [String: String] = await Task.detached(priority: .userInitiated) {
                var failures: [String: String] = [:]
                for path in paths {
                    do { try FileManager.default.removeItem(atPath: path) }
                    catch {
                        if FileManager.default.fileExists(atPath: path) {
                            failures[path] = error.localizedDescription
                        }
                    }
                }
                return failures
            }.value
            let removedPaths = Set(paths).subtracting(failureByPath.keys)
            let failures = paths.compactMap { path in
                failureByPath[path].map {
                    "\(URL(fileURLWithPath: path).lastPathComponent)：\($0)"
                }
            }
            if let imported = self.importedThemePath, removedPaths.contains(imported) {
                self.importedThemeData = nil; self.importedThemeName = nil; self.importedThemePath = nil
            }
            self.localThemeFiles.removeAll { removedPaths.contains($0.path) }
            let detail = "已批量删除 \(removedPaths.count) 个本机主题文件"
                + (failures.isEmpty ? "" : "，失败 \(failures.count) 个（\(failures.joined(separator: "；"))）")
            self.log(detail)
            self.notice = self.batchSummary("已批量删除 \(removedPaths.count) 个本机主题文件",
                                             failures: failures)
        }
    }

    func uploadTheme(builtinTheme: BuiltinTheme? = nil) {
        let source: ThemeUploadSource = builtinTheme.map { .builtin($0) } ?? .imported
        startThemeUpload(source: source)
    }

    /// 本机主题文件「上传并启用」：先载入该文件到内存，再走现有 uploadTheme 流程。
    func uploadThemeFile(_ entry: ThemeFileEntry) {
        startThemeUpload(source: .file(entry))
    }

    /// 一键刷入主题的前置连接状态（build61）：必须已蓝牙连接并认证车辆、且已读取车机 Wi-Fi 地址；手填 IP 不算连车。
    var vehicleConnectedForOneTap: Bool {
        identity != nil && authenticated
            && !tftIP.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var oneTapBlockedReason: String? {
        if identity == nil { return "未连接车辆，请先在刷机页连接车辆后再一键刷入主题" }
        if !authenticated { return "车辆尚未认证，请先完成配对/认证后再一键刷入主题" }
        if tftIP.trimmingCharacters(in: .whitespaces).isEmpty {
            return "尚未读取车机 Wi-Fi 参数，请先建立 Wi-Fi 通道后再一键刷入主题"
        }
        return nil
    }

    /// 一键启用内置主题：先做只读车辆体检，用户确认后再切回内置槽位 -> 上传 -> 激活新槽位 -> 刷新目录并确认。
    func enableThemeOneTap(builtinTheme: BuiltinTheme) {
        if let reason = oneTapBlockedReason {
            notice = reason
            log("[ERR] 一键启用已拦截: \(reason)")
            return
        }
        requestVehicleHealthCheck(purpose: .themeEnable,
                                  subject: "一键启用 \(builtinTheme.title) → \(identity?.serial ?? (tftIP.isEmpty ? "未连接车辆" : tftIP))",
                                  action: .themeOneTapBuiltin(builtinTheme))
    }

    /// 一键启用本机 .ntm 主题文件：同样先经过只读车辆体检确认。
    func enableThemeOneTap(file entry: ThemeFileEntry) {
        if let reason = oneTapBlockedReason {
            notice = reason
            log("[ERR] 一键启用已拦截: \(reason)")
            return
        }
        requestVehicleHealthCheck(purpose: .themeEnable,
                                  subject: "一键启用 \(entry.displayName) → \(identity?.serial ?? (tftIP.isEmpty ? "未连接车辆" : tftIP))",
                                  action: .themeOneTapFile(entry))
    }

    /// 在离线模拟器中打开本机 .ntm 文件：原样读取字节，由内置 VM 解析；无效包显示明确错误。
    func openSimulator(file entry: ThemeFileEntry, autoPlayTour: Bool = false) {
        let url = entry.url
        let name = entry.displayName
        let fileName = entry.fileName
        log("打开主题模拟器: \(fileName)（\(autoPlayTour ? "演示视频" : "手动模拟")）")
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> (Data?, String?) in
                do {
                    return (try Data(contentsOf: url), nil)
                } catch {
                    return (nil, error.localizedDescription)
                }
            }.value
            self.simulatorRequest = ThemeSimulatorRequest(
                themeName: name,
                data: outcome.0,
                failureMessage: outcome.0 == nil ? "无法读取主题文件: \(outcome.1 ?? "未知错误")" : nil,
                autoPlayTour: autoPlayTour
            )
        }
    }

    /// 在离线模拟器中打开内置主题：从 App 包读取 .ntm 资源。
    func openSimulator(builtinTheme theme: BuiltinTheme, autoPlayTour: Bool = false) {
        log("打开主题模拟器: \(theme.fileLabel)（\(autoPlayTour ? "演示视频" : "手动模拟")）")
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            simulatorRequest = ThemeSimulatorRequest(
                themeName: theme.title,
                data: nil,
                failureMessage: "内置 \(theme.title) 主题缺失，无法预览。请改用本地 .ntm 主题文件。",
                autoPlayTour: autoPlayTour
            )
            return
        }
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> (Data?, String?) in
                do {
                    return (try Data(contentsOf: url), nil)
                } catch {
                    return (nil, error.localizedDescription)
                }
            }.value
            self.simulatorRequest = ThemeSimulatorRequest(
                themeName: theme.fileLabel,
                data: outcome.0,
                failureMessage: outcome.0 == nil ? "无法读取内置主题: \(outcome.1 ?? "未知错误")" : nil,
                autoPlayTour: autoPlayTour
            )
        }
    }

    func closeSimulator() {
        simulatorRequest = nil
    }

    // MARK: - Theme health check (F5)

    /// 一键体检内置主题（只读，永不修改/刷写/启用）。
    func runHealthCheck(builtinTheme theme: BuiltinTheme) {
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            healthCheckRequest = ThemeHealthCheckRequest(themeName: theme.title,
                                                         data: nil,
                                                         failureMessage: "内置 \(theme.title) 主题缺失，无法体检。")
            return
        }
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            self.healthCheckRequest = ThemeHealthCheckRequest(themeName: theme.title,
                                                              data: data,
                                                              failureMessage: data == nil ? "无法读取内置主题文件。" : nil)
        }
    }

    /// 一键体检本机 .ntm（Documents / 监听文件夹）。
    func runHealthCheck(file entry: ThemeFileEntry) {
        let url = entry.url
        let name = entry.displayName
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            self.healthCheckRequest = ThemeHealthCheckRequest(themeName: name,
                                                              data: data,
                                                              failureMessage: data == nil ? "无法读取主题文件。" : nil)
        }
    }

    func closeHealthCheck() {
        healthCheckRequest = nil
    }

    // MARK: - Tour MP4 export (F7)

    func exportTourVideo(builtinTheme theme: BuiltinTheme) {
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            notice = "内置 \(theme.title) 主题缺失，无法导出演示视频。"
            return
        }
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard let data = data else {
                self.notice = "无法读取主题文件。"
                return
            }
            self.tourExportRequest = TourExportRequest(themeName: theme.title, data: data)
        }
    }

    func exportTourVideo(file entry: ThemeFileEntry) {
        let url = entry.url
        let name = entry.displayName
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard let data = data else {
                self.notice = "无法读取主题文件。"
                return
            }
            self.tourExportRequest = TourExportRequest(themeName: name, data: data)
        }
    }

    func closeTourExport() {
        tourExportRequest = nil
    }

    func startThemeOneTapBuiltin(_ theme: BuiltinTheme) {
        startThemeOneTap(source: .builtin(theme))
    }

    func startThemeOneTapFile(_ entry: ThemeFileEntry) {
        startThemeOneTap(source: .file(entry))
    }

    private func startThemeOneTap(source: ThemeUploadSource) {
        if let reason = oneTapBlockedReason {
            themeFailed = true
            themeProgress = 0
            themeStage = "一键启用已拦截: \(reason)"
            notice = reason
            log("[ERR] 一键启用已拦截: \(reason)")
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "一键启用主题")
            self.themeFailed = true
            self.themeProgress = 0
            self.themeStage = "一键启用失败: \(reason)"
            return
        }
        let importedData = importedThemeData
        let importedName = importedThemeName
        themeBusy = true
        themeFailed = false
        themeProgress = 0
        themeStage = "一键启用: 正在准备主题包..."
        beginFlashGuard(.themeUpload)
        Task {
            let loadOutcome = await Task.detached(priority: .userInitiated) {
                AppModel.loadThemeSource(source, importedData: importedData, importedName: importedName)
            }.value
            let loaded: LoadedTheme
            switch loadOutcome {
            case .success(let value):
                loaded = value
            case .failure(let message):
                self.themeBusy = false
                self.endOperation(.theme)
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "一键启用失败: \(message)"
                self.log("[ERR] 一键启用失败: \(message)")
                self.finishFlashGuardFailure(.themeUpload, reason: message)
                return
            }
            if case .file(let entry) = source {
                self.importedThemeData = loaded.data
                self.importedThemeName = entry.fileName
                self.importedThemePath = entry.path
            }
            self.log("一键启用开始: \(loaded.info.displayLabel) | \(loaded.info.size) B | CRC \(loaded.info.crcLabel)")
            let data = loaded.data
            let outcome = await Task.detached(priority: .userInitiated) { () -> (ThemeOneTapOutcome, MthClient.Catalog?) in
                do {
                    let package = try NtmPackage.validate(data)
                    let client = try self.makeThemeClient(host: host)
                    defer { client.close() }
                    let throttle = ProgressThrottle()
                    return client.enableOneTap(package: package, data: data) { offset, total, message in
                        let percent = total > 0 ? offset * 100 / total : 0
                        let isStageMessage = !message.hasPrefix("已上传")
                        guard throttle.shouldEmit(percent: percent, force: isStageMessage) else { return }
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.themeProgress = total > 0 ? Double(offset) / Double(total) : 0
                            self.themeStage = message
                        }
                    }
                } catch {
                    return (.failure(step: .upload, reason: error.localizedDescription), nil)
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            if let catalog = outcome.1 {
                self.catalog = catalog
            }
            switch outcome.0 {
            case .success(let slot, let label):
                self.themeProgress = 1
                self.themeFailed = false
                self.themeStage = "一键启用成功: \(label) -> 槽位 #\(slot)"
                self.log("一键启用成功: \(label) -> 槽位 #\(slot)")
                self.finishFlashGuardSuccess(.themeUpload, detail: "\(label) -> 槽位 #\(slot)")
            case .uploadedButUnverified(let slot, let reason):
                self.themeFailed = true
                self.themeProgress = 1
                self.themeStage = reason
                let slotText = slot.map { "#\($0)" } ?? "未知"
                self.log("[WARN] 主题已上传但未确认启用 (槽位 \(slotText)): \(reason)")
                self.finishFlashGuardFailure(.themeUpload, reason: reason)
            case .failure(let step, let reason):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "一键启用失败[\(step.title)]: \(reason)"
                self.log("[ERR] 一键启用失败[\(step.title)]: \(reason)")
                self.finishFlashGuardFailure(.themeUpload, reason: reason)
            }
        }
    }

    nonisolated private static func loadThemeSource(_ source: ThemeUploadSource,
                                                    importedData: [UInt8]?,
                                                    importedName: String?) -> ThemeLoadOutcome {
        do {
            let data: [UInt8]
            let label: String
            switch source {
            case .builtin(let theme):
                guard let url = effectiveBuiltinThemeURL(for: theme) else {
                    throw NinebotError.validation("内置 \(theme.title) 主题缺失，请改用本地主题导入")
                }
                data = [UInt8](try Data(contentsOf: url))
                label = theme.fileLabel
            case .imported:
                guard let data0 = importedData, let name = importedName else {
                    throw NinebotError.validation("请先选择本地 .ntm 主题包")
                }
                data = data0
                label = name
            case .file(let entry):
                guard FileManager.default.fileExists(atPath: entry.path) else {
                    throw NinebotError.validation("本机主题文件不存在: \(entry.fileName)")
                }
                if let values = try? entry.url.resourceValues(forKeys: [.fileSizeKey]),
                   let size = values.fileSize, size > maxThemeImportBytes {
                    throw NinebotError.validation("主题包超过 1024 KB (1 MB) 上限")
                }
                let bytes = [UInt8](try Data(contentsOf: entry.url))
                guard bytes.count <= maxThemeImportBytes else {
                    throw NinebotError.validation("主题包超过 1024 KB (1 MB) 上限")
                }
                data = bytes
                label = entry.fileName
            }
            let package = try NtmPackage.validate(data)
            return .success(LoadedTheme(data: data, label: label, info: ThemePackageInfo(package: package)))
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func startThemeUpload(source: ThemeUploadSource) {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "上传主题")
            self.themeFailed = true
            self.themeProgress = 0
            self.themeStage = "主题上传失败: \(reason)"
            return
        }
        let importedData = importedThemeData
        let importedName = importedThemeName
        themeBusy = true
        themeFailed = false
        themeProgress = 0
        themeStage = "正在准备主题包..."
        beginFlashGuard(.themeUpload)
        Task {
            let loadOutcome = await Task.detached(priority: .userInitiated) {
                AppModel.loadThemeSource(source, importedData: importedData, importedName: importedName)
            }.value
            let loaded: LoadedTheme
            switch loadOutcome {
            case .success(let value):
                loaded = value
            case .failure(let message):
                self.themeBusy = false
                self.endOperation(.theme)
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "主题上传失败: \(message)"
                self.log("[ERR] 主题上传失败: \(message)")
                self.finishFlashGuardFailure(.themeUpload, reason: message)
                return
            }
            if case .file(let entry) = source {
                self.importedThemeData = loaded.data
                self.importedThemeName = entry.fileName
                self.importedThemePath = entry.path
            }
            self.log("主题包校验通过: \(loaded.info.displayLabel) | \(loaded.info.size) B | CRC \(loaded.info.crcLabel)")
            let data = loaded.data
            let label = loaded.label
            let outcome = await Task.detached(priority: .userInitiated) { () -> ThemeUploadOutcome in
                do {
                    let package = try NtmPackage.validate(data)
                    let client = try self.makeThemeClient(host: host)
                    let throttle = ProgressThrottle()
                    let slot = try client.upload(package, data: data, autoActivate: true) { offset, total, message in
                        let percent = total > 0 ? offset * 100 / total : 0
                        let isStageMessage = !message.hasPrefix("已上传")
                        guard throttle.shouldEmit(percent: percent, force: isStageMessage) else { return }
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.themeProgress = total > 0 ? Double(offset) / Double(total) : 0
                            self.themeStage = "\(message)"
                        }
                    }
                    let catalog = try client.catalog()
                    client.close()
                    let matched = catalog.slots.contains { $0.used && $0.slot == slot && $0.crc32 == package.fullCrc32 }
                    return ThemeUploadOutcome(label: label, slot: slot, catalog: catalog, matched: matched, error: nil)
                } catch {
                    return ThemeUploadOutcome(label: "", slot: -1, catalog: nil, matched: false, error: error.localizedDescription)
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            if let error = outcome.error {
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "主题上传失败: \(error)"
                self.log("[ERR] 主题上传失败: \(error)")
                self.finishFlashGuardFailure(.themeUpload, reason: error)
            } else if let catalog = outcome.catalog {
                self.themeProgress = 1
                self.catalog = catalog
                if catalog.activeSlot != outcome.slot || !outcome.matched {
                    self.themeFailed = true
                    self.themeStage = "上传后目录核验不一致 (激活 #\(catalog.activeSlot), 期望 #\(outcome.slot))"
                    self.finishFlashGuardFailure(.themeUpload,
                                                 reason: "上传后目录核验不一致 (激活 #\(catalog.activeSlot), 期望 #\(outcome.slot))")
                } else {
                    self.themeFailed = false
                    self.themeStage = "主题切换成功: \(outcome.label) -> 槽位 #\(outcome.slot)"
                    self.log("主题上传完成: \(outcome.label) -> 槽位 #\(outcome.slot)")
                    self.finishFlashGuardSuccess(.themeUpload, detail: "\(outcome.label) -> 槽位 #\(outcome.slot)")
                }
            }
        }
    }

    func selectSlot(_ slot: Int) {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy, let catalog = catalog else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "切换主题")
            self.themeFailed = true
            self.themeStage = "切换失败: \(reason)"
            return
        }
        let target = catalog.slots.first { $0.slot == slot }
        let expectedSeq = catalog.seq
        let expectedCrc = target?.crc32 ?? 0
        themeBusy = true
        themeFailed = false
        themeStage = "正在切换主题 -> 槽位 #\(slot) ..."
        Task {
            let outcome: Result<MthClient.SelectResult, FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let result = try client.select(slot: slot,
                                                   expectedSeq: expectedSeq,
                                                   expectedCrc: expectedCrc,
                                                   enforceIdentity: true)
                    client.close()
                    return .success(result)
                } catch {
                    return .failure(FailureMessage(message: error.localizedDescription))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let result):
                self.themeFailed = result.activeSlot != slot
                self.themeStage = result.activeSlot == slot
                    ? "主题切换成功: 槽位 #\(slot)"
                    : "切换未生效: 当前激活 #\(result.activeSlot)"
                self.log("切换槽位 #\(slot) -> 激活 #\(result.activeSlot)")
                self.refreshCatalog()
            case .failure(let failure):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "切换失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }

    func selectBuiltinTheme() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy, let catalog = catalog else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "切回内置主题")
            self.themeFailed = true
            self.themeStage = "切回内置失败: \(reason)"
            return
        }
        let expectedSeq = catalog.seq
        themeBusy = true
        themeFailed = false
        themeStage = "正在切回内置主题..."
        Task {
            let outcome: Result<MthClient.SelectResult, FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let result = try client.select(slot: MthClient.builtinSlot,
                                                   expectedSeq: expectedSeq,
                                                   expectedCrc: 0,
                                                   enforceIdentity: false)
                    client.close()
                    return .success(result)
                } catch {
                    return .failure(FailureMessage(message: error.localizedDescription))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let result):
                let switched = result.activeSlot == MthClient.builtinSlot
                self.themeFailed = !switched
                self.themeStage = switched
                    ? "主题切换成功: 已切回内置主题"
                    : "切换未生效: 当前激活 #\(result.activeSlot)"
                let activeLabel = switched ? "内置" : "#\(result.activeSlot)"
                self.log("切回内置主题 -> 激活 \(activeLabel)")
                self.refreshCatalog()
            case .failure(let failure):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "切回内置失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }

    func deleteSlot(_ slot: Int) {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy, let catalog = catalog else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "删除槽位")
            self.themeFailed = true
            self.themeStage = "删除失败: \(reason)"
            return
        }
        let target = catalog.slots.first { $0.slot == slot }
        let expectedSeq = catalog.seq
        let expectedCrc = target?.crc32 ?? 0
        themeBusy = true
        themeFailed = false
        themeStage = "正在删除槽位 #\(slot) ..."
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    try client.delete(slot: slot,
                                      expectedSeq: expectedSeq,
                                      expectedCrc: expectedCrc,
                                      enforceIdentity: true)
                    client.close()
                    return nil
                } catch {
                    return FailureMessage(message: error.localizedDescription)
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            if let failure = failure {
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "删除失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            } else {
                self.themeStage = "已删除外部主题: 槽位 #\(slot)"
                self.log("删除槽位 #\(slot)")
                self.refreshCatalog()
            }
        }
    }

    func clearSavedKeys() {
        keyStore.clearAll()
        savedKeyCount = keyStore.count()
        log("已清除本机保存的配对密钥")
    }

    // MARK: - One-tap flash pipeline (Item 3)

    private func syncPipeline() {
        pipelineActive = pipelineMachine.isActive
        pipelineStage = pipelineMachine.stage
        pipelineCompleted = pipelineMachine.completed
        pipelineFailure = pipelineMachine.failure
        pipelineAwaitingConfirmation = pipelineMachine.isAwaitingConfirmation
        pipelineConfirmationTarget = pipelineMachine.confirmation
        pipelineConfirmed = pipelineMachine.confirmed
        pipelineFinished = pipelineMachine.finished
    }

    @discardableResult
    private func pipelineAdvance(to next: FlashPipelineStage) -> Bool {
        guard pipelineMachine.advance(to: next) else { return false }
        syncPipeline()
        return true
    }

    @discardableResult
    private func pipelineAwaitConfirmation(_ target: FlashPipelineTarget) -> Bool {
        guard pipelineMachine.awaitConfirmation(for: target) else { return false }
        syncPipeline()
        return true
    }

    @discardableResult
    private func pipelineConfirmFlash() -> Bool {
        guard pipelineMachine.confirmFlash() else { return false }
        syncPipeline()
        return true
    }

    private func pipelineClearTransientHandlers() {
        onWifiInfoRead = nil
        hotspotReadyHandler = nil
        hotspotFailureHandler = nil
    }

    private func pipelineFail(_ reason: String) {
        guard pipelineMachine.isRunning else { return }
        let failure = pipelineMachine.fail(reason)
        syncPipeline()
        pipelineClearTransientHandlers()
        let stageTitle = failure?.stage.title ?? "流水线"
        pipelineStatus = "一键刷机失败 [\(stageTitle)]: \(reason)"
        log("[ERR] \(pipelineStatus)")
    }

    private func pipelineComplete() {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .reconnectVerify else { return }
        _ = pipelineMachine.completeCurrent()
        pipelineClearTransientHandlers()
        syncPipeline()
        let detail = postFlashVerifyResult ?? "TFT 版本核对通过"
        pipelineStatus = "一键刷机完成：\(detail)"
        log("一键刷机完成: \(detail)")
    }

    func startFlashPipeline() {
        if pipelineMachine.isActive {
            log("[ERR] 一键刷机流水线已在进行中")
            return
        }
        if let reason = FlashPipelinePolicy.canStart(operation: gate.current,
                                                     cooldownRemaining: gate.cooldownRemaining()) {
            pipelineStatus = "一键刷机无法启动: \(reason)"
            log("[ERR] \(reason)")
            return
        }
        guard pipelineMachine.start() else { return }
        pipelineValidatedFirmware = nil
        pipelineSerial = identity?.serial
        pipelineTftVersionRaw = tftVersionRaw
        pipelineReconnectName = nil
        pipelineReconnectAttemptedName = nil
        pipelineClearTransientHandlers()
        pipelineStatus = "一键刷机: ① 连接车辆..."
        syncPipeline()
        log("一键刷机流水线启动")
        pipelineRunCurrentStage()
    }

    func cancelFlashPipeline() {
        guard pipelineMachine.isActive else { return }
        let stage = pipelineMachine.stage
        pipelineClearTransientHandlers()
        if stage == .flash, flashing {
            cancelFlash()
        }
        if stage == .joinHotspot {
            if let joiner = hotspotJoiner {
                joiner.cancel()
                hotspotJoiner = nil
            }
            if wifiBusy {
                wifiBusy = false
                endOperation(.wifi)
            }
            resetHotspotFlow()
        }
        pipelineMachine.cancel()
        syncPipeline()
        pipelineStatus = "一键刷机流水线已取消"
        log("一键刷机流水线已取消")
    }

    func retryFlashPipeline() {
        guard pipelineMachine.isActive, let failure = pipelineMachine.failure else { return }
        if let reason = FlashPipelinePolicy.canStart(operation: gate.current,
                                                     cooldownRemaining: gate.cooldownRemaining()) {
            pipelineStatus = "无法重试: \(reason)"
            log("[ERR] \(reason)")
            return
        }
        var override: FlashPipelineStage?
        switch failure.stage {
        case .authenticate, .readWifi:
            if !authenticated {
                override = identity == nil ? .connect : .authenticate
            }
        case .joinHotspot:
            if wifiInfo == nil {
                override = authenticated ? .readWifi : (identity == nil ? .connect : .authenticate)
            }
        default:
            break
        }
        guard pipelineMachine.retry(to: override) else { return }
        pipelineReconnectAttemptedName = nil
        syncPipeline()
        let stageTitle = pipelineMachine.stage?.title ?? failure.stage.title
        pipelineStatus = "一键刷机: 从「\(stageTitle)」阶段重试..."
        log("一键刷机重试: 从「\(stageTitle)」阶段开始")
        pipelineRunCurrentStage()
    }

    /// 刷前确认入口：先运行只读车辆体检，清单通过/显式确认后再真正确认刷机。
    func confirmFlashPipelineTarget() {
        guard pipelineMachine.isRunning,
              pipelineMachine.stage == .confirm,
              pipelineMachine.isAwaitingConfirmation,
              let target = pipelineConfirmationTarget else { return }
        // build62 强制刷入：一键流程同样先免责倒计时，再体检。
        if target.isForced, !forceFlashConfirmed {
            beginForceFlashDisclaimer(pipeline: true)
            return
        }
        proceedPipelineHealthCheckAfterForceConfirm()
    }

    func proceedPipelineHealthCheckAfterForceConfirm() {
        guard pipelineMachine.isRunning,
              pipelineMachine.stage == .confirm,
              pipelineMachine.isAwaitingConfirmation,
              let target = pipelineConfirmationTarget else { return }
        requestVehicleHealthCheck(purpose: .firmwareFlash,
                                  subject: "一键刷机 → \(target.serial) · \(target.ip):\(target.port)",
                                  action: .pipelineFlash)
    }

    /// 体检确认后的实际刷机确认（保持原有全部校验与安全门槛）。
    func performConfirmFlashPipelineTarget() {
        guard pipelineMachine.isRunning,
              pipelineMachine.stage == .confirm,
              pipelineMachine.isAwaitingConfirmation,
              let validated = pipelineValidatedFirmware else { return }
        guard validated.cacheKey == currentFirmwareCacheKey() else {
            pipelineFail("固件选择已变更，请重新校验固件后再确认")
            return
        }
        let currentTarget = pipelineConfirmationTarget(validated: validated)
        if let problem = FlashPipelinePolicy.confirmationProblem(currentTarget) {
            pipelineFail(problem)
            return
        }
        if currentTarget != pipelineMachine.confirmation {
            guard pipelineAwaitConfirmation(currentTarget) else { return }
            pipelineStatus = "一键刷机: ⑥ 刷前确认 — 目标信息已变更，请重新核对后点击「确认开始刷机」"
            return
        }
        if let reason = FlashPipelinePolicy.canStart(operation: gate.current,
                                                     cooldownRemaining: gate.cooldownRemaining()) {
            pipelineFail("刷前确认失败: \(reason)")
            return
        }
        if let gateMessage = FlashPipelinePolicy.tftGateError(versionRaw: tftVersionRaw ?? pipelineTftVersionRaw) {
            pipelineFail(gateMessage)
            return
        }
        if validated.info.isForced {
            guard forceFlashConfirmed else {
                pipelineFail("强制刷入未经免责倒计时确认，已拒绝刷机")
                return
            }
            log("[WARN] 一键刷机强制刷入已免责确认：\(validated.label)，不检查包头，风险自担")
        } else if !validated.info.isStandardFirmwareVersion {
            confirmedNonstandardCacheKey = validated.cacheKey
            log("[WARN] 一键刷机确认面板已强警告非标准固件头 fwVer=\(validated.info.firmwareVersionHex)，用户确认继续")
        }
        guard pipelineConfirmFlash() else { return }
        pipelineStatus = "一键刷机: ⑦ 正在刷写固件..."
        log("一键刷机: 刷前确认通过 -> SN \(currentTarget.serial) | \(currentTarget.ip):\(currentTarget.port) | 固件 \(currentTarget.firmwareLabel) \(currentTarget.firmwareVersion)")
        startFlash()
        if !flashing {
            let reason = flashStage.replacingOccurrences(of: "状态: ", with: "")
            pipelineFail(reason.isEmpty ? "刷机任务未启动" : reason)
        }
    }

    private func pipelineRunCurrentStage() {
        guard pipelineMachine.isRunning, let stage = pipelineMachine.stage else { return }
        switch stage {
        case .connect:
            pipelineRunConnect()
        case .authenticate:
            pipelineRunAuthenticate()
        case .readWifi:
            pipelineRunReadWifi()
        case .joinHotspot:
            pipelineRunJoinHotspot()
        case .validateFirmware:
            pipelineRunValidateFirmware()
        case .confirm:
            pipelineStatus = "一键刷机: ⑥ 刷前确认 — 请核对 SN / IP / 固件版本后点击「确认开始刷机」"
        case .flash:
            if !flashing {
                pipelineFail("刷机任务未启动")
            }
        case .cooldown:
            pipelineStatus = "一键刷机: ⑧ 刷写完成，等待仪表重启校验（冷却剩余 \(cooldownRemaining) 秒）..."
        case .reconnectVerify:
            pipelineRunReconnectVerify()
        }
    }

    private func pipelineRunConnect() {
        guard pipelineMachine.stage == .connect else { return }
        if authenticated {
            pipelineSerial = identity?.serial
            pipelineTftVersionRaw = tftVersionRaw
            guard pipelineAdvance(to: .authenticate) else { return }
            pipelineRunCurrentStage()
            return
        }
        if identity != nil {
            pipelineSerial = identity?.serial
            guard pipelineAdvance(to: .authenticate) else { return }
            pipelineRunAuthenticate()
            return
        }
        pipelineStatus = "一键刷机: ① 连接车辆 — 请在设备列表选择车辆并点击「连接」"
        if let remembered = rememberedVehicleSerial,
           let device = devices.first(where: {
               VehicleMemory.matches(advertisedName: $0.name, rememberedSerial: remembered)
           }) {
            log("一键刷机: 自动连接已记住的车辆 \(remembered)")
            connect(device)
            return
        }
        if !scanning && operation == .idle && !busy {
            log("一键刷机: 开始扫描附近车辆...")
            toggleScan()
        }
    }

    private func pipelineRunAuthenticate() {
        guard pipelineMachine.stage == .authenticate else { return }
        if authenticated {
            pipelineSerial = identity?.serial ?? pipelineSerial
            pipelineTftVersionRaw = tftVersionRaw ?? pipelineTftVersionRaw
            if let gateMessage = FlashPipelinePolicy.tftGateError(versionRaw: pipelineTftVersionRaw) {
                pipelineFail(gateMessage)
                return
            }
            guard pipelineAdvance(to: .readWifi) else { return }
            pipelineRunCurrentStage()
            return
        }
        guard let identity = identity else {
            pipelineFail("蓝牙连接已断开，请重新连接车辆")
            return
        }
        pipelineSerial = identity.serial
        if let saved = keyStore.load(identifier: identity.serial), identity.savedKeyOnVehicle {
            if busy {
                pipelineStatus = "一键刷机: ② 正在自动登录 \(identity.serial)..."
                return
            }
            guard operation == .idle, beginOperation(.connecting) else {
                pipelineFail("当前无法开始自动登录（操作互斥锁被占用）")
                return
            }
            pipelineStatus = "一键刷机: ② 使用本机已保存密钥自动登录 \(identity.serial)..."
            log("一键刷机: 自动登录 \(identity.serial)")
            attemptAutoLogin(identity: identity, key: saved)
        } else {
            if busy {
                pipelineStatus = "一键刷机: ② 请在 60 秒内按一下车把按键完成配对..."
                return
            }
            guard operation == .idle else {
                pipelineFail("\(operationTitle(operation))进行中，无法启动临时配对")
                return
            }
            pipelineStatus = "一键刷机: ② 请在 60 秒内按一下车把按键完成配对..."
            log("一键刷机: 启动临时配对，等待按车把键确认")
            pair()
        }
    }

    private func pipelineRunReadWifi() {
        guard pipelineMachine.stage == .readWifi else { return }
        guard authenticated else {
            pipelineFail("蓝牙尚未认证，无法读取 Wi-Fi 参数")
            return
        }
        pipelineStatus = "一键刷机: ③ 读取车机 Wi-Fi 参数..."
        log("一键刷机: 读取车机 Wi-Fi 参数")
        onWifiInfoRead = { [weak self] info, error, startedAutoJoin in
            guard let self else { return }
            self.onWifiInfoRead = nil
            self.pipelineHandleWifiInfoRead(info: info, error: error, startedAutoJoin: startedAutoJoin)
        }
        readWifiInfo()
        if !wifiBusy && pipelineMachine.stage == .readWifi {
            onWifiInfoRead = nil
            pipelineFail(wifiStatus)
        }
    }

    private func pipelineHandleWifiInfoRead(info: TftWifiInfo?, error: String?, startedAutoJoin: Bool) {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .readWifi else { return }
        if let error {
            pipelineFail("读取 Wi-Fi 参数失败: \(error)")
            return
        }
        guard let info = info else {
            pipelineFail("读取 Wi-Fi 参数失败: 未返回参数")
            return
        }
        guard pipelineAdvance(to: .joinHotspot) else { return }
        pipelineHandleJoinHotspot(info: info, startedAutoJoin: startedAutoJoin)
    }

    private func pipelineRunJoinHotspot() {
        guard pipelineMachine.stage == .joinHotspot else { return }
        guard let info = wifiInfo else {
            pipelineFail("缺少车机 Wi-Fi 参数，无法加入热点")
            return
        }
        pipelineHandleJoinHotspot(info: info, startedAutoJoin: false)
    }

    private func pipelineHandleJoinHotspot(info: TftWifiInfo, startedAutoJoin: Bool) {
        hotspotReadyHandler = { [weak self] in
            self?.pipelineHandleHotspotReady()
        }
        hotspotFailureHandler = { [weak self] reason in
            self?.pipelineHandleHotspotFailed(reason)
        }
        if startedAutoJoin {
            pipelineStatus = "一键刷机: ④ 已读取参数，正在自动连接热点 \(info.ssid) ..."
            return
        }
        let host = info.ip.trimmingCharacters(in: .whitespaces)
        guard HotspotAutoJoinPolicy.shouldAutoJoin(enabled: true,
                                                   ssid: info.ssid,
                                                   host: host,
                                                   port: info.otaPort) else {
            pipelineFail("SSID 为空或 IP/端口无效，无法加入车机热点")
            return
        }
        pipelineStatus = "一键刷机: ④ 正在加入车机热点 \(info.ssid) → \(host):\(info.otaPort) ..."
        joinHotspot()
        if !wifiBusy && pipelineMachine.stage == .joinHotspot {
            pipelineFail(wifiStatus)
        }
    }

    private func pipelineHandleHotspotReady() {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .joinHotspot else { return }
        hotspotReadyHandler = nil
        hotspotFailureHandler = nil
        guard pipelineAdvance(to: .validateFirmware) else { return }
        pipelineRunCurrentStage()
    }

    private func pipelineHandleHotspotFailed(_ message: String) {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .joinHotspot else { return }
        hotspotReadyHandler = nil
        hotspotFailureHandler = nil
        pipelineFail("加入车机热点失败: \(message)")
    }

    private func pipelineRunValidateFirmware() {
        guard pipelineMachine.stage == .validateFirmware else { return }
        let choice = firmwareChoice
        let customData = importedFirmwareData
        let customName = importedFirmwareName
        let cacheKey = currentFirmwareCacheKey()
        let cached = validatedFirmwareCache
        let force = forceFlashActive
        firmwareValidationGeneration += 1
        let generation = firmwareValidationGeneration
        pipelineValidatedFirmware = nil
        pipelineStatus = force ? "一键刷机: ⑤ 强制模式（不检查包头）..." : "一键刷机: ⑤ 校验固件包..."
        flashStage = force ? "状态: [一键刷机] 强制模式：不检查包头，仅计算整包 MD5..." : "状态: [一键刷机] 正在解析并校验固件包..."
        flashFailed = false
        flashProgress = 0
        flashStats = "进度: 0% | 速率: - | 剩余: -"
        Task {
            let outcome: Result<ValidatedFirmware, FailureMessage> = await Task.detached(priority: .userInitiated) {
                AppModel.validateFirmware(choice: choice,
                                          customData: customData,
                                          customName: customName,
                                          cacheKey: cacheKey,
                                          cached: cached,
                                          force: force)
            }.value
            guard generation == self.firmwareValidationGeneration,
                  self.pipelineMachine.isRunning,
                  self.pipelineMachine.stage == .validateFirmware else { return }
            switch outcome {
            case .success(let validated):
                self.storeValidatedFirmware(validated)
                self.pipelineValidatedFirmware = validated
                let info = validated.inspection
                self.flashStage = validated.info.isForced
                    ? "强制包信息: \(info.label) | 未检查包头 | \(info.totalBytes) B"
                    : "包信息: \(info.label) | 版本 \(info.versionLabel) | \(info.totalBytes) B"
                self.log(validated.info.isForced
                    ? "[WARN] 一键刷机: 强制模式包信息: \(info.label) | \(info.totalBytes) B，未检查包头"
                    : "一键刷机: 固件校验通过: \(info.label) | 版本 \(info.versionLabel) | \(info.totalBytes) B")
                self.pipelineTftVersionRaw = self.tftVersionRaw ?? self.pipelineTftVersionRaw
                if let gateMessage = FlashPipelinePolicy.tftGateError(versionRaw: self.pipelineTftVersionRaw) {
                    self.pipelineFail(gateMessage)
                    return
                }
                guard self.pipelineAdvance(to: .confirm) else { return }
                let target = self.pipelineConfirmationTarget(validated: validated)
                if let problem = FlashPipelinePolicy.confirmationProblem(target) {
                    self.pipelineFail(problem)
                    return
                }
                guard self.pipelineAwaitConfirmation(target) else { return }
                self.pipelineStatus = "一键刷机: ⑥ 刷前确认 — 请核对 SN / IP / 固件版本后点击「确认开始刷机」"
            case .failure(let failure):
                self.pipelineFail("固件包校验失败: \(failure.message)")
            }
        }
    }

    private func pipelineConfirmationTarget(validated: ValidatedFirmware) -> FlashPipelineTarget {
        let serial = identity?.serial ?? pipelineSerial ?? ""
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        let port = Int(tftPort.trimmingCharacters(in: .whitespaces)) ?? 16868
        return FlashPipelineTarget(serial: serial,
                                   ip: host,
                                   port: port,
                                   firmwareLabel: validated.label,
                                   firmwareVersion: validated.inspection.versionLabel,
                                   tftVersionRaw: pipelineTftVersionRaw ?? tftVersionRaw ?? -1,
                                   firmwareVersionRaw: validated.info.firmwareVersion,
                                   isForced: validated.info.isForced)
    }

    private func pipelineRunReconnectVerify() {
        guard pipelineMachine.stage == .reconnectVerify else { return }
        if !pendingPostFlashVerify, let result = postFlashVerifyResult {
            pipelineHandlePostFlashResult(result)
            return
        }
        if authenticated {
            guard operation == .idle else {
                pipelineFail("核对版本失败: \(operationTitle(operation))进行中")
                return
            }
            pipelineStatus = "一键刷机: ⑨ 正在重新读取 TFT 版本..."
            if !verifyPostFlashVersion() {
                pipelineFail("核对版本失败: \(postFlashVerifyResult ?? "无法启动版本核对")")
            }
            return
        }
        pipelineAttemptReconnect()
    }

    private func pipelineAttemptReconnect() {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .reconnectVerify else { return }
        if let expected = pipelineReconnectName,
           let device = devices.first(where: {
               VehicleMemory.matches(advertisedName: $0.name, rememberedSerial: expected) || $0.name == expected
           }),
           operation == .idle, !busy {
            pipelineReconnectAttemptedName = expected
            pipelineStatus = "一键刷机: ⑨ 发现仪表 \(device.name)，正在自动重连核对 TFT 版本..."
            log("一键刷机: 自动重连仪表 \(device.name)")
            connect(device)
            return
        }
        if pipelineReconnectName == nil {
            let expected = lastConnectedDevice?.name ?? rememberedVehicleSerial
            pipelineReconnectName = (expected?.isEmpty ?? true) ? nil : expected
        }
        if !scanning {
            if operation == .idle && !busy {
                pipelineStatus = pipelineReconnectName == nil
                    ? "一键刷机: ⑨ 仪表已重启，请重新连接车辆以核对 TFT 版本（连接后自动继续）"
                    : "一键刷机: ⑨ 仪表重启中，正在扫描并自动重连蓝牙以核对 TFT 版本..."
                log("一键刷机: 冷却结束，开始扫描并自动重连仪表核对 TFT 版本")
                toggleScan()
            }
        } else if pipelineReconnectName != nil {
            pipelineStatus = "一键刷机: ⑨ 正在扫描并等待仪表蓝牙出现以核对 TFT 版本..."
        } else {
            pipelineStatus = "一键刷机: ⑨ 仪表已重启，请在设备列表重新连接车辆以核对 TFT 版本（连接后自动继续）"
        }
    }

    private func pipelineHandleIdentity(_ identity: VehicleIdentity, hasSavedKey: Bool) {
        guard pipelineMachine.isRunning else { return }
        if pipelineMachine.stage == .connect {
            guard pipelineAdvance(to: .authenticate) else { return }
        }
        guard pipelineMachine.stage == .authenticate else { return }
        pipelineSerial = identity.serial
        if hasSavedKey {
            pipelineStatus = "一键刷机: ② 已识别 \(identity.serial)，正在自动登录..."
        } else {
            pipelineStatus = "一键刷机: ② 请在 60 秒内按一下车把按键完成配对..."
            log("一键刷机: 启动临时配对，等待按车把键确认")
            pair()
        }
    }

    private func pipelineHandleAuthenticated() {
        guard pipelineMachine.isRunning else { return }
        guard pipelineMachine.stage == .connect || pipelineMachine.stage == .authenticate else { return }
        if pipelineMachine.stage == .connect {
            guard pipelineAdvance(to: .authenticate) else { return }
        }
        pipelineSerial = identity?.serial ?? pipelineSerial
        pipelineTftVersionRaw = tftVersionRaw
        pipelineRunAuthenticate()
    }

    private func pipelineHandleAuthFailure(_ error: Error) {
        guard pipelineMachine.isRunning else { return }
        if pipelineMachine.stage == .authenticate {
            pipelineFail(AutoLoginPolicy.retryStatusText(for: error))
        } else if pipelineMachine.stage == .reconnectVerify {
            pipelineFail("重连后自动认证失败: \(AutoLoginPolicy.retryStatusText(for: error))")
        }
    }

    private func pipelineHandlePairFailure(_ message: String) {
        guard pipelineMachine.isRunning else { return }
        if pipelineMachine.stage == .authenticate {
            pipelineFail("临时配对失败: \(message)")
        } else if pipelineMachine.stage == .reconnectVerify {
            pipelineFail("重连后临时配对失败: \(message)")
        }
    }

    private func pipelineHandleConnectFailure(_ message: String) {
        guard pipelineMachine.isRunning else { return }
        if pipelineMachine.stage == .connect {
            pipelineFail("连接车辆失败: \(message)")
        } else if pipelineMachine.stage == .reconnectVerify {
            pipelineFail("自动重连仪表失败: \(message)")
        }
    }

    private func pipelineHandleDisconnected(_ reason: String) {
        guard pipelineMachine.isRunning, let stage = pipelineMachine.stage else { return }
        switch stage {
        case .connect, .authenticate, .readWifi, .joinHotspot:
            pipelineFail("蓝牙连接已断开: \(reason)")
        default:
            break
        }
    }

    private func pipelineHandleFlashSuccess() {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .flash else { return }
        guard pipelineAdvance(to: .cooldown) else { return }
        pipelineStatus = "一键刷机: ⑧ 刷写完成，等待仪表重启校验（冷却剩余 \(cooldownRemaining) 秒）..."
    }

    private func pipelineHandleFlashFailure(_ message: String) {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .flash else { return }
        pipelineFail("刷写失败: \(message)")
    }

    private func pipelineHandleCooldownFinished() {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .cooldown else { return }
        guard pipelineAdvance(to: .reconnectVerify) else { return }
        if !pendingPostFlashVerify, let result = postFlashVerifyResult {
            pipelineHandlePostFlashResult(result)
            return
        }
        if authenticated {
            pipelineStatus = "一键刷机: ⑨ 冷却结束，正在重新读取 TFT 版本..."
            return
        }
        pipelineAttemptReconnect()
    }

    private func pipelineHandlePostFlashResult(_ result: String) {
        guard pipelineMachine.isRunning, pipelineMachine.stage == .reconnectVerify else { return }
        if result.contains("通过") {
            pipelineComplete()
        } else {
            pipelineFail("刷后核对未通过: \(result)")
        }
    }

    #if DEBUG
    /// 截图/预览用：把流水线界面放到指定阶段，仅 DEBUG 构建存在。
    func applyDemoPipeline(stage: FlashPipelineStage?,
                           status: String,
                           completed: Set<FlashPipelineStage> = [],
                           failure: FlashPipelineFailure? = nil,
                           awaitingConfirmation: Bool = false,
                           confirmationTarget: FlashPipelineTarget? = nil,
                           confirmed: Bool = false,
                           finished: Bool = false,
                           cooldownRemaining: Int? = nil) {
        pipelineStage = stage
        pipelineCompleted = completed
        pipelineFailure = failure
        pipelineAwaitingConfirmation = awaitingConfirmation
        pipelineConfirmationTarget = confirmationTarget
        pipelineConfirmed = confirmed
        pipelineFinished = finished
        pipelineActive = stage != nil && !finished
        pipelineStatus = status
        if let cooldownRemaining {
            self.cooldownRemaining = cooldownRemaining
        }
    }
    #endif

    // MARK: - helpers

    var versionBanner: (text: String, color: Color) {
        guard let raw = tftVersionRaw else {
            return ("TFT 版本核验: 未读到版本寄存器（请在车机「关于本车」确认 TFT 为 2.5.15）", Palette.amber)
        }
        if raw == NinebotVersion.tft215Raw {
            return ("TFT 版本核验: \(NinebotVersion.format(raw)) (0x025F) [已匹配 2.5.15，可安全刷入完整 4 分区 A/B 包]", Palette.green)
        }
        return ("警告: 检测到 TFT 版本 \(NinebotVersion.format(raw))，非 2.5.15！请先在官方 App 升级后再刷入！", Palette.red)
    }

    static func hex4(_ value: Int) -> String {
        let text = String(value & 0xFFFF, radix: 16, uppercase: true)
        return String(repeating: "0", count: Swift.max(0, 4 - text.count)) + text
    }

    static func describe(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "已开启"
        case .poweredOff: return "未开启"
        case .unauthorized: return "未授权"
        case .unsupported: return "不支持"
        case .resetting: return "重置中"
        default: return "未知"
        }
    }
}

