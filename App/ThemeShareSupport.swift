import Foundation
import UIKit
import CoreImage
import MiOSFlasherCore

/// W3 主题分享：二维码生成、HTTPS 下载校验、显式确认后导入。永不自动启用/刷写。
/// build32 扩展：匿名直链上传（catbox / filebin）、深链 sha256/name 校验、
/// 下载 1088 KB 上限与「最近分享」历史。
struct ShareImportFailure: Error, Sendable {
    let message: String
}

@MainActor
extension AppModel {

    /// 生成深链二维码（内容为 `miosflasher://theme?url=<https-url>&sha256=…&name=…`）。
    static func qrCodeImage(for text: String) -> UIImage? {
        ThemeShareCardRenderer.qrImage(for: text)
    }

    /// Handle an incoming deep link (app URL or scanned QR).
    func handleIncomingThemeLink(_ raw: String) {
        switch ThemeShareLink.parsePayload(raw) {
        case .failure(let error):
            shareDownloadGeneration += 1
            shareDownloading = false
            sharePreview = nil
            sharePreviewData = Data()
            shareIncomingName = nil
            log("[ERR] 主题分享链接无效: \(error.message)")
            shareError = error.message
        case .success(let payload):
            shareIncomingName = payload.name
            shareError = nil
            shareNotice = nil
            downloadSharedTheme(payload: payload)
        }
    }

    /// Download a shared .ntm over HTTPS, validate it and surface a preview.
    /// 多链回退：主链 → 备用链（jsDelivr 镜像优先），任一链成功且校验通过即出预览；
    /// 全部失败才报错并逐条列明原因。Nothing is imported until the user confirms.
    func downloadSharedTheme(from url: URL, expectedSHA256: String? = nil) {
        downloadSharedTheme(payload: ThemeShareLink.Payload(url: url, sha256: expectedSHA256))
    }

    func downloadSharedTheme(payload: ThemeShareLink.Payload) {
        let candidates = ShareDownloadChain.plan(payload: payload)
        guard !candidates.isEmpty else {
            shareError = "分享链接无可用下载链"
            return
        }
        shareDownloadGeneration += 1
        let generation = shareDownloadGeneration
        shareDownloading = true
        sharePreview = nil
        sharePreviewData = Data()
        shareError = nil
        if candidates.count > 1 {
            log("分享主题共 \(candidates.count) 条下载链（主链 + 备用/镜像），将依次尝试")
        }
        Task { @MainActor in
            var attempts: [(url: URL, reason: String)] = []
            for (index, url) in candidates.enumerated() {
                self.log("正在通过 HTTPS 下载分享主题（链 \(index + 1)/\(candidates.count)）: \(url.host ?? "")\(url.path)" + (payload.sha256 != nil ? " · 将校验 SHA-256" : ""))
                switch await self.attemptSharedDownload(url: url, expectedSHA256: payload.sha256) {
                case .success(let outcome):
                    guard generation == self.shareDownloadGeneration else { return }
                    self.shareDownloading = false
                    self.sharePreview = outcome.preview
                    self.sharePreviewData = outcome.data
                    self.log("分享主题校验通过（链 \(index + 1) · \(url.host ?? "")）: \(outcome.preview.themeName) · \(outcome.preview.sizeLabel) · SHA-256 \(outcome.preview.sha256.prefix(16))…（等待用户确认导入）")
                    return
                case .failure(let failure):
                    attempts.append((url: url, reason: failure.message))
                    self.log("[WARN] 下载链 \(index + 1)（\(url.host ?? "")）失败: \(failure.message)")
                }
            }
            guard generation == self.shareDownloadGeneration else { return }
            self.shareDownloading = false
            let summary = ShareDownloadChain.failureSummary(attempts: attempts)
            self.shareError = summary
            self.log("[ERR] \(summary)")
        }
    }

    /// 单链下载尝试：状态码/大小/HTML 嗅探/魔数/SHA-256/NTM1 任一不过即返回
    /// 失败原因（供多链回退）。下载请求统一带下载器 UA（见
    /// ThemeShareDownloadPolicy）：filebin 等主机对浏览器型 UA 返回 HTML
    /// 落地页；若仍收到 HTML，同链再用兜底 UA 重试一次后才放弃本链。
    /// 市场下载复用同一单链尝试（UA 链 + HTML 嗅探 + SHA-256），故为 internal。
    func attemptSharedDownload(url: URL,
                               expectedSHA256: String?) async -> Result<(preview: ThemeSharePreview, data: Data), ShareImportFailure> {
        guard url.scheme?.lowercased() == "https" else {
            return .failure(ShareImportFailure(message: ThemeShareDownloadError.insecureScheme(url.scheme ?? "unknown").message))
        }
        // UA 链：下载器 UA → curl 兜底 UA → 浏览器 UA。catbox 系 CDN 对
        // 部分 UA 做 TLS 重置（传输失败），filebin 对浏览器 UA 返回 HTML，
        // 两种失败都换下一个 UA 重试，三种 UA 覆盖两类主机行为。
        let userAgents = [ThemeShareDownloadPolicy.userAgent,
                          ThemeShareDownloadPolicy.fallbackUserAgent,
                          ThemeShareUploadPolicy.userAgent]
        for (attempt, userAgent) in userAgents.enumerated() {
            switch await performSharedDownload(url: url, userAgent: userAgent, expectedSHA256: expectedSHA256) {
            case .success(let outcome):
                return .success(outcome)
            case .failure(let failure):
                let isHTML = failure.message == ThemeShareDownloadError.htmlResponse.message
                let isTransport = failure.message.hasPrefix("下载失败")
                if (isHTML || isTransport) && attempt < userAgents.count - 1 {
                    self.log("[WARN] \(url.host ?? "") \(isHTML ? "返回网页" : "传输失败")，换下载标识重试（\(attempt + 2)/\(userAgents.count)）")
                    continue
                }
                return .failure(failure)
            }
        }
        return .failure(ShareImportFailure(message: ThemeShareDownloadError.htmlResponse.message))
    }

    private func performSharedDownload(url: URL,
                                       userAgent: String,
                                       expectedSHA256: String?) async -> Result<(preview: ThemeSharePreview, data: Data), ShareImportFailure> {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        for (field, value) in ThemeShareDownloadPolicy.requestHeaders(userAgent: userAgent) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let result: (data: Data?, status: Int, contentLength: Int64, contentType: String?, error: Error?) = await withCheckedContinuation { continuation in
            URLSession.shared.dataTask(with: request) { data, response, error in
                let http = response as? HTTPURLResponse
                continuation.resume(returning: (data,
                                                http?.statusCode ?? 0,
                                                response?.expectedContentLength ?? -1,
                                                http?.value(forHTTPHeaderField: "Content-Type") ?? response?.mimeType,
                                                error))
            }.resume()
        }
        if let error = result.error {
            return .failure(ShareImportFailure(message: ThemeShareDownloadError.transport(error.localizedDescription).message))
        }
        guard result.status == 200 || result.status == 0 else {
            return .failure(ShareImportFailure(message: "服务异常（HTTP \(result.status)）"))
        }
        if result.contentLength > Int64(ThemeShareDownloadPolicy.maxBytes) {
            return .failure(ShareImportFailure(message: ThemeShareDownloadError.tooLarge(Int(result.contentLength)).message))
        }
        let payload = result.data ?? Data()
        if payload.count > ThemeShareDownloadPolicy.maxBytes {
            return .failure(ShareImportFailure(message: ThemeShareDownloadError.tooLarge(payload.count).message))
        }
        let fileName = url.lastPathComponent.isEmpty ? "shared.ntm" : url.lastPathComponent
        switch ThemeShareImportPolicy.evaluate(sourceURL: url,
                                               fileName: fileName,
                                               data: [UInt8](payload),
                                               expectedSHA256: expectedSHA256,
                                               contentType: result.contentType) {
        case .failure(let failure):
            return .failure(ShareImportFailure(message: failure.message))
        case .success(let preview):
            return .success((preview: preview, data: payload))
        }
    }

    /// Explicit user confirmation to import a verified preview into Documents.
    /// Never enables or flashes automatically.
    func confirmImportSharedTheme(_ preview: ThemeSharePreview) {
        guard case .import(let approved) = ThemeShareImportPolicy.importDecision(preview: preview, userConfirmed: true) else {
            log("[WARN] 用户未确认导入或主题包无效")
            return
        }
        let data = sharePreviewData
        // 数据必须与用户看到的预览一致（build61），竞态串包不导入。
        guard !data.isEmpty,
              ThemeShareDigest.sha256Hex(of: [UInt8](data)) == approved.sha256.lowercased() else {
            shareError = "分享主题数据已失效，请重新打开链接"
            return
        }
        let existingNames = Set(localThemeFiles.map { $0.fileName })
        Task {
            let outcome: Result<ThemeFileEntry, ShareImportFailure> = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return .failure(ShareImportFailure(message: "无法定位 Documents 目录"))
                }
                let existing = existingNames
                var name = ThemeFileNaming.uniqueImportFileName(original: approved.fileName,
                                                                existing: existing,
                                                                date: Date())
                var destURL = docs.appendingPathComponent(name)
                while fm.fileExists(atPath: destURL.path) {
                    name = ThemeFileNaming.uniqueImportFileName(original: approved.fileName,
                                                                existing: existing.union([name]),
                                                                date: Date())
                    destURL = docs.appendingPathComponent(name)
                }
                do {
                    try data.write(to: destURL, options: .atomic)
                    return .success(AppModel.probeThemeFile(url: destURL))
                } catch {
                    return .failure(ShareImportFailure(message: error.localizedDescription))
                }
            }.value
            switch outcome {
            case .success(let entry):
                self.sharePreview = nil
                self.sharePreviewData = Data()
                self.shareIncomingName = nil
                self.shareNotice = "已导入: \(entry.fileName)（只导入，不会自动启用或刷写）"
                self.log("分享主题已导入: \(entry.fileName)（需用户手动一键启用/上传）")
                self.refreshLocalThemeFiles()
                self.refreshLocalFiles()
            case .failure(let failure):
                self.shareError = "导入失败: \(failure.message)"
                self.log("[ERR] 导入分享主题失败: \(failure.message)")
            }
        }
    }

    func dismissSharePreview() {
        shareDownloadGeneration += 1
        shareDownloading = false
        sharePreview = nil
        sharePreviewData = Data()
        shareError = nil
        shareIncomingName = nil
    }

    /// Open simulator one-tap preview for a verified share preview (no import yet).
    func previewSharedTheme(_ preview: ThemeSharePreview) {
        let data = sharePreviewData
        guard !data.isEmpty else {
            shareError = "分享主题数据已失效，请重新打开链接"
            return
        }
        sharePreview = nil
        simulatorRequest = ThemeSimulatorRequest(themeName: preview.themeName,
                                                 data: data,
                                                 failureMessage: nil,
                                                 autoPlayTour: true)
    }

    // MARK: - build32 分享主题（上传 / 直链 / 历史）

    /// 从本机主题文件打开分享面板（读取字节并计算 SHA-256）。
    func openThemeShare(entry: ThemeFileEntry) {
        guard entry.isValid else {
            notice = "只有校验通过的主题才能分享。"
            return
        }
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: entry.url) }.value
            guard let data = data,
                  let asset = ThemeShareAsset(themeName: entry.displayName,
                                              fileName: entry.fileName,
                                              slug: entry.slugSubtitle,
                                              data: data) else {
                self.notice = "无法读取主题文件，无法分享。"
                return
            }
            self.resetShareUploadState()
            self.shareError = nil
            self.shareNotice = nil
            self.shareSheetRequest = .share(asset)
        }
    }

    /// 从内置主题打开分享面板（读取内置资源字节并计算 SHA-256）。
    func openThemeShare(builtinTheme theme: BuiltinTheme) {
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            notice = "内置 \(theme.title) 主题缺失，无法分享。"
            return
        }
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard let data = data,
                  let asset = ThemeShareAsset(themeName: theme.title,
                                              fileName: "\(theme.rawValue).ntm",
                                              slug: theme.rawValue,
                                              data: data) else {
                self.notice = "无法读取内置主题文件，无法分享。"
                return
            }
            self.resetShareUploadState()
            self.shareError = nil
            self.shareNotice = nil
            self.shareSheetRequest = .share(asset)
        }
    }

    /// 构造待分享主题（模拟器已加载主题直接复用内存字节）。
    func makeShareAsset(themeName: String, fileName: String, slug: String?, data: Data) -> ThemeShareAsset? {
        ThemeShareAsset(themeName: themeName, fileName: fileName, slug: slug, data: data)
    }

    /// 重置上传状态（打开新的分享面板或重新选择线路时）。
    func resetShareUploadState() {
        cancelShareUpload(silent: true)
        shareUploadGeneration += 1
        shareUploading = false
        shareUploadStates = [:]
        shareUploadResult = nil
        shareUploadError = nil
        shareUploadAssetID = nil
        shareUploaders = []
    }

    /// 开始上传：`route == nil` 表示自动。自动模式默认冗余上传
    /// （catbox+filebin 同时上传互为备用链，双失败再回退 uguu）；关闭冗余则顺序回退。
    func startShareUpload(asset: ThemeShareAsset, route: ShareRoute?) {
        resetShareUploadState()
        let generation = shareUploadGeneration
        let redundant = route == nil && shareRedundantUpload
        let candidates = route.map { [$0] } ?? ShareRoute.autoOrder
        shareUploadAssetID = asset.id
        shareUploading = true
        shareUploadStates = Dictionary(uniqueKeysWithValues: candidates.map { ($0, .pending) })
        log("开始上传主题到匿名直链主机: \(asset.uploadFileName)（\(asset.sizeLabel)）· 线路: \(route?.title ?? (redundant ? "自动冗余（catbox+litterbox 同时上传，不足两条继续 filebin/uguu）" : "自动（catbox → litterbox → filebin → uguu）"))")
        Task { @MainActor in
            var successes: [(route: ShareRoute, url: URL)] = []
            var failures: [String] = []
            var cancelled = false

            @MainActor
            func runRoute(_ candidate: ShareRoute, willFallback: Bool) async -> Result<URL, ShareUploadError> {
                guard self.shareUploadGeneration == generation else { return .failure(.cancelled) }
                self.shareUploadStates[candidate] = .uploading(0)
                let uploader = ThemeShareUploader()
                self.shareUploaders.append(uploader)
                var result: Result<URL, ShareUploadError> = .failure(.cancelled)
                for attempt in 1...ShareUploadRetryPolicy.maxAttempts {
                    result = await uploader.upload(route: candidate,
                                                   fileName: asset.uploadFileName,
                                                   data: asset.data) { fraction in
                        Task { @MainActor [weak self] in
                            guard let self, self.shareUploadGeneration == generation else { return }
                            if case .uploading = self.shareUploadStates[candidate] {
                                self.shareUploadStates[candidate] = .uploading(fraction)
                            }
                        }
                    }
                    guard self.shareUploadGeneration == generation else { return .failure(.cancelled) }
                    if case .failure(let error) = result,
                       error.isRetryable,
                       attempt < ShareUploadRetryPolicy.maxAttempts {
                        self.log("[WARN] \(candidate.title) 上传失败（\(error.message(route: candidate, willFallback: false))），\(ShareUploadRetryPolicy.delaySeconds) 秒后重试")
                        self.shareUploadStates[candidate] = .uploading(0)
                        try? await Task.sleep(nanoseconds: ShareUploadRetryPolicy.delaySeconds * 1_000_000_000)
                        guard self.shareUploadGeneration == generation else { return .failure(.cancelled) }
                        continue
                    }
                    break
                }
                guard self.shareUploadGeneration == generation else { return .failure(.cancelled) }
                switch result {
                case .success(let url):
                    self.shareUploadStates[candidate] = .success(url)
                    self.log("主题已上传到 \(candidate.title): \(url.absoluteString)（\(candidate.shortExpiryLabel)）")
                case .failure(let error):
                    if error == .cancelled {
                        self.shareUploadStates[candidate] = .cancelled
                    } else {
                        let failureText = error.message(route: candidate, willFallback: willFallback)
                        self.shareUploadStates[candidate] = .failure(failureText)
                        self.log("[WARN] 上传到 \(candidate.title) 失败: \(failureText)")
                    }
                }
                return result
            }

            func record(_ candidate: ShareRoute, _ result: Result<URL, ShareUploadError>, willFallback: Bool) {
                switch result {
                case .success(let url):
                    successes.append((route: candidate, url: url))
                case .failure(let error):
                    if error == .cancelled {
                        cancelled = true
                    } else {
                        failures.append(error.message(route: candidate, willFallback: willFallback))
                    }
                }
            }

            if redundant {
                // catbox + filebin 并发；双失败再顺序回退 uguu
                let pairResults = await withTaskGroup(of: (ShareRoute, Result<URL, ShareUploadError>).self) { group in
                    for candidate in ShareRoute.redundantPair {
                        group.addTask { @MainActor in
                            (candidate, await runRoute(candidate, willFallback: true))
                        }
                    }
                    var collected: [(ShareRoute, Result<URL, ShareUploadError>)] = []
                    for await item in group { collected.append(item) }
                    return collected
                }
                for (candidate, result) in pairResults {
                    record(candidate, result, willFallback: true)
                }
                // 双链未凑满两条成功时，继续顺序尝试其余线路补齐备用链。
                for candidate in ShareRoute.autoOrder where !ShareRoute.redundantPair.contains(candidate) {
                    if successes.count >= 2 || cancelled { break }
                    record(candidate, await runRoute(candidate, willFallback: true), willFallback: true)
                }
            } else {
                for (index, candidate) in candidates.enumerated() {
                    if !successes.isEmpty || cancelled { break }
                    let willFallback = index < candidates.count - 1
                    record(candidate, await runRoute(candidate, willFallback: willFallback), willFallback: willFallback)
                }
            }

            guard self.shareUploadGeneration == generation else { return }
            self.shareUploaders = []
            self.shareUploading = false
            if cancelled {
                self.shareUploadError = "已取消上传"
                return
            }
            guard let primary = ShareRoute.autoOrder.compactMap({ route in
                successes.first(where: { $0.route == route })
            }).first else {
                self.shareUploadError = failures.isEmpty ? "上传失败" : "上传失败：\n" + failures.joined(separator: "\n")
                    + "\n可尝试：切换网络（Wi-Fi / 蜂窝）后重试，或稍后再试；也可改用「粘贴直链」分享。"
                self.log("[ERR] \(self.shareUploadError ?? "上传失败")")
                return
            }
            let altLinks = ShareRoute.autoOrder.compactMap { route in
                successes.first(where: { $0.route == route && $0.url != primary.url })
            }
            let entry = ShareHistoryEntry.make(themeName: asset.themeName,
                                               route: primary.route,
                                               url: primary.url,
                                               altURLs: altLinks.map(\.url),
                                               sha256: asset.sha256)
            self.shareHistory = self.shareHistoryStore.add(entry)
            self.shareUploadResult = ShareUploadOutcome(assetID: asset.id,
                                                        themeName: asset.themeName,
                                                        fileName: asset.fileName,
                                                        size: asset.size,
                                                        sha256: asset.sha256,
                                                        route: primary.route,
                                                        url: primary.url,
                                                        altLinks: altLinks,
                                                        historyEntry: entry)
            if !altLinks.isEmpty {
                self.log("冗余上传完成：主链 \(primary.route.title) + 备用链 \(altLinks.map(\.route.title).joined(separator: "、"))，二维码已带备用链")
            }
        }
    }

    func cancelShareUpload(silent: Bool = false) {
        guard shareUploading || !silent else { return }
        shareUploadGeneration += 1
        shareUploaders.forEach { $0.cancel() }
        shareUploaders = []
        if shareUploading {
            shareUploading = false
            for (route, state) in shareUploadStates {
                switch state {
                case .pending, .uploading:
                    shareUploadStates[route] = .cancelled
                default:
                    break
                }
            }
            shareUploadError = "已取消上传"
            if !silent { log("已取消主题上传") }
        }
    }

    /// 粘贴直链模式生成二维码后记入最近分享（route 为空表示自行托管直链）。
    func recordPastedShare(themeName: String, url: URL, sha256: String?) {
        let mirror = JsDelivrMirror.convert(url)
        let entry = ShareHistoryEntry.make(themeName: themeName,
                                           route: nil,
                                           url: url,
                                           altURLs: mirror.map { [$0] } ?? [],
                                           sha256: sha256)
        shareHistory = shareHistoryStore.add(entry)
    }

    func deleteShareHistory(_ id: UUID) {
        shareHistory = shareHistoryStore.remove(id: id)
        log("已删除一条最近分享记录")
    }

    func clearShareHistory() {
        shareHistoryStore.clear()
        shareHistory = []
        log("已清空最近分享记录")
    }
}
