import Foundation
import MiOSFlasherCore

/// 应用内更新检查与下载（build31，参照 NinebotDebug 的 RemoteConfigurationService / AssetDownload）。
///
/// 检查顺序：GitHub Releases API 直连 → API 经可代理线路（gh-proxy.com / cdn.gh-proxy.org）
/// → `releases/latest` 重定向解析 tag（避开 API 限流，按命名约定构造资产地址）。
/// 下载顺序：用户在设置中选择的线路优先，其余线路按定义顺序兜底，全部失败才报错。
/// 下载完成后校验 SHA-256（发布带 digest 时必须一致；否则记录并展示实际哈希），
/// 保存到 Documents/Updates，绝不自动安装（iOS 不允许）。
@MainActor
extension AppModel {
    nonisolated static let appUpdateTag = "[更新]"

    // MARK: - Preferences

    func loadAppUpdatePreferences() {
        appUpdateAutoCheck = appUpdateStore.autoCheckEnabled
        appUpdateRoute = appUpdateStore.preferredRoute
        appUpdateLastCheckAt = appUpdateStore.lastCheckAt
        remoteAnnouncement = appUpdateStore.cachedInfo()?.announcement
    }

    func setAppUpdateAutoCheck(_ enabled: Bool) {
        appUpdateStore.autoCheckEnabled = enabled
        appUpdateAutoCheck = enabled
        log("\(Self.appUpdateTag) 自动检查更新: \(enabled ? "开启" : "关闭")")
    }

    func setAppUpdateRoute(_ route: AppDownloadRoute) {
        appUpdateStore.preferredRoute = route
        appUpdateRoute = route
        log("\(Self.appUpdateTag) 下载线路: \(route.title)")
    }

    // MARK: - Check

    /// 启动时自动检查：每次启动都检查（已移除 24 小时节流），
    /// 仅受「自动检查更新」开关控制；手动检查不受限制。
    func autoCheckAppUpdateIfNeeded() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MIOS_UI_DEMO"] == "1" { return }
        #endif
        guard appUpdateState != .checking else { return }
        // 强制更新检查不受「自动检查更新」开关控制：关掉自动检查也不能绕过最低版本。
        // 开关关闭时只弹强制更新，普通更新提示保持静默。
        log("\(Self.appUpdateTag) 启动自动检查更新（每次启动，含强制更新检查）")
        Task { await checkForAppUpdate(manual: false) }
    }

    func checkForAppUpdate(manual: Bool) async {
        guard appUpdateState != .checking else { return }
        appUpdateState = .checking
        log("\(Self.appUpdateTag) 正在检查更新（当前 v\(AppModel.appVersion) · build \(AppModel.appBuild)）")
        let outcome = await AppUpdateChecker.fetchLatest(session: URLSession.shared,
                                                        preferredRoute: appUpdateRoute)
        switch outcome {
        case .success(let info):
            // 记录上次成功检查时间（用于界面展示）；每次启动仍会重新检查。
            appUpdateStore.markChecked()
            appUpdateLastCheckAt = appUpdateStore.lastCheckAt
            appUpdateStore.saveCache(info)
            if let announcement = info.announcement {
                remoteAnnouncement = announcement
            }
            var policy = appUpdateStore.promptPolicy(for: info, currentBuild: AppModel.appBuild, currentVersion: AppModel.appVersion)
            if !manual, policy == .optional, !appUpdateStore.autoCheckEnabled {
                policy = .none
            }
            switch policy {
            case .forced: appUpdateState = .available(info, forced: true)
            case .optional: appUpdateState = .available(info, forced: false)
            case .none:
                if info.updateAvailable(currentBuild: AppModel.appBuild, currentVersion: AppModel.appVersion) {
                    appUpdateState = .available(info, forced: false)
                    log("\(Self.appUpdateTag) 发现新版本 \(info.displayVersion)，该 build 已被忽略")
                } else {
                    appUpdateState = .upToDate(info)
                }
            }
            let digestNote: String
            switch info.digestSource {
            case .manifest: digestNote = " · update.json 清单提供 SHA-256（强制校验）"
            case .api: digestNote = " · GitHub API 提供 SHA-256 digest"
            case .none: digestNote = " · 未提供摘要，下载后需二次确认"
            }
            log("\(Self.appUpdateTag) 最新版本 \(info.displayVersion)（tag \(info.tag)）· 当前 build \(AppModel.appBuild)" + digestNote)
            presentAppUpdatePromptIfNeeded(info: info, policy: policy, force: manual, automatic: !manual)
        case .failure(let message):
            if let cached = appUpdateStore.cachedInfo() {
                let forced = cached.isForceUpdate(currentBuild: AppModel.appBuild, currentVersion: AppModel.appVersion)
                appUpdateState = .cached(cached, forced: forced)
                log("[WARN] \(Self.appUpdateTag) 检查失败（\(message)），使用缓存版本 \(cached.displayVersion)")
                // 缓存命中强制更新时离线也要弹（不可关闭），不走自动失败静默。
                if forced || LaunchUpdatePolicy.shouldSurfaceFailure(manual: manual) {
                    presentAppUpdatePromptIfNeeded(info: cached,
                                                   policy: appUpdateStore.promptPolicy(for: cached, currentBuild: AppModel.appBuild, currentVersion: AppModel.appVersion),
                                                   force: manual || forced)
                } else {
                    log("\(Self.appUpdateTag) 自动检查失败已静默处理（不弹窗）")
                }
            } else {
                appUpdateState = .failed(message)
                log("[WARN] \(Self.appUpdateTag) 检查失败: \(message)")
            }
        }
    }

    private func presentAppUpdatePromptIfNeeded(info: AppUpdateInfo,
                                                policy: AppUpdatePromptPolicy,
                                                force: Bool = false,
                                                automatic: Bool = false) {
        guard policy != .none else { return }
        guard force || policy == .forced || !appUpdatePromptedBuilds.contains(info.tag) else { return }
        appUpdatePromptedBuilds.insert(info.tag)
        resetInactiveAppUpdateDownload()
        appUpdatePrompt = AppUpdatePromptRequest(info: info, forced: policy == .forced, automatic: automatic)
        log("\(Self.appUpdateTag) 弹出更新提示: \(info.displayVersion)" + (policy == .forced ? "（强制更新，最低版本 \(info.minimumVersionDisplay)）" : ""))
    }

    /// 从「日志 → 应用更新」卡片或手动检查打开更新提示/下载面板。
    func presentAppUpdateFromSettings(info: AppUpdateInfo) {
        let forced = appUpdateStore.promptPolicy(for: info, currentBuild: AppModel.appBuild, currentVersion: AppModel.appVersion) == .forced
            || info.isForceUpdate(currentBuild: AppModel.appBuild, currentVersion: AppModel.appVersion)
        resetInactiveAppUpdateDownload()
        appUpdatePrompt = AppUpdatePromptRequest(info: info, forced: forced)
    }

    private func resetInactiveAppUpdateDownload() {
        discardUnverifiedFileIfNeeded()
        if !appUpdateDownload.isActive { appUpdateDownload = .idle }
    }

    /// 关闭/离开未确认的「无法校验完整性」状态时移除未校验文件，避免静默留存。
    private func discardUnverifiedFileIfNeeded() {
        if case .unverified(let fileURL, _, _) = appUpdateDownload {
            try? FileManager.default.removeItem(at: fileURL)
            log("[WARN] \(Self.appUpdateTag) 关闭未确认的未校验安装包，已删除: \(fileURL.lastPathComponent)")
        }
    }

    // MARK: - Prompt actions

    func dismissAppUpdatePrompt(ignore: Bool) {
        guard let prompt = appUpdatePrompt else { return }
        // 强制更新弹窗不可关闭：只能下载更新或打开 Release 页，更新后自然消失。
        guard !prompt.forced else {
            log("\(Self.appUpdateTag) 强制更新弹窗不可关闭（最低版本 \(prompt.info.minimumVersionDisplay)）")
            return
        }
        if ignore, !prompt.forced {
            appUpdateStore.ignore(build: prompt.info.versionCode)
            log("\(Self.appUpdateTag) 已忽略 build \(prompt.info.versionCode)（更高 build 发布前不再提示）")
        } else {
            log("\(Self.appUpdateTag) 稍后处理更新 \(prompt.info.displayVersion)" + (prompt.forced ? "（强制更新将在下次启动再次提示）" : ""))
        }
        appUpdatePrompt = nil
        resetInactiveAppUpdateDownload()
    }

    func openAppUpdateDownloadView() {
        switch appUpdateDownload {
        case .idle, .failed, .cancelled:
            appUpdateDownload = .ready
        default:
            break
        }
    }

    func clearAppUpdateDownload() {
        discardUnverifiedFileIfNeeded()
        appUpdateDownload = .idle
    }

    // MARK: - Download

    func startAppUpdateDownload(info: AppUpdateInfo) {
        guard appUpdateDownloadTask == nil else { return }
        if case .ready = appUpdateDownload {} else {
            appUpdateDownload = .ready
        }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            appUpdateDownload = .failed("无法定位 Documents 目录")
            log("[ERR] \(Self.appUpdateTag) 无法定位 Documents 目录")
            return
        }
        let preferred = appUpdateRoute
        appUpdateDownload = .downloading(route: preferred, progress: nil)
        log("\(Self.appUpdateTag) 开始下载 \(info.assetName)（首选线路 \(preferred.title)，失败将依次回退）")
        appUpdateDownloadTask = Task { @MainActor [weak self] in
            defer { self?.appUpdateDownloadTask = nil }
            do {
                let result = try await AppUpdateDownloader.download(
                    info: info,
                    preferred: preferred,
                    documents: documents,
                    session: .shared,
                    onProgress: { [weak self] progress in
                        guard let self else { return }
                        if progress.verifying {
                            self.appUpdateDownload = .verifying(route: progress.route, progress: progress)
                        } else {
                            self.appUpdateDownload = .downloading(route: progress.route, progress: progress)
                        }
                    },
                    onRouteFallback: { [weak self] route, reason in
                        self?.log("[WARN] \(Self.appUpdateTag) 线路 \(route.title) 失败: \(reason)，尝试下一线路")
                    })
                try Task.checkCancellation()
                if result.requiresIntegrityConfirmation {
                    appUpdateDownload = .unverified(fileURL: result.fileURL,
                                                    sha256: result.sha256,
                                                    route: result.route)
                    log("[WARN] \(Self.appUpdateTag) 无法校验完整性：清单与 API 均无 SHA-256 摘要，已记录实际哈希 \(result.sha256)，等待用户二次确认是否保留。")
                } else {
                    appUpdateDownload = .finished(fileURL: result.fileURL,
                                                  sha256: result.sha256,
                                                  verified: result.verified,
                                                  route: result.route)
                    log("\(Self.appUpdateTag) 下载完成 · \(info.assetName) · \(result.byteCount) 字节 · 线路 \(result.route.title)")
                    if result.verified {
                        log("\(Self.appUpdateTag) SHA-256 校验通过: \(result.sha256)")
                    } else {
                        log("\(Self.appUpdateTag) 发布未提供 digest，已记录 SHA-256（未比对）: \(result.sha256)")
                    }
                }
                log("\(Self.appUpdateTag) 已保存到 Documents/Updates/\(result.fileURL.lastPathComponent) · IPA 未签名，需自行签名安装")
            } catch is CancellationError {
                appUpdateDownload = .cancelled
                log("\(Self.appUpdateTag) 下载已取消")
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                appUpdateDownload = .failed(message)
                log("[ERR] \(Self.appUpdateTag) 下载失败: \(message)")
            }
        }
    }

    func cancelAppUpdateDownload() {
        appUpdateDownloadTask?.cancel()
    }

    /// 无摘要下载的二次确认：用户明确选择保留文件。
    func confirmUnverifiedAppUpdate() {
        guard case .unverified(let fileURL, let sha256, let route) = appUpdateDownload else { return }
        appUpdateDownload = .finished(fileURL: fileURL, sha256: sha256, verified: false, route: route)
        log("\(Self.appUpdateTag) 用户确认保留未校验完整性的安装包: \(sha256)")
    }

    /// 无摘要下载的二次确认：用户选择删除未校验文件。
    func discardUnverifiedAppUpdate() {
        guard case .unverified(let fileURL, _, _) = appUpdateDownload else { return }
        try? FileManager.default.removeItem(at: fileURL)
        appUpdateDownload = .failed("无法校验完整性：已删除未校验的安装包，请切换线路重试。")
        log("[WARN] \(Self.appUpdateTag) 用户选择删除未校验完整性的安装包")
    }

    // MARK: - Demo states (DEBUG)

    #if DEBUG
    static func demoUpdateInfo(forced: Bool) -> AppUpdateInfo {
        let version = AppModel.appVersion
        let build = AppModel.appBuild + 1
        let tag = ParsedReleaseTag(versionName: version, build: build)
        let notes = """
        ## MiOSFlasher \(version) (build \(build))

        - 新增应用内更新检查：启动时自动检查 GitHub Releases，支持代理线路回退
        - 下载完成后校验 SHA-256 并保存到 Documents/Updates
        - 修复仪表体检黄色项重复确认的问题
        - 模拟器 A/B 对比支持手势同步
        - 优化深色模式下的日志可读性
        - 同步上游主题包与固件校验清单
        \(forced ? "\nmin-build: \(build)" : "")
        """
        return AppUpdateInfo(
            versionName: version,
            versionCode: build,
            tag: tag.canonicalTag,
            releaseNotes: notes,
            assetName: tag.assetName,
            downloadURL: tag.downloadURL,
            assetSize: 10_942_485,
            digest: "sha256:bd9f49a01ab48717535ac3428b330fdece9d5d04596ba7f560617ca1eee21d92",
            releasePageURL: tag.releasePageURL)
    }

    func applyDemoAppUpdate(_ mode: String) {
        let optionalInfo = Self.demoUpdateInfo(forced: false)
        let forcedInfo = Self.demoUpdateInfo(forced: true)
        switch mode {
        case "update_available":
            appUpdateState = .available(optionalInfo, forced: false)
            appUpdatePrompt = AppUpdatePromptRequest(info: optionalInfo, forced: false)
        case "launch_update_prompt":
            // 启动自动检查命中新版本的演示状态（与 update_available 相同，但标注「启动自动检查」）。
            appUpdateState = .available(optionalInfo, forced: false)
            appUpdatePrompt = AppUpdatePromptRequest(info: optionalInfo, forced: false, automatic: true)
        case "update_force":
            appUpdateState = .available(forcedInfo, forced: true)
            appUpdatePrompt = AppUpdatePromptRequest(info: forcedInfo, forced: true)
        case "update_route":
            appUpdateState = .available(optionalInfo, forced: false)
            appUpdatePrompt = AppUpdatePromptRequest(info: optionalInfo, forced: false)
            appUpdateDownload = .ready
        case "update_downloading":
            appUpdateState = .available(optionalInfo, forced: false)
            appUpdatePrompt = AppUpdatePromptRequest(info: optionalInfo, forced: false)
            let progress = AppDownloadProgress(route: .ghProxyCom, received: 4_618_240, total: 10_942_485)
            appUpdateDownload = .downloading(route: .ghProxyCom, progress: progress)
        case "update_up_to_date":
            let current = AppUpdateInfo(tag: ParsedReleaseTag(versionName: AppModel.appVersion, build: AppModel.appBuild))
            appUpdateState = .upToDate(current)
        case "update_about", "update_settings":
            appUpdateState = .available(optionalInfo, forced: false)
            appUpdateLastCheckAt = Date()
        default:
            break
        }
    }
    #endif
}

// MARK: - Prompts & state types

struct AppUpdatePromptRequest: Identifiable, Equatable {
    let id = UUID()
    let info: AppUpdateInfo
    let forced: Bool
    /// 启动自动检查触发（界面标注「启动自动检查」）。
    var automatic: Bool = false

    init(info: AppUpdateInfo, forced: Bool, automatic: Bool = false) {
        self.info = info
        self.forced = forced
        self.automatic = automatic
    }
}

enum AppUpdateState: Equatable {
    case idle
    case checking
    case upToDate(AppUpdateInfo)
    case available(AppUpdateInfo, forced: Bool)
    case cached(AppUpdateInfo, forced: Bool)
    case failed(String)

    var info: AppUpdateInfo? {
        switch self {
        case .upToDate(let info), .available(let info, _), .cached(let info, _): return info
        default: return nil
        }
    }

    var isChecking: Bool { self == .checking }

    var message: String {
        switch self {
        case .idle: return "尚未检查更新"
        case .checking: return "正在检查更新…"
        case .upToDate(let info): return "当前版本已是最新（最新 build \(info.versionCode)）"
        case .available(let info, let forced):
            return "发现新版本 \(info.displayVersion)" + (forced ? " · 强制更新" : "")
        case .cached(let info, _): return "检查失败（使用缓存）· 上次查询到 \(info.displayVersion)"
        case .failed(let reason): return "无法获取更新信息：\(reason)"
        }
    }
}

enum AppUpdateDownloadState: Equatable {
    case idle
    case ready
    case downloading(route: AppDownloadRoute, progress: AppDownloadProgress?)
    case verifying(route: AppDownloadRoute, progress: AppDownloadProgress?)
    /// 清单与 API 均无摘要：已下载但必须经用户二次确认才保留。
    case unverified(fileURL: URL, sha256: String, route: AppDownloadRoute)
    case finished(fileURL: URL, sha256: String, verified: Bool, route: AppDownloadRoute)
    case failed(String)
    case cancelled

    var isActive: Bool {
        switch self {
        case .downloading, .verifying: return true
        default: return false
        }
    }

    var isOpen: Bool {
        if case .idle = self { return false }
        return true
    }
}

// MARK: - Checker

enum AppUpdateChecker {
    /// 检查顺序：
    /// 1. 解析最新 release tag：GitHub API 直连 → 代理 API → releases/latest 重定向；
    /// 2. 优先通过下载线路（与 IPA 相同回退顺序）拉取 `<tag>/update.json` 清单，
    ///    清单有效且匹配 tag 时优先于 API（提供两个 IPA 的 SHA-256）；
    /// 3. 清单缺失/解析失败/不匹配 → 回退 GitHub API 结果（digest 可缺省）。
    static func fetchLatest(session: URLSession,
                            preferredRoute: AppDownloadRoute = .default,
                            timeout: TimeInterval = 10) async -> AppUpdateFetchOutcome {
        var failures: [String] = []
        var apiInfo: AppUpdateInfo?
        var apiCandidates: [(label: String, url: URL)] = [("GitHub API", AppUpdateEndpoint.apiURL)]
        for route in AppDownloadRoute.apiProxyRoutes {
            if let url = route.apiURL(for: AppUpdateEndpoint.apiURL) {
                apiCandidates.append(("\(route.title) API", url))
            }
        }
        for candidate in apiCandidates {
            if Task.isCancelled { return .failure("已取消") }
            do {
                apiInfo = try await fetchAPI(url: candidate.url, session: session, timeout: timeout)
                break
            } catch {
                failures.append("\(candidate.label)：\(describe(error))")
            }
        }

        var parsedTag = apiInfo.flatMap { AppUpdateReleaseParser.parseTag($0.tag) }
        var redirectInfo: AppUpdateInfo?
        if parsedTag == nil {
            for route in AppDownloadRoute.fallbackOrder(preferred: preferredRoute) {
                if Task.isCancelled { return .failure("已取消") }
                do {
                    let info = try await fetchRedirect(route: route, session: session, timeout: timeout)
                    redirectInfo = info
                    parsedTag = AppUpdateReleaseParser.parseTag(info.tag)
                    if parsedTag != nil { break }
                } catch {
                    failures.append("releases/latest（\(route.title)）：\(describe(error))")
                }
            }
        }
        guard let tag = parsedTag else {
            return .failure(failures.joined(separator: "；"))
        }

        if let manifest = await fetchManifest(tag: tag,
                                              preferred: preferredRoute,
                                              session: session,
                                              timeout: timeout) {
            let info = AppUpdateReleaseParser.resolveUpdateInfo(tag: tag,
                                                                manifest: manifest,
                                                                apiInfo: apiInfo ?? redirectInfo)
            return .success(info)
        }
        let fallback = AppUpdateReleaseParser.resolveUpdateInfo(tag: tag,
                                                                manifest: nil,
                                                                apiInfo: apiInfo ?? redirectInfo)
        return .success(fallback)
    }

    private static func fetchManifest(tag: ParsedReleaseTag,
                                      preferred: AppDownloadRoute,
                                      session: URLSession,
                                      timeout: TimeInterval) async -> AppUpdateManifest? {
        let original = AppUpdateEndpoint.manifestURL(tag: tag.canonicalTag)
        for route in AppDownloadRoute.fallbackOrder(preferred: preferred) {
            if Task.isCancelled { return nil }
            let url = route.url(for: original)
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("MiOSFlasher/\(AppModel.appBuild) (iOS)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                if let manifest = AppUpdateReleaseParser.parseManifestJSON(data),
                   manifest.updateInfo(for: tag) != nil {
                    return manifest
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private static func fetchAPI(url: URL, session: URLSession, timeout: TimeInterval) async throws -> AppUpdateInfo {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("MiOSFlasher/\(AppModel.appBuild) (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppUpdateCheckError("无响应") }
        guard http.statusCode == 200 else { throw AppUpdateCheckError("HTTP \(http.statusCode)") }
        guard let info = AppUpdateReleaseParser.parseReleaseJSON(data) else {
            throw AppUpdateCheckError("发布数据无法解析")
        }
        return info
    }

    private static func fetchRedirect(route: AppDownloadRoute,
                                      session: URLSession,
                                      timeout: TimeInterval) async throws -> AppUpdateInfo {
        let target = route.url(for: AppUpdateEndpoint.latestRedirectURL)
        var request = URLRequest(url: target,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("MiOSFlasher/\(AppModel.appBuild) (iOS)", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppUpdateCheckError("无响应") }
        guard http.statusCode == 200 else { throw AppUpdateCheckError("HTTP \(http.statusCode)") }
        guard let finalURL = http.url, let info = AppUpdateReleaseParser.info(forTagRedirect: finalURL) else {
            throw AppUpdateCheckError("无法从最终地址解析 tag")
        }
        return info
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? AppUpdateCheckError { return error.message }
        return error.localizedDescription
    }
}

enum AppUpdateFetchOutcome {
    case success(AppUpdateInfo)
    case failure(String)
}

struct AppUpdateCheckError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

// MARK: - Downloader

struct AppUpdateDownloadResult: Equatable {
    let fileURL: URL
    let sha256: String
    let verified: Bool
    /// 无摘要时需请求用户二次确认（「无法校验完整性」）。
    let requiresIntegrityConfirmation: Bool
    let route: AppDownloadRoute
    let byteCount: Int
}

enum AppUpdateDownloadError: LocalizedError {
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .failed(let message): return message
        }
    }
}

enum AppUpdateDownloader {
    typealias Report = @MainActor (AppDownloadProgress) -> Void
    typealias FallbackReport = @MainActor (AppDownloadRoute, String) -> Void

    /// 按线路顺序尝试下载，SHA-256 校验通过（或发布未提供 digest）后保存到 Documents/Updates。
    static func download(info: AppUpdateInfo,
                         preferred: AppDownloadRoute,
                         documents: URL,
                         session: URLSession = .shared,
                         onProgress: @escaping Report = { _ in },
                         onRouteFallback: @escaping FallbackReport = { _, _ in }) async throws -> AppUpdateDownloadResult {
        try Task.checkCancellation()
        guard let destination = AppUpdateFiles.destination(for: info.assetName, documents: documents) else {
            throw AppUpdateDownloadError.failed("发布资产文件名无效，已拒绝保存")
        }
        let limit = info.assetSize ?? AppUpdateEndpoint.ipaMaxBytes
        guard limit > 0, limit <= AppUpdateEndpoint.ipaMaxBytes else {
            throw AppUpdateDownloadError.failed("发布资产大小超出上限")
        }
        var failures: [String] = []
        var sawMismatch = false
        for route in AppDownloadRoute.fallbackOrder(preferred: preferred) {
            try Task.checkCancellation()
            let url = route.url(for: info.downloadURL)
            do {
                let data = try await fetch(url, session: session, route: route, limit: limit,
                                           expectedSize: info.assetSize, onProgress: onProgress)
                try Task.checkCancellation()
                switch AppUpdateDigest.check(data, info: info) {
                case .mismatch(let expected, let actual):
                    sawMismatch = true
                    let reason = "SHA-256 与发布摘要不符，已拒绝保存（期望 \(expected.prefix(12))…，实际 \(actual.prefix(12))…）"
                    failures.append("\(route.title)：\(reason)")
                    await onRouteFallback(route, reason)
                    continue
                case .manifestDigestMissing(let actual):
                    sawMismatch = true
                    let reason = "update.json 清单缺少合法 SHA-256，已拒绝保存（实际 \(actual.prefix(12))…）"
                    failures.append("\(route.title)：\(reason)")
                    await onRouteFallback(route, reason)
                    continue
                case .matched(let sha256):
                    try Task.checkCancellation()
                    let saved = try save(data, to: destination, documents: documents)
                    return AppUpdateDownloadResult(fileURL: saved, sha256: sha256, verified: true,
                                                   requiresIntegrityConfirmation: false,
                                                   route: route, byteCount: data.count)
                case .unverified(let sha256, let requiresConfirmation):
                    try Task.checkCancellation()
                    let saved = try save(data, to: destination, documents: documents)
                    return AppUpdateDownloadResult(fileURL: saved, sha256: sha256, verified: false,
                                                   requiresIntegrityConfirmation: requiresConfirmation,
                                                   route: route, byteCount: data.count)
                }
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                failures.append("\(route.title)：\(reason)")
                await onRouteFallback(route, reason)
            }
        }
        throw AppUpdateDownloadError.failed("全部下载线路均失败。" + failures.joined(separator: "；")
            + (sawMismatch ? " 完整性校验未通过，请切换另一条下载线路重试。" : ""))
    }

    /// 分块下载单个线路（大小上限 + 进度节流 + 取消）。
    static func fetch(_ url: URL,
                      session: URLSession,
                      route: AppDownloadRoute,
                      limit: Int,
                      expectedSize: Int?,
                      onProgress: @escaping Report) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("MiOSFlasher/\(AppModel.appBuild) (iOS)", forHTTPHeaderField: "User-Agent")
        let (chunks, output) = AsyncThrowingStream<Data, Error>.makeStream()
        let task = session.dataTask(with: request)
        let delegate = AppUpdateDownloadChunks(output, limit: limit)
        task.delegate = delegate
        defer { task.cancel(); output.finish() }
        await onProgress(AppDownloadProgress(route: route, received: 0, total: expectedSize))
        try Task.checkCancellation()
        task.resume()
        var data = Data()
        var nextUpdate = Date()
        return try await withTaskCancellationHandler {
            for try await chunk in chunks {
                try Task.checkCancellation()
                guard (task.response as? HTTPURLResponse)?.statusCode == 200 else {
                    let code = (task.response as? HTTPURLResponse)?.statusCode.description ?? "未知"
                    throw AppUpdateDownloadError.failed("下载服务器返回 HTTP \(code)")
                }
                guard chunk.count <= limit - data.count else {
                    throw AppUpdateDownloadError.failed("下载文件超出预期大小")
                }
                data.append(chunk)
                if Date() >= nextUpdate {
                    let length = task.response?.expectedContentLength ?? -1
                    let total = expectedSize ?? (length > 0 && length <= Int64(limit) ? Int(length) : nil)
                    await onProgress(AppDownloadProgress(route: route, received: data.count, total: total))
                    nextUpdate = Date().addingTimeInterval(0.15)
                }
            }
            try Task.checkCancellation()
            guard let http = task.response as? HTTPURLResponse else {
                throw AppUpdateDownloadError.failed("下载服务器无响应")
            }
            guard http.statusCode == 200 else {
                throw AppUpdateDownloadError.failed("下载服务器返回 HTTP \(http.statusCode)")
            }
            guard !data.isEmpty else { throw AppUpdateDownloadError.failed("下载内容为空") }
            if let expectedSize, data.count != expectedSize {
                throw AppUpdateDownloadError.failed("下载文件大小不符（\(data.count) / \(expectedSize) 字节）")
            }
            await onProgress(AppDownloadProgress(route: route, received: data.count, total: data.count, verifying: true))
            try Task.checkCancellation()
            return data
        } onCancel: {
            task.cancel()
        }
    }

    private static func save(_ data: Data, to destination: URL, documents: URL) throws -> URL {
        let fm = FileManager.default
        let directory = AppUpdateFiles.directory(documents: documents)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            AppUpdateFiles.prune(directory: directory, fileManager: fm)
            return destination
        } catch {
            throw AppUpdateDownloadError.failed("下载已校验，但写入 Documents/Updates 失败：\(error.localizedDescription)")
        }
    }
}

/// 仅挂在本次下载任务上的代理：超限即取消；保持分块顺序交付，失败线路不会污染下一条线路的进度。
private final class AppUpdateDownloadChunks: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let output: AsyncThrowingStream<Data, Error>.Continuation
    let limit: Int

    init(_ output: AsyncThrowingStream<Data, Error>.Continuation, limit: Int) {
        self.output = output
        self.limit = limit
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask.countOfBytesReceived <= Int64(limit) else {
            output.finish(throwing: AppUpdateDownloadError.failed("下载文件超出预期大小"))
            dataTask.cancel()
            return
        }
        output.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        output.finish(throwing: error)
    }
}
