import Foundation
import MiOSFlasherCore

/// 内置主题自动更新（build35）：启动检查、沙盒更新、卡片徽标与提示。
/// 与应用更新共用「自动检查更新」开关与下载线路；忽略版本按主题分别记录。
@MainActor
extension AppModel {
    nonisolated static let themeUpdateTag = "[主题更新]"

    // MARK: - Preferences / state

    func loadBundledThemeUpdatePreferences() {
        refreshBundledThemeUpdatedRecords()
    }

    func refreshBundledThemeUpdatedRecords() {
        var records: [String: BundledThemeStoredRecord] = [:]
        var names = Set(BuiltinTheme.allCases.map(\.rawValue))
        names.formUnion(BundledThemeCatalog.all.map(\.name))
        for name in names {
            if let record = AppModel.bundledThemeUpdateStore.validStoredRecord(for: name) {
                records[name] = record
            }
        }
        bundledThemeUpdatedRecords = records
    }

    func bundledThemeUpdateState(for theme: BuiltinTheme) -> BundledThemeUpdateState {
        bundledThemeUpdateStates[theme.rawValue] ?? .idle
    }

    func bundledThemeUpdateState(forName name: String) -> BundledThemeUpdateState {
        bundledThemeUpdateStates[name] ?? .idle
    }

    /// 主题卡版本标签：沙盒有有效更新显示「已更新 v…」，否则显示索引里的「内置 v…」。
    func bundledThemeVersionLabel(for theme: BuiltinTheme) -> String? {
        if let record = bundledThemeUpdatedRecords[theme.rawValue] {
            return "已更新 v\(record.version)"
        }
        if let version = AppModel.bundledThemeVersion(for: theme) {
            return "内置 v\(version)"
        }
        return nil
    }

    // MARK: - Launch check

    /// 启动时自动检查内置主题更新（与 App 更新共用开关；每次启动都检查）。
    func autoCheckBundledThemeUpdatesIfNeeded() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MIOS_UI_DEMO"] == "1" { return }
        #endif
        guard !bundledThemeUpdateChecking else { return }
        guard LaunchUpdatePolicy.shouldAutoCheck(autoCheckEnabled: appUpdateStore.autoCheckEnabled) else { return }
        guard !AppModel.updatableBundledThemes.isEmpty else { return }
        log("\(Self.themeUpdateTag) 启动自动检查内置主题更新")
        Task { await checkBundledThemeUpdates(manual: false) }
    }

    func checkBundledThemeUpdatesManually() {
        Task { await checkBundledThemeUpdates(manual: true) }
    }

    func checkBundledThemeUpdates(manual: Bool) async {
        guard !bundledThemeUpdateChecking else { return }
        let entries = AppModel.updatableBundledThemes
        guard !entries.isEmpty else {
            if manual { log("\(Self.themeUpdateTag) 当前没有可更新的内置主题") }
            return
        }
        bundledThemeUpdateChecking = true
        defer {
            bundledThemeUpdateChecking = false
            bundledThemeUpdateLastCheckAt = Date()
        }
        log("\(Self.themeUpdateTag) 正在检查主题更新（\(entries.map(\.name).joined(separator: ", "))）")
        for entry in entries {
            bundledThemeUpdateStates[entry.name] = .checking
            let outcome = await BundledThemeUpdateChecker.fetchManifest(entry: entry,
                                                                         preferredRoute: appUpdateRoute,
                                                                         session: .shared)
            switch outcome {
            case .failure(let message):
                bundledThemeUpdateStates[entry.name] = .checkFailed(message)
                if manual {
                    log("[WARN] \(Self.themeUpdateTag) 检查主题更新失败（\(entry.name)）: \(message)")
                } else {
                    // 自动检查失败保持静默：只记日志，不弹窗。
                    log("[WARN] \(Self.themeUpdateTag) 自动检查主题更新失败（\(entry.name)），已静默处理: \(message)")
                }
            case .success(let manifest):
                guard let resolution = AppModel.resolveBundledTheme(name: entry.name) else {
                    let message = "无法读取内置主题文件"
                    bundledThemeUpdateStates[entry.name] = .checkFailed(message)
                    log("[WARN] \(Self.themeUpdateTag) 检查主题更新失败（\(entry.name)）: \(message)")
                    continue
                }
                let policy = bundledThemeUpdatePreferences.promptPolicy(for: manifest,
                                                                        effectiveSHA256: resolution.sha256)
                switch policy {
                case .none:
                    bundledThemeUpdateStates[entry.name] = .upToDate(manifest)
                    log("\(Self.themeUpdateTag) \(entry.title) 已是最新 v\(manifest.version)（SHA-256 与清单一致）")
                case .ignored(let version):
                    bundledThemeUpdateStates[entry.name] = .available(manifest)
                    log("\(Self.themeUpdateTag) 发现主题更新 v\(version)（\(entry.title)），该版本已被忽略")
                case .optional:
                    bundledThemeUpdateStates[entry.name] = .available(manifest)
                    log("\(Self.themeUpdateTag) 发现主题更新 v\(manifest.version)（\(entry.title)）· \(resolution.size) B · SHA-256 \(manifest.sha256.prefix(12))…")
                    presentBundledThemeUpdatePromptIfNeeded(entry: entry,
                                                            manifest: manifest,
                                                            resolution: resolution,
                                                            manual: manual)
                }
            }
        }
    }

    private func presentBundledThemeUpdatePromptIfNeeded(entry: BundledThemeCatalogEntry,
                                                         manifest: BundledThemeManifest,
                                                         resolution: BundledThemeResolution,
                                                         manual: Bool) {
        let key = "\(entry.name)@\(manifest.version)"
        guard manual || !bundledThemeUpdatePromptedVersions.contains(key) else { return }
        bundledThemeUpdatePromptedVersions.insert(key)
        let currentVersion = resolution.isUpdated
            ? (resolution.version ?? AppModel.bundledThemeVersion(forName: entry.name))
            : AppModel.bundledThemeVersion(forName: entry.name)
        bundledThemeUpdatePrompt = BundledThemeUpdatePromptRequest(entry: entry,
                                                                   manifest: manifest,
                                                                   currentVersion: currentVersion,
                                                                   currentSHA256: resolution.sha256,
                                                                   currentIsUpdated: resolution.isUpdated)
        log("\(Self.themeUpdateTag) 弹出主题更新提示: \(entry.title) v\(manifest.version)")
    }

    func dismissBundledThemeUpdatePrompt(ignore: Bool) {
        guard let prompt = bundledThemeUpdatePrompt else { return }
        if ignore {
            bundledThemeUpdatePreferences.ignore(version: prompt.manifest.version,
                                                 for: prompt.entry.name)
            log("\(Self.themeUpdateTag) 已忽略 \(prompt.entry.title) 主题版本 v\(prompt.manifest.version)（更高版本发布前不再提示）")
        } else {
            log("\(Self.themeUpdateTag) 稍后处理主题更新 v\(prompt.manifest.version)")
        }
        bundledThemeUpdatePrompt = nil
    }

    // MARK: - Update download

    func triggerBundledThemeUpdate(for theme: BuiltinTheme) {
        guard case .available(let manifest) = bundledThemeUpdateState(for: theme),
              let entry = BundledThemeCatalog.entry(named: theme.rawValue) else { return }
        startBundledThemeUpdate(entry: entry, manifest: manifest)
    }

    func startBundledThemeUpdate(entry: BundledThemeCatalogEntry, manifest: BundledThemeManifest) {
        if bundledThemeUpdateState(forName: entry.name).isDownloading { return }
        let preferred = appUpdateRoute
        bundledThemeUpdateStates[entry.name] = .downloading(manifest: manifest, route: preferred, progress: nil)
        log("\(Self.themeUpdateTag) 开始下载主题更新 \(entry.title) v\(manifest.version)（\(manifest.size) B，首选线路 \(preferred.title)）")
        bundledThemeUpdateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.bundledThemeUpdateTask = nil }
            do {
                let result = try await BundledThemeUpdateDownloader.download(
                    manifest: manifest,
                    preferred: preferred,
                    session: .shared,
                    onProgress: { [weak self] progress in
                        guard let self else { return }
                        if progress.verifying {
                            self.bundledThemeUpdateStates[entry.name] = .verifying(manifest: manifest,
                                                                                   route: progress.route,
                                                                                   progress: progress)
                        } else {
                            self.bundledThemeUpdateStates[entry.name] = .downloading(manifest: manifest,
                                                                                      route: progress.route,
                                                                                      progress: progress)
                        }
                    },
                    onRouteFallback: { [weak self] route, reason in
                        self?.log("[WARN] \(Self.themeUpdateTag) 线路 \(route.title) 失败: \(reason)，尝试下一线路")
                    })
                try Task.checkCancellation()
                let record = try AppModel.bundledThemeUpdateStore.save(data: result.data,
                                                                       manifest: manifest)
                self.bundledThemeUpdatedRecords[entry.name] = record
                self.bundledThemeUpdateStates[entry.name] = .updated(manifest: manifest, record: record)
                self.log("\(Self.themeUpdateTag) 更新完成 \(entry.title) → v\(manifest.version) · \(result.data.count) B · 线路 \(result.route.title)")
                self.log("\(Self.themeUpdateTag) SHA-256 校验通过: \(manifest.sha256) · 已保存到沙盒 BundledThemeUpdates/\(entry.name).ntm（内置副本保留为回退）")
            } catch is CancellationError {
                self.bundledThemeUpdateStates[entry.name] = .failed("下载已取消")
                self.log("\(Self.themeUpdateTag) 主题更新下载已取消")
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.bundledThemeUpdateStates[entry.name] = .failed(message)
                self.log("[ERR] \(Self.themeUpdateTag) 主题更新失败: \(message)")
            }
        }
    }

    // MARK: - Demo states (DEBUG)

    #if DEBUG
    static func demoBundledThemeManifest() -> BundledThemeManifest {
        BundledThemeManifest(name: "pure_minimal",
                             title: "简约 · pure_minimal",
                             version: "20261222-684000",
                             size: 684000,
                             sha256: String(repeating: "c", count: 64),
                             crc32: "0xee4e4f7d",
                             url: BundledThemeUpdateEndpoint.assetURL(name: "pure_minimal"))
    }

    func applyDemoBundledThemeUpdate(_ mode: String) {
        let manifest = Self.demoBundledThemeManifest()
        let entry = BundledThemeCatalog.pureMinimal
        let currentVersion = AppModel.bundledThemeVersion(for: .minimal) ?? "20261221-684000"
        let currentSHA = AppModel.builtinThemesIndex["pure_minimal.ntm"]?.sha256
            ?? "b3295581a4044c3e0271011d4b422da701b6a088084e84127a8111d0191b1505"
        switch mode {
        case "theme_update_badge", "theme_update_about":
            bundledThemeUpdateStates[entry.name] = .available(manifest)
        case "theme_update_prompt":
            bundledThemeUpdateStates[entry.name] = .available(manifest)
            bundledThemeUpdatePrompt = BundledThemeUpdatePromptRequest(entry: entry,
                                                                       manifest: manifest,
                                                                       currentVersion: currentVersion,
                                                                       currentSHA256: currentSHA,
                                                                       currentIsUpdated: false)
        case "theme_update_progress":
            bundledThemeUpdateStates[entry.name] = .downloading(
                manifest: manifest,
                route: .ghProxyCom,
                progress: AppDownloadProgress(route: .ghProxyCom, received: 342_000, total: 684_000))
        case "theme_update_updated":
            let record = BundledThemeStoredRecord(manifest: manifest, updatedAt: Date())
            bundledThemeUpdatedRecords[entry.name] = record
            bundledThemeUpdateStates[entry.name] = .updated(manifest: manifest, record: record)
        default:
            break
        }
    }
    #endif
}

// MARK: - State types

enum BundledThemeUpdateState: Equatable {
    case idle
    case checking
    case upToDate(BundledThemeManifest)
    case available(BundledThemeManifest)
    case downloading(manifest: BundledThemeManifest, route: AppDownloadRoute, progress: AppDownloadProgress?)
    case verifying(manifest: BundledThemeManifest, route: AppDownloadRoute, progress: AppDownloadProgress?)
    case updated(manifest: BundledThemeManifest, record: BundledThemeStoredRecord)
    case failed(String)
    case checkFailed(String)

    var manifest: BundledThemeManifest? {
        switch self {
        case .upToDate(let manifest), .available(let manifest),
             .downloading(let manifest, _, _), .verifying(let manifest, _, _),
             .updated(let manifest, _):
            return manifest
        default:
            return nil
        }
    }

    var isChecking: Bool { self == .checking }

    var isDownloading: Bool {
        switch self {
        case .downloading, .verifying: return true
        default: return false
        }
    }

    var isVerifying: Bool {
        if case .verifying = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .idle: return "尚未检查主题更新"
        case .checking: return "正在检查主题更新…"
        case .upToDate(let manifest): return "主题已是最新 v\(manifest.version)"
        case .available(let manifest): return "发现主题更新 v\(manifest.version)"
        case .downloading(let manifest, let route, let progress):
            let percent = progress?.fraction.map { " \(Int(($0 * 100).rounded()))%" } ?? ""
            return "正在下载主题更新 v\(manifest.version)\(percent) · 线路 \(route.title)"
        case .verifying(let manifest, let route, _):
            return "正在校验主题更新 v\(manifest.version) · 线路 \(route.title)"
        case .updated(_, let record): return "主题已更新至 v\(record.version)"
        case .failed(let reason): return "主题更新失败：\(reason)"
        case .checkFailed(let reason): return "无法检查主题更新：\(reason)"
        }
    }
}

struct BundledThemeUpdatePromptRequest: Identifiable, Equatable {
    let id = UUID()
    let entry: BundledThemeCatalogEntry
    let manifest: BundledThemeManifest
    let currentVersion: String?
    let currentSHA256: String
    let currentIsUpdated: Bool
}

// MARK: - Checker

enum BundledThemeUpdateFetchOutcome {
    case success(BundledThemeManifest)
    case failure(String)
}

enum BundledThemeUpdateChecker {
    /// 按下载线路回退顺序（首选 → 其余线路）拉取单主题清单。
    static func fetchManifest(entry: BundledThemeCatalogEntry,
                              preferredRoute: AppDownloadRoute,
                              session: URLSession,
                              timeout: TimeInterval = 10) async -> BundledThemeUpdateFetchOutcome {
        var failures: [String] = []
        for candidate in BundledThemeUpdateRoutes.manifestCandidates(name: entry.name,
                                                                     preferred: preferredRoute) {
            if Task.isCancelled { return .failure("已取消") }
            var request = URLRequest(url: candidate.url,
                                     cachePolicy: .reloadIgnoringLocalCacheData,
                                     timeoutInterval: timeout)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("MiOSFlasher/\(AppModel.appBuild) (iOS)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    failures.append("\(candidate.route.title)：无响应")
                    continue
                }
                guard http.statusCode == 200 else {
                    failures.append("\(candidate.route.title)：HTTP \(http.statusCode)")
                    continue
                }
                guard let manifest = BundledThemeManifestParser.parse(data, expectedName: entry.name) else {
                    failures.append("\(candidate.route.title)：清单格式无效")
                    continue
                }
                return .success(manifest)
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                    return .failure("已取消")
                }
                failures.append("\(candidate.route.title)：\(error.localizedDescription)")
            }
        }
        return .failure(failures.isEmpty ? "全部线路均失败" : failures.joined(separator: "；"))
    }
}

// MARK: - Downloader

struct BundledThemeUpdateDownloadResult {
    let data: Data
    let route: AppDownloadRoute
    let package: NtmPackage
    let sha256: String
}

enum BundledThemeUpdateDownloadError: LocalizedError {
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .failed(let message): return message
        }
    }
}

enum BundledThemeUpdateDownloader {
    /// 按线路回退下载 .ntm；每条线路下载后强制校验大小 + SHA-256 + NTM 包结构与 CRC32，
    /// 不匹配直接拒绝该线路并尝试下一线路，全部失败则报错。
    static func download(manifest: BundledThemeManifest,
                         preferred: AppDownloadRoute,
                         session: URLSession = .shared,
                         onProgress: @escaping AppUpdateDownloader.Report = { _ in },
                         onRouteFallback: @escaping AppUpdateDownloader.FallbackReport = { _, _ in }) async throws -> BundledThemeUpdateDownloadResult {
        try Task.checkCancellation()
        guard manifest.size > 0, manifest.size <= NtmPackage.maxBytes else {
            throw BundledThemeUpdateDownloadError.failed("清单声明的主题包大小超出上限")
        }
        var failures: [String] = []
        var sawMismatch = false
        for candidate in BundledThemeUpdateRoutes.assetCandidates(manifest: manifest, preferred: preferred) {
            try Task.checkCancellation()
            do {
                let data = try await AppUpdateDownloader.fetch(candidate.url,
                                                               session: session,
                                                               route: candidate.route,
                                                               limit: manifest.size,
                                                               expectedSize: manifest.size,
                                                               onProgress: onProgress)
                try Task.checkCancellation()
                let package: NtmPackage
                do {
                    package = try BundledThemeUpdateVerifier.verify(data: data, manifest: manifest)
                } catch {
                    sawMismatch = true
                    let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    failures.append("\(candidate.route.title)：\(reason)")
                    await onRouteFallback(candidate.route, reason)
                    continue
                }
                return BundledThemeUpdateDownloadResult(data: data,
                                                        route: candidate.route,
                                                        package: package,
                                                        sha256: manifest.sha256)
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                failures.append("\(candidate.route.title)：\(reason)")
                await onRouteFallback(candidate.route, reason)
            }
        }
        throw BundledThemeUpdateDownloadError.failed("全部下载线路均失败。" + failures.joined(separator: "；")
            + (sawMismatch ? " 完整性校验未通过，已拒绝不匹配的主题包。" : ""))
    }
}
