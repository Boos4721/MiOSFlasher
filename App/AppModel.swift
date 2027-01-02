import Foundation
import SwiftUI
import CoreBluetooth
import Combine
import MiOSFlasherCore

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
    @Published var busy = false
    @Published var savedKeyCount = 0
    /// 配对方式偏好（build78）：默认「使用本机密钥登录」保持连接后自动登录；
    /// 选「临时配对」则连接识别后不自动登录，等手动点。持久化到 UserDefaults。
    @Published var pairingMethodPreference: PairingMethod =
        PairingMethodPolicy.resolvePreference(
            rawValue: UserDefaults.standard.string(forKey: PairingMethodPolicy.preferenceDefaultsKey)) {
        didSet {
            UserDefaults.standard.set(pairingMethodPreference.rawValue,
                                      forKey: PairingMethodPolicy.preferenceDefaultsKey)
        }
    }
    /// 本机钥匙串里是否有当前识别车辆的密钥（手动「使用本机密钥登录」可用性）。
    @Published private(set) var hasLocalKeyForCurrentVehicle = false
    /// 正在进行的配对动作（连接卡按钮文案区分「登录中...」/「配对中...」）。
    @Published private(set) var pairingActionInProgress: PairingMethod?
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
    /// build81「不保留主题数据」勾选：默认不勾（保留），不持久化；
    /// 勾选后刷前删 /data/mios/*.ntm，删净后自动复位，删失败保留勾选供重试。
    @Published var flashDiscardThemeData = false
    /// build83 TFT 刷写传输选择：默认 Wi-Fi；蓝牙跳过热点（预览）。
    /// 不持久化，每次启动回到 Wi-Fi 默认。流水线启动时快照本轮传输。
    @Published var flashTransport: TftFlashTransport = .wifi {
        didSet {
            guard oldValue != flashTransport else { return }
            log("刷写传输切换为\(flashTransport.title)：\(flashTransport.detail)")
        }
    }
    /// 本轮实际传输：流水线进行中以启动快照为准，手动刷机用当前选择。
    var effectiveFlashTransport: TftFlashTransport {
        pipelineMachine.isActive ? pipelineMachine.transport : flashTransport
    }
    @Published var flashFailed = false
    @Published private(set) var cooldownRemaining = 0
    @Published var pendingPostFlashVerify = false
    @Published var postFlashVerifyResult: String?

    // MARK: Themes
    @Published var catalog: MthClient.Catalog?
    /// 智能续航 v2（build76，16869 0x40/0x41）。
    @Published var smartRangeStatus: MthClient.SmartRangeStatus?
    @Published var smartRangeBusy = false
    @Published var smartRangeUnsupported = false
    @Published var smartRangeMessage = "智能续航状态: 未查询（连接车机热点后点「查询学习状态」）"
    @Published var smartRangeAhInput = UserDefaults.standard.string(forKey: "last_smart_range_ah") ?? ""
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

    // MARK: Interrupted-operation recovery (build72 journal)
    @Published var recoveryJournal: OperationJournal?
    @Published var recoveryDecision: OperationRecoveryDecision?
    @Published var recoveryMessage: String?
    @Published var recoveryChecking = false

    // MARK: Flash interruption guard (F1)
    /// Active guard state while firmware flash / theme upload is running.
    @Published private(set) var flashGuardActive: FlashGuard.Operation?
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
    /// 本轮流水线传输快照（界面节点/确认面板按此渲染）。
    @Published private(set) var pipelineTransport: TftFlashTransport = .wifi

    // MARK: Log
    @Published var logs: [LogEntry] = []

    // MARK: Local import
    /// App 沙盒 Documents 里的 .bin / .ntm（免选择器直接导入用）。
    @Published var localFiles: [LocalFile] = []
    /// App 沙盒 Documents（含 Inbox）里的 .ntm 主题文件（后台校验后发布）。
    @Published var localThemeFiles: [ThemeFileEntry] = []
    @Published var localThemeFilesLoading = false
    /// 批量导入/删除进行中的进度文案；非 nil 时拒绝新的批量操作，避免并发改同一批文件。
    @Published var batchThemeOperation: String?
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
    let keyStore = PairingKeyStore()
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
    var logBuffer = LogBuffer(capacity: AppModel.maxLogLines)
    private var autoConnectAttemptedSerial: String?
    private var flashToken: CancelToken?
    private var gate = OperationGate()
    private var cooldownTask: Task<Void, Never>?
    private var validatedFirmwareCache: ValidatedFirmware?
    /// build49 已二次确认的非标准固件 cacheKey；startFlash 据此放行。
    private var confirmedNonstandardCacheKey: String?
    /// build62 已完成免责倒计时确认的强制固件 cacheKey。
    var confirmedForceFlashCacheKey: String?
    private var forceFlashCountdownTask: Task<Void, Never>?
    private var forceFlashPendingPipeline = false
    var importedFirmwareStamp: String?
    var importedThemePath: String?
    private var firmwareValidationGeneration = 0
    private var hotspotJoiner: HotspotJoiner?
    /// 本轮认证后是否已自动触发读 Wi-Fi→连热点（防失败循环重试，换车/断开重置）。
    private var autoHotspotChainAttempted = false
    var localThemeFileGeneration = 0
    var localThemeFilePublishStep = 0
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
        BackgroundContinuationManager.shared.onLog = { [weak self] message in
            self?.log(message)
        }
        loadOperationRecoveryOnLaunch()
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

    /// build74 隐藏 DIS 刷入：顶栏版本号连点 7 次打开，普通界面无入口。
    @Published var showHiddenDisFlash = false
    @Published var disFlashBusy = false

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
        parts.append("已申请后台继续运行并登记系统后台处理任务，切后台/锁屏会尽量继续，灵动岛显示进度；但系统宽限到期后仍可能挂起。")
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
        flashGuardBackgrounded = flashGuard.isInBackground
        flashGuardLowBattery = flashGuard.lowBatteryWarned
    }

    func beginFlashGuard(_ operation: FlashGuard.Operation) {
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

    func finishFlashGuardSuccess(_ operation: FlashGuard.Operation, detail: String) {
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

    func finishFlashGuardFailure(_ operation: FlashGuard.Operation, reason: String) {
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
    func handleScenePhaseChange(isActive: Bool, isBackground: Bool = false) {
        if isActive {
            BackgroundContinuationManager.shared.noteReturnedToForeground()
            reconcileOperationRecoveryIfNeeded()
            guard flashGuard.isInBackground else { return }
            let status = flashGuard.noteReturnedToForeground()
            applyGuardSideEffects()
            flashGuardResumeStatus = status
            flashGuardResumeMessage = status.message
            if let message = status.message {
                log("[守护] \(message)")
            }
        } else {
            if isBackground {
                BackgroundContinuationManager.shared.noteEnteredBackground()
            }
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
                self.statusText = FriendlyError.message(for: error, context: "连接车辆")
                self.statusColor = Palette.red
                self.log("[ERR] \(error.localizedDescription)")
                self.pipelineHandleConnectFailure(FriendlyError.message(for: error, context: "连接车辆"))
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
        hasLocalKeyForCurrentVehicle = false
        pairingActionInProgress = nil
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

    /// 「使用本机密钥登录」当前不可用原因；可用时 nil（连接卡就地小字说明用）。
    var savedKeyLoginUnavailableReason: String? {
        PairingMethodPolicy.savedKeyLoginUnavailableReason(
            identityRecognized: identity != nil,
            vehicleSavedKey: identity?.savedKeyOnVehicle ?? false,
            hasLocalKey: hasLocalKeyForCurrentVehicle,
            authenticated: authenticated)
    }

    var canLoginWithSavedKey: Bool { savedKeyLoginUnavailableReason == nil }

    /// 同步「本机是否有当前车辆密钥」与钥匙串计数（清除/删除/保存密钥后调用）。
    func refreshLocalKeyState() {
        savedKeyCount = keyStore.count()
        if let identity {
            hasLocalKeyForCurrentVehicle = keyStore.load(identifier: identity.serial) != nil
        } else {
            hasLocalKeyForCurrentVehicle = false
        }
    }

    private func handleIdentity(_ identity: VehicleIdentity) {
        self.identity = identity
        busy = false
        reconcileOperationRecoveryIfNeeded()
        rememberVehicle(identity.serial)
        let saved = keyStore.load(identifier: identity.serial)
        hasLocalKeyForCurrentVehicle = saved != nil
        if let saved, identity.savedKeyOnVehicle {
            if PairingMethodPolicy.shouldAutoLoginOnIdentity(
                preference: pairingMethodPreference,
                identityRecognized: true,
                vehicleSavedKey: identity.savedKeyOnVehicle,
                hasLocalKey: true,
                authenticated: authenticated) {
                log("检测到本机已保存密钥，尝试自动认证...")
                pipelineHandleIdentity(identity, hasSavedKey: true)
                attemptAutoLogin(identity: identity, key: saved)
            } else {
                // 偏好为临时配对：连接后不自动登录，等用户手动选方式。
                statusText = "已识别车辆，已按偏好等待手动配对：请点击「临时配对」并按车把键确认，或点「使用本机密钥登录」"
                statusColor = Palette.amber
                endOperation(.connecting)
                pipelineHandleIdentity(identity, hasSavedKey: true, waitingForManualPairing: true)
            }
        } else {
            statusText = "已识别车辆，请点击「临时配对」并按车把键确认"
            statusColor = Palette.amber
            endOperation(.connecting)
            pipelineHandleIdentity(identity, hasSavedKey: false)
        }
    }

    /// 手动「使用本机密钥登录」（build78 新增入口）：车辆已保存密钥且本机有对应密钥时，
    /// 用已存密钥走 0x5D 认证；不按车把键、不换密钥。失败重试一次（VehicleSession 内，
    /// 500ms 间隔），最终失败导向临时配对；仅密钥明确无效才删本机密钥。
    func loginWithSavedKey() {
        guard let identity else {
            statusText = "先扫描并连接车辆，识别到车辆 SN 后才能使用本机密钥登录"
            statusColor = Palette.amber
            return
        }
        if let reason = savedKeyLoginUnavailableReason {
            statusText = reason
            statusColor = Palette.amber
            log("[ERR] 使用本机密钥登录不可用: \(reason)")
            return
        }
        guard let key = keyStore.load(identifier: identity.serial) else {
            hasLocalKeyForCurrentVehicle = false
            statusText = "本机钥匙串没有这辆车的密钥，请用「临时配对」按车把键确认"
            statusColor = Palette.amber
            return
        }
        guard !busy, beginOperation(.connecting) else {
            _ = rejectOperation(.connecting, action: "使用本机密钥登录")
            return
        }
        busy = true
        pairingActionInProgress = .savedKeyLogin
        statusText = "正在使用本机密钥登录..."
        statusColor = Palette.toneB
        log("手动使用本机密钥登录 \(identity.serial)")
        Task {
            do {
                try await session.loginWithSavedKey(identity: identity, key: key)
                // 成功后走现有 handleAuthenticated（版本探测 + 自动读 Wi-Fi/连热点）。
                self.log("本机密钥登录成功")
            } catch {
                let guidance = PairingMethodPolicy.failureGuidance(for: error)
                self.log("[ERR] 本机密钥登录未通过: \(error.localizedDescription)")
                let disconnected = self.identity == nil || self.identity?.serial != identity.serial
                if guidance.shouldDeleteSavedKey {
                    self.keyStore.remove(identifier: identity.serial)
                }
                self.refreshLocalKeyState()
                self.busy = false
                self.pairingActionInProgress = nil
                self.endOperation(.connecting)
                if !disconnected {
                    self.statusText = guidance.statusText
                    self.statusColor = Palette.amber
                }
                // 一键流水线等待手动配对时不判失败，导向临时配对继续等。
                if self.pipelineMachine.isRunning, self.pipelineMachine.stage == .authenticate {
                    self.pipelineStatus = "一键刷机: ② 本机密钥登录未通过，请点击「临时配对」并按车把键确认..."
                }
            }
        }
    }

    private func attemptAutoLogin(identity: VehicleIdentity, key: [UInt8]) {
        pairingActionInProgress = .savedKeyLogin
        Task {
            do {
                try await session.login(identity: identity, key: key)
            } catch {
                self.pairingActionInProgress = nil
                let kind = AutoLoginPolicy.classify(error)
                self.log("[ERR] 自动认证未通过 (\(kind)): \(error.localizedDescription)")
                // 若连接已断开（handleDisconnected 已清空 identity 并设置状态），不要覆盖断开状态。
                let disconnected = self.identity == nil || self.identity?.serial != identity.serial
                if AutoLoginPolicy.shouldDeleteSavedKey(for: error) {
                    self.keyStore.remove(identifier: identity.serial)
                    self.refreshLocalKeyState()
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
        pairingActionInProgress = .temporaryPairing
        statusText = "正在临时配对，请准备按车把键..."
        statusColor = Palette.amber
        Task {
            do {
                let key = try await session.pair(identity: identity)
                self.keyStore.save(identifier: identity.serial, key: key)
                self.refreshLocalKeyState()
                // 新密钥已存本机，偏好切回本机密钥登录，下次连接自动登录。
                self.pairingMethodPreference = PairingMethodPolicy.preferenceAfterTemporaryPairingSuccess
                self.log("临时配对成功，密钥已保存到钥匙串")
                self.scheduleAutoHotspotAfterPairing()
            } catch {
                self.busy = false
                self.pairingActionInProgress = nil
                self.endOperation(.connecting)
                self.statusText = FriendlyError.message(for: error, context: "临时配对") + " 请确认已按车把键确认后重试。"
                self.statusColor = Palette.red
                self.log("[ERR] \(error.localizedDescription)")
                self.pipelineHandlePairFailure(FriendlyError.message(for: error, context: "临时配对"))
            }
        }
    }

    private func handleAuthenticated() {
        authenticated = true
        busy = false
        pairingActionInProgress = nil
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
            self.reconcileOperationRecoveryIfNeeded()
            if self.pendingPostFlashVerify {
                self.evaluatePostFlashVerify()
            }
            self.pipelineHandleAuthenticated()
            self.maybeAutoReadWifiAfterAuth()
        }
    }

    /// build3：扫描到车机自动连接、自动认证后，自动读 Wi-Fi 参数并连热点，不用手动点。
    private func maybeAutoReadWifiAfterAuth() {
        // 蓝牙刷写跳过热点：选了蓝牙就不自动读 Wi-Fi/连热点。
        guard effectiveFlashTransport == .wifi else { return }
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
        guard effectiveFlashTransport == .wifi else { return }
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
                        let reason = self.conflictReason(for: .wifi) ?? "正在进行其他操作，请等它完成后再试"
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
                readError = FriendlyError.message(for: error, context: "读取车机 Wi-Fi 信息")
                self.wifiStatus = FriendlyError.message(for: error, context: "读取车机 Wi-Fi 信息")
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
                    return WifiProbeOutcome(rtt: nil, error: FriendlyError.message(for: error, context: "测试 Wi-Fi 通道"))
                }
            }.value
            self.wifiBusy = false
            self.endOperation(.wifi)
            if let rtt = outcome.rtt {
                self.wifiStatus = "Wi-Fi 通道已就绪: \(host):\(port) (延迟 \(rtt) ms) [可直接刷机]"
                self.log("TCP \(host):\(port) 已连通，延迟 \(rtt) ms")
            } else {
                let message = outcome.error ?? "未知错误"
                self.wifiStatus = "已连上车机 Wi-Fi，但车辆没有响应：\(message)"
                self.log("[ERR] \(message)")
            }
        }
    }

    // MARK: - Firmware

    nonisolated static func readImportedFile(url: URL, maxBytes: Int) -> ImportOutcome {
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
            return .failure(FriendlyError.message(for: error, context: "读取所选文件"))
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
            throw NinebotError.validation("固件包校验没通过：文件大小不对，可能下载不完整。已停止刷机，请重新下载固件包再校验")
        }
        let sha = Hex.encode(SHA256Hash.hash(data))
        guard sha.caseInsensitiveCompare(asset.expectedSha256) == .orderedSame else {
            throw NinebotError.validation("固件包校验没通过：文件内容与官方不一致，可能已损坏。已停止刷机，请重新下载固件包再校验")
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
            return .failure(FailureMessage(message: FriendlyError.message(for: error, context: "校验固件包")))
        }
    }

    // build49：供 VehicleHealthSupport 手动入口预校验/二次确认使用。
    func currentFirmwareCacheKeyForHealth() -> String { currentFirmwareCacheKey() }
    func validatedFirmwareCacheForHealth() -> ValidatedFirmware? { validatedFirmwareCache }
    func pipelineValidatedFirmwareForHealth() -> ValidatedFirmware? { pipelineValidatedFirmware }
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
                self.flashStage = FriendlyError.message(forRaw: failure.message, context: "校验固件包")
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
        // 缓存未命中时只拦未知当前版本，目标包校验后在任务内做跨版本门槛。
        if let gateMessage = validatedFirmwareCache.map({ FlashPipelinePolicy.tftGateError(versionRaw: tftVersionRaw,
                                                              targetFirmwareVersionRaw: $0.info.firmwareVersion,
                                                              isForced: $0.info.isForced) })
            ?? FlashPipelinePolicy.tftKnownGateError(versionRaw: tftVersionRaw) {
            flashStage = "状态: \(gateMessage)"
            flashFailed = true
            flashProgress = 0
            flashStats = "进度: 失败 | 速率: - | 剩余: -"
            log("[ERR] \(gateMessage)")
            return
        }
        let transport = effectiveFlashTransport
        // 蓝牙路径删主题数据不成立：勾选即阻止并说明需 Wi-Fi，不静默跳过。
        if let block = FlashTransportPolicy.discardThemeDataBlockReason(
            transport: transport, discardThemeData: flashDiscardThemeData) {
            flashStage = "状态: \(block)"
            flashFailed = true
            flashProgress = 0
            flashStats = "进度: 失败 | 速率: - | 剩余: -"
            log("[ERR] \(block)")
            return
        }
        if transport == .bluetooth, !authenticated {
            let reason = "蓝牙刷写需要先连接并认证车辆（跳过热点，但蓝牙通道必须就绪）"
            flashStage = "状态: \(reason)"
            flashFailed = true
            flashProgress = 0
            flashStats = "进度: 失败 | 速率: - | 剩余: -"
            log("[ERR] \(reason)")
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard transport == .bluetooth || !host.isEmpty else {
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
        let discardThemeData = flashDiscardThemeData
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
        log(transport == .bluetooth
            ? "开始蓝牙刷机: \(choice.shortTitle) -> TFT 板 0x23（跳过热点，保留主题数据）"
            : "开始刷机: \(choice.shortTitle) -> \(host):\(port)\(discardThemeData ? "（不保留主题数据：刷前删 /data/mios/*.ntm）" : "（保留主题数据）")")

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
            // build80：目标包版本已知后做跨版本门槛（升级/强制降级已在体检强警告二次确认）。
            if let gateMessage = FlashPipelinePolicy.tftGateError(versionRaw: self.tftVersionRaw,
                                                                  targetFirmwareVersionRaw: validated.info.firmwareVersion,
                                                                  isForced: validated.info.isForced) {
                self.finishFlashFailure(gateMessage)
                return
            }
            // build49：非标准头未经二次确认一律拒绝（回滚包为标准头不受影响）。
            if !validated.info.isForced, !validated.info.isStandardFirmwareVersion,
               self.confirmedNonstandardCacheKey != validated.cacheKey {
                self.finishFlashFailure("这个固件包的版本不是预期的 2.5.15，已停止刷机。如确认要刷，请先完成强警告二次确认；不确定请换回官方/回滚包")
                return
            }
            if !validated.info.isForced, !validated.info.isStandardFirmwareVersion {
                self.log("[WARN] 用户已二次确认非标准固件头 fwVer=\(validated.info.firmwareVersionHex)（\(validated.label)），继续刷写")
            }
            self.log(validated.info.isForced
                ? "强制刷入准备完成: \(validated.label) | \(validated.inspection.totalBytes) B | MD5 \(Hex.encode(Array(validated.info.md5[0..<6])))"
                : "固件校验通过: \(validated.label) | \(validated.inspection.versionLabel) | \(validated.inspection.totalBytes) B | MD5 \(Hex.encode(Array(validated.info.md5[0..<6])))")
            // 蓝牙 counter 预检（BEGIN 前最坏情况）：余量不够走完就停，
            // 要求断开重连复位 counter 后再刷，不中途耗尽假报。
            if transport == .bluetooth {
                let budget = BleCounterBudget.preflightWorstCase(
                    firmwareBytes: validated.data.count,
                    headroom: self.session.encryptionCounterHeadroomSync())
                self.log("[BLE-TFT] counter 预检: 余量约 \(budget.headroom)，最坏预计需约 \(budget.requiredHeadroom)（\(budget.remainingPackets) 包逐包应答估算）")
                guard budget.isSufficient else {
                    self.finishFlashFailure(budget.insufficientMessage)
                    return
                }
            }
            // build81「不保留主题数据」：全部校验/门槛/确认通过后、OTA 传输前删除。
            // 此时热点已加入、16869 可达，删除可逐个复查；任一没删掉就中止刷机，
            // 不让用户以为已清干净。未勾选则完全不碰主题数据（默认保留）。
            // 顺序：先删主题、再做 /data 清理+空间复查（见下），避免删主题
            // 本可腾够空间却被空间预检误拦。
            if discardThemeData {
                self.flashStage = "状态: 不保留主题数据：正在删除 /data/mios 下 .ntm 并复查..."
                let wipeOutcome = await Task.detached(priority: .userInitiated) {
                    self.wipeThemeDataBeforeFlash(host: host)
                }.value
                guard wipeOutcome.succeeded else {
                    self.finishFlashFailure(wipeOutcome.summary)
                    return
                }
                // 已删净：勾选复位，避免下次刷机误重复删除；刷写随后失败主题也不恢复（强警告已明说）。
                self.flashDiscardThemeData = false
                if token.isCancelled {
                    self.finishFlashFailure("已取消刷机；主题数据已按勾选删除且不可恢复，需重新上传")
                    return
                }
            }
            // status=3 修复：Wi-Fi 刷写在全部校验/确认后、OTA BEGIN 前自动
            // FS_STAT cleanOrphans 清理 /data 残留并核空间；清理后剩余小于
            // 固件包就拦截不发 BEGIN。勾了「不保留主题数据」时上面已先删
            // 主题，这里是删后复查。旧固件不支持 FS_STAT 时空间未知、警告
            // 继续（缺数据不等于零）；清理通道失败拦截并引导，不假报。
            // 蓝牙走不了 16869：明确说明跳过预检，不假装查过。
            if transport == .bluetooth {
                self.log("[WARN] [空间预检] \(FlashDataPreflight.bluetoothSkipSummary)")
                self.flashStage = "状态: \(FlashDataPreflight.bluetoothSkipSummary)"
            } else {
                self.flashStage = "状态: 刷写前清理 /data 残留并核剩余空间..."
                let preflight = await Task.detached(priority: .userInitiated) {
                    self.preflightDataSpaceBeforeFlash(
                        host: host, firmwareBytes: validated.data.count,
                        discardThemeDataApplied: discardThemeData)
                }.value
                if let stat = preflight.stat {
                    self.dataStat = stat
                    self.dataStatUnsupported = false
                }
                switch preflight.outcome {
                case .blocked(let message):
                    self.finishFlashFailure(message)
                    return
                case .proceed(let summary):
                    self.flashStage = "状态: \(summary)"
                case .proceedUnknown(let summary):
                    self.dataStatUnsupported = true
                    self.flashStage = "状态: \(summary)"
                }
                if token.isCancelled {
                    self.finishFlashFailure(discardThemeData
                        ? "已取消刷机，未发送 BEGIN；主题数据已按勾选删除且不可恢复，需重新上传"
                        : "已取消刷机，未发送 BEGIN，车机未被改动")
                    return
                }
            }
            // Write-ahead journal before the first dashboard command; it
            // never bypasses the guard/confirmations above.
            self.beginFirmwareJournal(validated: validated, choice: choice,
                                      host: transport == .bluetooth ? "" : host,
                                      port: port, transport: transport)
            self.flashStage = transport == .bluetooth
                ? "状态: 正在经蓝牙连接 TFT 板 0x23（跳过热点）..."
                : "状态: 正在连接车机 \(host):\(port) ..."

            let bleSession = self.session
            let outcome = await Task.detached(priority: .userInitiated) { () -> FlashOutcome in
                let link: OtaLink = transport == .bluetooth
                    ? BleTftOtaLink(session: bleSession, isCancelled: { token.isCancelled })
                    : TcpOtaLink(host: host, port: port)
                do {
                    if let tcp = link as? TcpOtaLink {
                        try tcp.open(timeout: 4.5)
                    } else if let ble = link as? BleTftOtaLink {
                        try ble.open()
                    }
                    // 蓝牙明显慢于 Wi-Fi：总时长上限放宽到 1 小时，
                    // 其余重传上限与校验口径与 Wi-Fi 完全一致。
                    let limits = transport == .bluetooth
                        ? TftOtaSession.Limits(maxTotalDuration: 3600)
                        : TftOtaSession.Limits.default
                    let session = TftOtaSession(
                        link: link, firmware: validated.data, packageInfo: validated.info,
                        limits: limits, transport: transport,
                        counterHeadroom: transport == .bluetooth
                            ? { bleSession.encryptionCounterHeadroomSync() } : nil)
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
                    }, isCancelled: { token.isCancelled }, eventHandler: { event in
                        self.handleFirmwareEvent(event)
                    })
                    link.close()
                    return FlashOutcome(label: validated.label, error: nil)
                } catch {
                    link.close()
                    return FlashOutcome(label: nil, error: FriendlyError.message(for: error, context: "刷写固件"))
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
                self.finishJournalSuccess()
                self.finishFlashGuardSuccess(.firmwareFlash, detail: label)
                self.startPostFlashCooldown()
                self.pipelineHandleFlashSuccess()
            } else {
                self.finishJournalFailure(outcome.error ?? "未知错误")
                self.finishFlashFailure(outcome.error ?? "未知错误")
                self.reconcileOperationRecoveryIfNeeded()
            }
        }
    }

    private func finishFlashFailure(_ rawMessage: String) {
        // status=3/4/5 类失败统一补具体下一步（保持通电、清 /data 残留、
        // 删旧主题后重刷支持断点续传、勿反复断电轮刷），不只报错误码。
        let message = FlashFailureGuidance.augment(rawMessage)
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
            postFlashVerifyResult = "还没读到仪表版本：请确认仪表已重启完成，重新连接蓝牙后再核对"
            pipelineHandlePostFlashResult(postFlashVerifyResult ?? "")
            return
        }
        pendingPostFlashVerify = false
        // build80：按目标包版本核对（升级/降级后不应再报非 2.5.15）；目标未知时按 2.5.15。
        let expectedRaw: Int = {
            if let info = validatedFirmwareCache?.info, !info.isForced,
               let c = NinebotVersion.packageComponents(firmwareVersion: info.firmwareVersion),
               c.major < 16, c.minor < 16, c.patch < 16 {
                return (c.major << 8) | (c.minor << 4) | c.patch
            }
            return NinebotVersion.tft215Raw
        }()
        if tft == expectedRaw {
            postFlashVerifyResult = "刷后核对通过：TFT 版本为 \(NinebotVersion.format(tft)) (0x\(AppModel.hex4(tft)))，与目标固件一致"
            log("[核对] \(postFlashVerifyResult!)")
        } else {
            postFlashVerifyResult = "警告：刷后 TFT 版本为 \(NinebotVersion.format(tft)) (0x\(AppModel.hex4(tft)))，不是预期的 \(NinebotVersion.format(expectedRaw))，请重新校验或回滚"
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

    // MARK: - One-tap flash pipeline (Item 3)

    private func syncPipeline() {
        pipelineTransport = pipelineMachine.transport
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
        guard pipelineMachine.start(transport: flashTransport) else { return }
        pipelineValidatedFirmware = nil
        pipelineSerial = identity?.serial
        pipelineTftVersionRaw = tftVersionRaw
        pipelineReconnectName = nil
        pipelineReconnectAttemptedName = nil
        pipelineClearTransientHandlers()
        pipelineStatus = "一键刷机: ① 连接车辆..."
        syncPipeline()
        log("一键刷机流水线启动（传输：\(pipelineMachine.transport.title)\(pipelineMachine.transport == .bluetooth ? "，跳过热点" : "")）")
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
            } else if pipelineMachine.transport == .bluetooth, failure.stage == .readWifi {
                override = .authenticate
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
                                  subject: target.transport == .bluetooth
                                      ? "一键蓝牙刷机 → \(target.serial) · TFT 板 0x23（跳过热点）"
                                      : "一键刷机 → \(target.serial) · \(target.ip):\(target.port)",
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
            // 只差「不保留主题数据」勾选时不打回重核对：体检页合并确认仍在后面把关。
            let onlyDiscardChanged = pipelineMachine.confirmation.map { old in
                FlashPipelineTarget(serial: currentTarget.serial, ip: currentTarget.ip,
                                    port: currentTarget.port,
                                    firmwareLabel: currentTarget.firmwareLabel,
                                    firmwareVersion: currentTarget.firmwareVersion,
                                    tftVersionRaw: currentTarget.tftVersionRaw,
                                    firmwareVersionRaw: currentTarget.firmwareVersionRaw,
                                    isForced: currentTarget.isForced,
                                    discardThemeData: old.discardThemeData,
                                    transport: currentTarget.transport) == old
            } ?? false
            guard pipelineAwaitConfirmation(currentTarget) else { return }
            if !onlyDiscardChanged {
                pipelineStatus = "一键刷机: ⑥ 刷前确认 — 目标信息已变更，请重新核对后点击「确认开始刷机」"
                return
            }
        }
        if currentTarget.discardThemeData {
            log("[WARN] 一键刷机已勾选「不保留主题数据」并经合并确认，刷前将删除 /data/mios/*.ntm")
        }
        if let reason = FlashPipelinePolicy.canStart(operation: gate.current,
                                                     cooldownRemaining: gate.cooldownRemaining()) {
            pipelineFail("刷前确认失败: \(reason)")
            return
        }
        if let gateMessage = FlashPipelinePolicy.tftGateError(versionRaw: tftVersionRaw ?? pipelineTftVersionRaw,
                                                              targetFirmwareVersionRaw: validated.info.firmwareVersion,
                                                              isForced: validated.info.isForced) {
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
        log(currentTarget.transport == .bluetooth
            ? "一键刷机: 刷前确认通过 -> SN \(currentTarget.serial) | 蓝牙 TFT 板 0x23 | 固件 \(currentTarget.firmwareLabel) \(currentTarget.firmwareVersion)"
            : "一键刷机: 刷前确认通过 -> SN \(currentTarget.serial) | \(currentTarget.ip):\(currentTarget.port) | 固件 \(currentTarget.firmwareLabel) \(currentTarget.firmwareVersion)")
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
            if let gateMessage = FlashPipelinePolicy.tftKnownGateError(versionRaw: pipelineTftVersionRaw) {
                pipelineFail(gateMessage)
                return
            }
            if pipelineMachine.transport == .bluetooth {
                // 蓝牙跳过读 Wi-Fi 参数与加入热点，认证后直达校验固件。
                guard pipelineAdvance(to: .validateFirmware) else { return }
                pipelineStatus = "一键刷机: ③ 蓝牙传输跳过热点，校验固件..."
                log("一键刷机: 蓝牙传输跳过热点阶段")
                pipelineRunCurrentStage()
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
            if pairingMethodPreference == .temporaryPairing {
                // 偏好为临时配对：不自动登录，等手动配对后由 handleAuthenticated 继续流水线。
                pipelineStatus = "一键刷机: ② 已按配对偏好等待手动配对，请点「临时配对」并按车把键确认..."
                return
            }
            if busy {
                pipelineStatus = "一键刷机: ② 正在自动登录 \(identity.serial)..."
                return
            }
            guard operation == .idle, beginOperation(.connecting) else {
                pipelineFail("正在进行其他操作，一键刷机没能继续：请等当前操作完成后再重试")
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
        guard pipelineMachine.transport == .wifi else {
            // 蓝牙流水线不应进入热点阶段；防御性直达校验，绝不连热点。
            if pipelineMachine.stage == .readWifi || pipelineMachine.stage == .joinHotspot {
                pipelineFail("蓝牙流水线状态异常：不应进入热点阶段，请取消后重试")
            }
            return
        }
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
                if let gateMessage = FlashPipelinePolicy.tftGateError(versionRaw: self.pipelineTftVersionRaw,
                                                                      targetFirmwareVersionRaw: validated.info.firmwareVersion,
                                                                      isForced: validated.info.isForced) {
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
                self.pipelineFail(FriendlyError.message(forRaw: failure.message, context: "校验固件包"))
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
                                   isForced: validated.info.isForced,
                                   discardThemeData: flashDiscardThemeData,
                                   transport: pipelineMachine.transport)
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

    private func pipelineHandleIdentity(_ identity: VehicleIdentity, hasSavedKey: Bool,
                                        waitingForManualPairing: Bool = false) {
        guard pipelineMachine.isRunning else { return }
        if pipelineMachine.stage == .connect {
            guard pipelineAdvance(to: .authenticate) else { return }
        }
        guard pipelineMachine.stage == .authenticate else { return }
        pipelineSerial = identity.serial
        if waitingForManualPairing {
            // 偏好为临时配对：流水线不自动登录，等手动点「临时配对」/「使用本机密钥登录」。
            pipelineStatus = "一键刷机: ② 已识别 \(identity.serial)，已按配对偏好等待手动配对，请点「临时配对」并按车把键确认..."
            log("一键刷机: 已按配对偏好等待手动配对")
        } else if hasSavedKey {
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

}

