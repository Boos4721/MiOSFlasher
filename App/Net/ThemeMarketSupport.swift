import Foundation
import UIKit
import MiOSFlasherCore

/// 主题市场（build44）：索引缓存先行 + jsDelivr/raw 竞速刷新；
/// 下载复用分享链（下载器 UA、HTML 嗅探、SHA-256 硬校验），再对
/// 市场索引的 size/CRC32；校验通过后由用户选择模拟器预览、导入
/// 主题库或一键刷入（走既有车辆体检门）。永不自动刷写。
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

    /// 打开市场：先展示缓存（秒开），过期或无缓存时竞速刷新。
    func openThemeMarket() {
        loadMarketCacheIfNeeded()
        let fetchedAt = UserDefaults.standard.object(forKey: marketFetchedAtKey) as? Date
        marketFetchedAt = fetchedAt
        if ThemeMarketCachePolicy.shouldRefresh(fetchedAt: fetchedAt, now: Date(), force: false) {
            refreshThemeMarketIndex()
        }
    }

    private func loadMarketCacheIfNeeded() {
        guard marketIndex == nil, let url = marketIndexCacheURL,
              let data = try? Data(contentsOf: url),
              case .success(let index) = ThemeMarketIndexParser.parse(data) else { return }
        marketIndex = index
        log("主题市场：已加载缓存索引（\(index.themes.count) 个主题）")
    }

    /// 竞速拉取索引：jsDelivr 镜像与 GitHub raw 并行，任一解析成功即用并取消其余；
    /// 全部失败时保留缓存并标注离线，无缓存才报错。
    func refreshThemeMarketIndex(force: Bool = false) {
        guard !marketLoading else { return }
        marketLoading = true
        marketError = nil
        let candidates = ThemeMarketEndpoint.indexCandidates
        Task { @MainActor in
            let outcome = await Self.raceMarketIndex(candidates: candidates)
            self.marketLoading = false
            switch outcome {
            case .success(let (index, data, source)):
                self.marketIndex = index
                self.marketOffline = false
                self.marketFetchedAt = Date()
                UserDefaults.standard.set(self.marketFetchedAt, forKey: self.marketFetchedAtKey)
                if let dir = self.marketCacheDirectory, let cacheURL = self.marketIndexCacheURL {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? data.write(to: cacheURL, options: .atomic)
                }
                self.log("主题市场索引已更新（\(index.themes.count) 个主题 · \(source.host ?? "")）")
            case .failure(let failure):
                let reason = failure.message
                if self.marketIndex != nil {
                    self.marketOffline = true
                    self.log("[WARN] 主题市场刷新失败，继续显示缓存: \(reason)")
                } else {
                    self.marketError = "市场索引加载失败：\(reason)\n首次使用主题市场需联网拉取主题列表，请联网后下拉重试；主题也可通过分享二维码或本机文件导入。"
                    self.log("[ERR] 主题市场索引加载失败: \(reason)")
                }
            }
        }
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
                            return .failure(MarketFetchFailure(message: "HTTP \(http.statusCode)"))
                        }
                        if ThemeShareContentSniff.looksLikeHTML(data: [UInt8](data),
                                                               contentType: response.mimeType) {
                            return .failure(MarketFetchFailure(message: "返回网页而非索引"))
                        }
                        switch ThemeMarketIndexParser.parse(data) {
                        case .success(let index): return .success((index, data, url))
                        case .failure(let error): return .failure(MarketFetchFailure(message: error.message))
                        }
                    } catch {
                        return .failure(MarketFetchFailure(message: error.localizedDescription))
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
            file.isValid && file.size == entry.size
                && (file.slugSubtitle == entry.id || file.fileName == entry.fileName)
        }
    }

    /// 下载并校验市场主题，然后按动作预览/导入/刷入。
    func downloadMarketTheme(_ entry: ThemeMarketEntry, action: MarketAction) {
        guard marketDownloadingID == nil else { return }
        marketDownloadingID = entry.id
        marketError = nil
        marketNotice = nil
        let candidates = entry.downloadCandidates
        log("主题市场下载: \(entry.name)（\(entry.sizeLabel) · \(candidates.count) 条链，校验 SHA-256/CRC32）")
        Task { @MainActor in
            var attempts: [(url: URL, reason: String)] = []
            for (index, url) in candidates.enumerated() {
                switch await self.attemptSharedDownload(url: url, expectedSHA256: entry.sha256) {
                case .success(let outcome):
                    switch ThemeMarketDownloadPolicy.evaluate(entry: entry,
                                                              sourceURL: url,
                                                              data: [UInt8](outcome.data)) {
                    case .success:
                        self.marketDownloadingID = nil
                        self.log("主题市场校验通过（链 \(index + 1) · \(url.host ?? "")）: \(entry.name)")
                        self.completeMarketAction(entry: entry, data: outcome.data, action: action)
                        return
                    case .failure(let failure):
                        attempts.append((url: url, reason: failure.message))
                        self.log("[WARN] 市场链 \(index + 1) 校验失败: \(failure.message)")
                    }
                case .failure(let failure):
                    attempts.append((url: url, reason: failure.message))
                    self.log("[WARN] 市场链 \(index + 1)（\(url.host ?? "")）失败: \(failure.message)")
                }
            }
            self.marketDownloadingID = nil
            let summary = ShareDownloadChain.failureSummary(attempts: attempts)
            self.marketError = summary
            self.log("[ERR] 主题市场下载失败: \(summary)")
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
                    return .failure(MarketFetchFailure(message: "无法定位 Documents 目录"))
                }
                var existing = existingNames
                var name = ThemeFileNaming.uniqueImportFileName(original: entry.fileName,
                                                                existing: existing,
                                                                date: Date())
                var destURL = docs.appendingPathComponent(name)
                var guardCount = 0
                while fm.fileExists(atPath: destURL.path) && guardCount < 8 {
                    existing.insert(name)
                    name = ThemeFileNaming.uniqueImportFileName(original: entry.fileName,
                                                                existing: existing,
                                                                date: Date())
                    destURL = docs.appendingPathComponent(name)
                    guardCount += 1
                }
                do {
                    try data.write(to: destURL, options: .atomic)
                    return .success(AppModel.probeThemeFile(url: destURL))
                } catch {
                    return .failure(MarketFetchFailure(message: error.localizedDescription))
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
                self.marketError = "导入失败: \(failure.message)"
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
        let key = "\(entry.id)-\(entry.version)" as NSString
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
            for url in entry.previewCandidates {
                if Task.isCancelled { return }
                var request = URLRequest(url: url)
                request.timeoutInterval = 12
                for (field, value) in ThemeShareDownloadPolicy.requestHeaders() {
                    request.setValue(value, forHTTPHeaderField: field)
                }
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      ((response as? HTTPURLResponse)?.statusCode ?? 200) == 200,
                      let uiImage = UIImage(data: data) else { continue }
                Self.memoryCache.setObject(uiImage, forKey: key)
                Self.storeDiskImage(data: data, for: entry)
                self.image = uiImage
                return
            }
        }
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
    }

    private static func diskURL(for entry: ThemeMarketEntry) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ThemeMarket", isDirectory: true)
            .appendingPathComponent("previews", isDirectory: true)
            .appendingPathComponent("\(entry.id)-\(entry.version).png")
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
