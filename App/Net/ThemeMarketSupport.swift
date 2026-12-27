import Foundation
import UIKit
import MiOSFlasherCore

/// 主题市场（build44）：索引缓存先行 + jsDelivr/raw 竞速刷新；下载复用分享链（下载器 UA、HTML 嗅探、SHA-256 硬校验），再对市场索引的 size/CRC32；校验通过后由用户选择模拟器预…
@MainActor
extension AppModel {

    enum MarketAction {
        case preview
        case `import`
        case flash
    }

    private var marketCacheDirectory: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ThemeMarket", isDirectory: true)
    }

    private var marketIndexCacheURL: URL? {
        marketCacheDirectory?.appendingPathComponent("index.json")
    }

    private var marketFetchedAtKey: String { "themeMarket.fetchedAt" }

    /// build63：社区索引单独落盘 + ETag 条件请求，打开市场先合并双缓存秒开，CF 慢/304 时不再拖住整个列表。
    private var communityIndexCacheURL: URL? {
        marketCacheDirectory?.appendingPathComponent("community-index.json")
    }
    private var communityETagKey: String { "themeMarket.communityETag" }

    /// 打开市场（build47）：先展示缓存（秒开），每次打开都强制竞速拉取最新索引（绕缓存新鲜度判断），列表更新到最新并标记新增/新版本条目；刷新失败保留旧列表并提示离线。
    func openThemeMarket() {
        refreshRemoteConfig()
        loadMarketCacheIfNeeded()
        marketFetchedAt = UserDefaults.standard.object(forKey: marketFetchedAtKey) as? Date
        // build63：60 秒内刚拉过就直接用缓存，不重复打 CF/GitHub；手动刷新按钮仍 force。
        if let fetched = marketFetchedAt, marketIndex != nil,
           Date().timeIntervalSince(fetched) < 60 { return }
        refreshThemeMarketIndex(force: true)
    }

    /// 主题页入口预载：只读落盘缓存索引让入口显示主题数/角标，不发网络请求、不标记新上架。
    func preloadThemeMarketCache() {
        loadMarketCacheIfNeeded()
    }

    /// 打开软件自动刷新市场：先载缓存让入口即时显示主题数/角标，再后台拉最新索引，
    /// 不用等用户进主题页/打开市场；60 秒内刚拉过则跳过（refreshThemeMarketIndex 节流），
    /// 失败静默保留缓存、不弹窗打扰。回前台时同样调用，索引过期才真正发请求。
    func autoRefreshThemeMarket() {
        loadMarketCacheIfNeeded()
        if marketFetchedAt == nil {
            marketFetchedAt = UserDefaults.standard.object(forKey: marketFetchedAtKey) as? Date
        }
        refreshThemeMarketIndex()
    }

    private func loadMarketCacheIfNeeded() {
        guard marketIndex == nil else { return }
        var repo: ThemeMarketIndex?
        if let url = marketIndexCacheURL, let data = try? Data(contentsOf: url),
           case .success(let index) = ThemeMarketIndexParser.parse(data) {
            repo = index
        }
        var community: ThemeMarketIndex?
        if let url = communityIndexCacheURL, let data = try? Data(contentsOf: url),
           let base = CommunityMarketConfig.baseURL,
           case .success(let index) = ThemeMarketIndexParser.parse(
               data, source: .community,
               baseURL: base.appendingPathComponent("market")) {
            community = index
        }
        guard let merged = ThemeMarketIndexMerger.merge(
            repository: repo, community: community) else { return }
        marketIndex = merged
        log("主题市场：已加载缓存索引（\(merged.themes.count) 个主题）")
    }

    /// 竞速拉取索引（build63 增量合并）：仓库与社区并行，谁先到谁先刷新列表，不再等慢的 CF 社区索引拖住仓库列表；社区走 ETag 条件请求 + 落盘缓存，304 直接用缓存。
    func refreshThemeMarketIndex(force: Bool = false) {
        guard !marketLoading else { return }
        if !force, let fetched = marketFetchedAt, marketIndex != nil,
           Date().timeIntervalSince(fetched) < 60 { return }
        marketLoading = true
        marketError = nil
        let candidates = ThemeMarketEndpoint.indexCandidates
        let communityBases = CommunityMarketConfig.baseURLs(config: remoteConfig)
        let cachedETag = UserDefaults.standard.string(forKey: communityETagKey)
        let cachedCommunityData = communityIndexCacheURL.flatMap { try? Data(contentsOf: $0) }
        let previousIndex = marketIndex
        Task { @MainActor in
            enum Event: Sendable {
                case repo(Result<(ThemeMarketIndex, Data, URL), MarketFetchFailure>)
                case community(CommunityFetch?)
            }
            var repoIndex: ThemeMarketIndex?
            var repoFailure: String?
            var communityIndex: ThemeMarketIndex?
            var communityDone = false
            var repoDone = false
            await withTaskGroup(of: Event.self) { group in
                group.addTask { .repo(await Self.raceMarketIndex(candidates: candidates)) }
                group.addTask {
                    .community(await Self.fetchCommunityIndex(
                        bases: communityBases, etag: cachedETag,
                        cachedData: cachedCommunityData))
                }
                for await event in group {
                    switch event {
                    case .repo(.success(let (index, data, source))):
                        repoDone = true
                        repoIndex = index
                        if let dir = self.marketCacheDirectory,
                           let cacheURL = self.marketIndexCacheURL {
                            try? FileManager.default.createDirectory(
                                at: dir, withIntermediateDirectories: true)
                            try? data.write(to: cacheURL, options: .atomic)
                        }
                        self.log("主题市场仓库索引已更新（\(index.themes.count) 个 · \(source.host ?? "")）")
                    case .repo(.failure(let failure)):
                        repoDone = true
                        repoFailure = failure.message
                    case .community(let fetched):
                        communityDone = true
                        if let fetched {
                            communityIndex = fetched.index
                            if let data = fetched.data,
                               let dir = self.marketCacheDirectory,
                               let cacheURL = self.communityIndexCacheURL {
                                try? FileManager.default.createDirectory(
                                    at: dir, withIntermediateDirectories: true)
                                try? data.write(to: cacheURL, options: .atomic)
                            }
                            if let etag = fetched.etag {
                                UserDefaults.standard.set(etag, forKey: self.communityETagKey)
                            }
                        }
                    }
                    // 增量展示：任一源先到就先合并刷新（另一源未到时保留上次条目），不等慢源。
                    let previousCommunity = previousIndex.map {
                        ThemeMarketIndex(version: $0.version, updatedAt: $0.updatedAt,
                                         themes: $0.themes.filter { $0.source == .community })
                    }
                    let previousRepo = previousIndex.map {
                        ThemeMarketIndex(version: $0.version, updatedAt: $0.updatedAt,
                                         themes: $0.themes.filter { $0.source == .repository })
                    }
                    if let merged = ThemeMarketIndexMerger.merge(
                        repository: repoIndex ?? previousRepo,
                        community: communityIndex ?? previousCommunity),
                       !merged.themes.isEmpty {
                        self.marketIndex = merged
                    }
                }
            }
            self.marketLoading = false
            if repoIndex != nil || communityIndex != nil {
                if let index = self.marketIndex {
                    let diff = ThemeMarketIndexDiff.diff(old: previousIndex, new: index)
                    self.marketNewEntryIDs = diff.newIDs
                    self.marketUpdatedEntryIDs = diff.updatedIDs
                    if let notice = ThemeMarketIndexDiff.noticeText(for: diff) {
                        self.marketNotice = notice
                    }
                    let communityCount = index.themes.filter { $0.source == .community }.count
                    self.log("主题市场索引已更新（\(index.themes.count) 个主题"
                             + (communityCount > 0 ? " · 社区投稿 \(communityCount) 个" : "") + "）")
                }
                self.marketOffline = repoIndex == nil
                self.marketFetchedAt = Date()
                UserDefaults.standard.set(self.marketFetchedAt, forKey: self.marketFetchedAtKey)
                if repoIndex == nil, let repoFailure {
                    self.log("[WARN] 仓库市场刷新失败，先显示社区投稿: \(repoFailure)")
                }
            } else if self.marketIndex != nil {
                self.marketOffline = true
                self.log("[WARN] 主题市场刷新失败，继续显示缓存: \(repoFailure ?? "社区索引失败")")
            } else {
                let reason = repoFailure ?? "无可用线路"
                self.marketError = "市场索引加载失败：\(reason)\n首次使用主题市场需联网拉取主题列表，请联网后下拉重试；主题也可通过分享二维码或本机文件导入。"
                self.log("[ERR] 主题市场索引加载失败: \(reason)")
            }
            _ = (repoDone, communityDone)
        }
    }

    private struct CommunityFetch: Sendable {
        let index: ThemeMarketIndex
        let data: Data?
        let etag: String?
    }

    /// 拉取社区投稿索引（build63）：带 ETag 条件请求，304 用落盘缓存解析；未配置 Worker 或失败返回 nil（仓库列表照常）。
    private static func fetchCommunityIndex(bases: [URL], etag: String?,
                                            cachedData: Data?) async -> CommunityFetch? {
        for base in bases {
            if let fetched = await fetchCommunityIndex(base: base, etag: etag,
                                                       cachedData: cachedData) {
                return fetched
            }
        }
        return nil
    }

    private static func fetchCommunityIndex(base: URL, etag: String?,
                                            cachedData: Data?) async -> CommunityFetch? {
        var request = URLRequest(url: CommunityMarketEndpoint.indexURL(base: base))
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        for (field, value) in ThemeShareDownloadPolicy.requestHeaders() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 304, let cachedData,
           case .success(let index) = ThemeMarketIndexParser.parse(
               cachedData, source: .community,
               baseURL: base.appendingPathComponent("market")) {
            return CommunityFetch(index: index, data: nil, etag: etag)
        }
        guard http.statusCode == 200,
              case .success(let index) = ThemeMarketIndexParser.parse(
                data, source: .community,
                baseURL: base.appendingPathComponent("market")) else { return nil }
        return CommunityFetch(index: index, data: data,
                              etag: http.value(forHTTPHeaderField: "ETag"))
    }

    private struct MarketFetchFailure: Error, Sendable { let message: String }

    private static func raceMarketIndex(candidates: [URL]) async -> Result<(ThemeMarketIndex, Data, URL), MarketFetchFailure> {
        await withTaskGroup(of: Result<(ThemeMarketIndex, Data, URL), MarketFetchFailure>.self) { group in
            for url in candidates {
                group.addTask {
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 12
                    request.cachePolicy = .reloadIgnoringLocalCacheData
                    for (field, value) in ThemeShareDownloadPolicy.requestHeaders() {
                        request.setValue(value, forHTTPHeaderField: field)
                    }
                    do {
                        let (data, response) = try await URLSession.shared.data(for: request)
                        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                            return .failure(MarketFetchFailure(message: FriendlyError.httpMessage(status: http.statusCode, context: "加载主题市场")))
                        }
                        if ThemeShareContentSniff.looksLikeHTML(data: [UInt8](data),
                                                               contentType: response.mimeType) {
                            return .failure(MarketFetchFailure(message: "加载主题市场失败：服务返回了网页而不是主题列表，可能是网络拦截或服务维护中。稍后下拉重试。"))
                        }
                        switch ThemeMarketIndexParser.parse(data) {
                        case .success(let index): return .success((index, data, url))
                        case .failure(let error): return .failure(MarketFetchFailure(message: error.message))
                        }
                    } catch {
                        return .failure(MarketFetchFailure(message: FriendlyError.message(for: error, context: "加载主题市场")))
                    }
                }
            }
            var failures: [String] = []
            for await result in group {
                switch result {
                case .success(let value):
                    group.cancelAll()
                    return .success(value)
                case .failure(let reason):
                    failures.append(reason.message)
                }
            }
            return .failure(MarketFetchFailure(message: failures.isEmpty ? "无可用线路" : failures.joined(separator: "；")))
        }
    }

    /// 市场主题是否已在本机主题库（按 slug/文件名 + 体积匹配）。
    func marketEntryInstalled(_ entry: ThemeMarketEntry) -> ThemeFileEntry? {
        localThemeFiles.first { file in
            guard file.isValid, file.size == entry.size,
                  file.slugSubtitle == entry.id || file.fileName == entry.fileName
            else { return false }
            // 同体积新版不能当已导入（build61）：索引有 CRC 时必须一致。
            if !entry.crc32.isEmpty, let info = file.packageInfo {
                return info.crcLabel.lowercased() == entry.crc32.lowercased()
            }
            return true
        }
    }

    /// 下载并校验市场主题，然后按动作预览/导入/刷入。
    func downloadMarketTheme(_ entry: ThemeMarketEntry, action: MarketAction) {
        if action == .flash, let reason = oneTapBlockedReason {
            marketError = reason
            log("[ERR] 市场一键刷入已拦截: \(reason)")
            return
        }
        guard marketDownloadingID == nil else { return }
        marketDownloadingID = entry.id
        marketError = nil
        marketNotice = nil
        marketDownloadProgress = 0
        marketDownloadSpeedLabel = nil
        let candidates = entry.downloadCandidates
        log("主题市场竞速下载: \(entry.name)（\(entry.sizeLabel) · \(candidates.count) 条链并行，校验 SHA-256/CRC32）")
        Task { @MainActor in
            let downloader = MarketRacingDownloader(entry: entry, candidates: candidates) { [weak self] progress, speedLabel in
                Task { @MainActor in
                    self?.marketDownloadProgress = progress
                    self?.marketDownloadSpeedLabel = speedLabel
                }
            }
            let started = Date()
            switch await downloader.run() {
            case .success(let outcome):
                let elapsed = Date().timeIntervalSince(started)
                self.marketDownloadingID = nil
                self.marketDownloadProgress = nil
                self.marketDownloadSpeedLabel = nil
                self.log("主题市场校验通过（链 \(outcome.index + 1) · \(outcome.url.host ?? "") · \(String(format: "%.1f", elapsed))s）: \(entry.name)")
                self.completeMarketAction(entry: entry, data: outcome.data, action: action)
            case .failure(let failure):
                self.marketDownloadingID = nil
                self.marketDownloadProgress = nil
                self.marketDownloadSpeedLabel = nil
                let summary = ShareDownloadChain.failureSummary(attempts: failure.attempts)
                self.marketError = summary
                self.log("[ERR] 主题市场下载失败: \(summary)")
            }
        }
    }

    private func completeMarketAction(entry: ThemeMarketEntry, data: Data, action: MarketAction) {
        switch action {
        case .preview:
            simulatorRequest = ThemeSimulatorRequest(themeName: entry.name,
                                                     data: data,
                                                     failureMessage: nil,
                                                     autoPlayTour: true)
        case .import, .flash:
            importMarketTheme(entry: entry, data: data, thenFlash: action == .flash)
        }
    }

    /// 导入主题库（Documents，文件名去重）；thenFlash 时导入后走一键启用（含车辆体检）。
    private func importMarketTheme(entry: ThemeMarketEntry, data: Data, thenFlash: Bool) {
        if let installed = marketEntryInstalled(entry) {
            marketNotice = "「\(entry.name)」已在主题库中（\(installed.fileName)）"
            if thenFlash { enableThemeOneTap(file: installed) }
            return
        }
        let existingNames = Set(localThemeFiles.map { $0.fileName })
        Task { @MainActor in
            let outcome: Result<ThemeFileEntry, MarketFetchFailure> = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return .failure(MarketFetchFailure(message: "保存市场主题失败：找不到本机存储位置。请确认存储空间充足后重试"))
                }
                var existing = existingNames
                var name = ThemeFileNaming.uniqueImportFileName(original: entry.fileName,
                                                                existing: existing,
                                                                date: Date())
                var destURL = docs.appendingPathComponent(name)
                while fm.fileExists(atPath: destURL.path) {
                    existing.insert(name)
                    name = ThemeFileNaming.uniqueImportFileName(original: entry.fileName,
                                                                existing: existing,
                                                                date: Date())
                    destURL = docs.appendingPathComponent(name)
                }
                do {
                    try data.write(to: destURL, options: .atomic)
                    return .success(AppModel.probeThemeFile(url: destURL))
                } catch {
                    return .failure(MarketFetchFailure(message: FriendlyError.message(for: error, context: "导入市场主题")))
                }
            }.value
            switch outcome {
            case .success(let fileEntry):
                self.refreshLocalThemeFiles()
                self.refreshLocalFiles()
                self.marketNotice = "已导入「\(entry.name)」到主题库（\(fileEntry.fileName)）"
                self.log("主题市场已导入: \(fileEntry.fileName)")
                if thenFlash {
                    self.enableThemeOneTap(file: fileEntry)
                }
            case .failure(let failure):
                self.marketError = FriendlyError.message(forRaw: failure.message, context: "导入市场主题")
                self.log("[ERR] 主题市场导入失败: \(failure.message)")
            }
        }
    }
}

/// 市场预览图加载：内存 + 磁盘缓存，镜像优先、raw 兜底。
@MainActor
final class MarketPreviewImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    private static let memoryCache = NSCache<NSString, UIImage>()
    private var loadTask: Task<Void, Never>?

    func load(entry: ThemeMarketEntry) {
        let key = Self.cacheKey(for: entry) as NSString
        if let cached = Self.memoryCache.object(forKey: key) {
            image = cached
            return
        }
        loadTask?.cancel()
        loadTask = Task { @MainActor in
            if let disk = Self.diskImage(for: entry) {
                Self.memoryCache.setObject(disk, forKey: key)
                self.image = disk
                return
            }
            // build47：预览图多镜像竞速，首个成功即用（旧串行逻辑首链慢时要等满 12s 超时才换链）。
            let raced = await Self.racePreview(candidates: entry.previewCandidates)
            if Task.isCancelled { return }
            if let (data, uiImage) = raced {
                Self.memoryCache.setObject(uiImage, forKey: key)
                Self.storeDiskImage(data: data, for: entry)
                self.image = uiImage
            }
        }
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
    }

    /// 缓存键（build61）：version 是投稿者可控字符串，必须清洗防路径穿越；带 CRC/SHA 后缀，作者同版本更新预览图不吃旧缓存。
    private static func cacheKey(for entry: ThemeMarketEntry) -> String {
        let digest = entry.crc32.isEmpty
            ? String(entry.sha256.prefix(8)) : entry.crc32
        let raw = "\(entry.id)-\(entry.version)-\(digest)"
        return String(raw.unicodeScalars.map {
            CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "_"
                ? Character($0) : "_"
        })
    }

    private static func diskURL(for entry: ThemeMarketEntry) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ThemeMarket", isDirectory: true)
            .appendingPathComponent("previews", isDirectory: true)
            .appendingPathComponent("\(cacheKey(for: entry)).png")
    }

    private static func diskImage(for entry: ThemeMarketEntry) -> UIImage? {
        guard let url = diskURL(for: entry), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private static func storeDiskImage(data: Data, for entry: ThemeMarketEntry) {
        guard let url = diskURL(for: entry) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

extension MarketPreviewImageLoader {
    private static func racePreview(candidates: [URL]) async -> (Data, UIImage)? {
        await withTaskGroup(of: (Data, UIImage)?.self) { group in
            for url in candidates {
                group.addTask {
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 10
                    for (field, value) in ThemeShareDownloadPolicy.requestHeaders() {
                        request.setValue(value, forHTTPHeaderField: field)
                    }
                    guard let (data, response) = try? await URLSession.shared.data(for: request),
                          ((response as? HTTPURLResponse)?.statusCode ?? 200) == 200,
                          let uiImage = UIImage(data: data) else { return nil }
                    return (data, uiImage)
                }
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
    }
}

/// 市场主题多镜像竞速下载器（build47）：全部候选链并行下载，首个完成且通过 ThemeMarketDownloadPolicy 校验者胜出并取消其余；失败链按 MarketDownloadRacePolicy 裁决继…
struct MarketRaceFailure: Error {
    let attempts: [(url: URL, reason: String)]
}

final class MarketRacingDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct Outcome {
        let data: Data
        let url: URL
        let index: Int
    }

    private let entry: ThemeMarketEntry
    private let candidates: [URL]
    private let onProgress: @Sendable (Double, String) -> Void
    private let lock = NSLock()
    private var session: URLSession?
    private var indexByTask: [Int: Int] = [:]
    private var received: [Int: Int64] = [:]
    private var finishedValid: [Bool] = []
    private var attempts: [(url: URL, reason: String)] = []
    private var decided = false
    private var continuation: CheckedContinuation<Result<Outcome, MarketRaceFailure>, Never>?
    private var startedAt = Date()
    private var lastProgressAt = Date.distantPast

    init(entry: ThemeMarketEntry,
         candidates: [URL],
         onProgress: @escaping @Sendable (Double, String) -> Void) {
        self.entry = entry
        self.candidates = candidates
        self.onProgress = onProgress
        super.init()
    }

    func run() async -> Result<Outcome, MarketRaceFailure> {
        await withCheckedContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            startedAt = Date()
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 60
            config.httpMaximumConnectionsPerHost = 2
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            lock.lock()
            self.session = session
            lock.unlock()
            for (index, url) in candidates.enumerated() {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                for (field, value) in ThemeShareDownloadPolicy.requestHeaders() {
                    request.setValue(value, forHTTPHeaderField: field)
                }
                let task = session.downloadTask(with: request)
                lock.lock()
                indexByTask[task.taskIdentifier] = index
                lock.unlock()
                task.resume()
            }
            if candidates.isEmpty {
                finish(.failure(MarketRaceFailure(attempts: [])))
            }
        }
    }

    private func finish(_ result: Result<Outcome, MarketRaceFailure>) {
        lock.lock()
        guard !decided else { lock.unlock(); return }
        decided = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        lock.unlock()
        session?.invalidateAndCancel()
        continuation?.resume(returning: result)
    }

    /// 记录一条链的终局（完成或失败），按裁决决定胜出/等待/全失败。
    private func record(index: Int, valid: Bool, outcome: Outcome?, reason: String?) {
        lock.lock()
        if decided { lock.unlock(); return }
        finishedValid.append(valid)
        if !valid, let reason {
            attempts.append((url: candidates[index], reason: reason))
        }
        let verdict = MarketDownloadRacePolicy.verdict(finishedValid: finishedValid,
                                                       totalCandidates: candidates.count)
        let attemptsCopy = attempts
        lock.unlock()
        switch verdict {
        case .winner:
            if let outcome { finish(.success(outcome)) }
        case .allFailed:
            finish(.failure(MarketRaceFailure(attempts: attemptsCopy)))
        case .keepWaiting:
            break
        }
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        lock.lock()
        guard let index = indexByTask[downloadTask.taskIdentifier] else { lock.unlock(); return }
        received[index] = totalBytesWritten
        let now = Date()
        let shouldReport = now.timeIntervalSince(lastProgressAt) >= 0.1
        if shouldReport { lastProgressAt = now }
        let receivedCopy = Array(received.values)
        lock.unlock()
        guard shouldReport else { return }
        let progress = MarketDownloadRacePolicy.progress(receivedBytes: receivedCopy,
                                                         expectedBytes: Int64(entry.size))
        let elapsed = max(0.05, now.timeIntervalSince(startedAt))
        let speed = Double(receivedCopy.max() ?? 0) / elapsed
        onProgress(progress, MarketDownloadRacePolicy.speedLabel(bytesPerSecond: speed))
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        lock.lock()
        let index = indexByTask[downloadTask.taskIdentifier]
        lock.unlock()
        guard let index else { return }
        let url = candidates[index]
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 0 else {
            record(index: index, valid: false, outcome: nil, reason: FriendlyError.httpMessage(status: status, context: "下载市场主题"))
            return
        }
        guard let data = try? Data(contentsOf: location) else {
            record(index: index, valid: false, outcome: nil, reason: "下载文件读取失败")
            return
        }
        if data.count > ThemeShareDownloadPolicy.maxBytes {
            record(index: index, valid: false, outcome: nil,
                   reason: ThemeShareDownloadError.tooLarge(data.count).message)
            return
        }
        let contentType = (downloadTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
        switch ThemeMarketDownloadPolicy.evaluate(entry: entry,
                                                  sourceURL: url,
                                                  data: [UInt8](data),
                                                  contentType: contentType) {
        case .success:
            record(index: index, valid: true, outcome: Outcome(data: data, url: url, index: index), reason: nil)
        case .failure(let failure):
            record(index: index, valid: false, outcome: nil, reason: failure.message)
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard let error else { return }
        lock.lock()
        let index = indexByTask[task.taskIdentifier]
        let alreadyDecided = decided
        lock.unlock()
        guard let index, !alreadyDecided else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        record(index: index, valid: false, outcome: nil,
               reason: FriendlyError.message(for: error, context: "下载市场主题"))
    }
}
