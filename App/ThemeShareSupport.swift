import Foundation
import UIKit
import CoreImage
import MiOSFlasherCore

/// W3 主题分享：二维码生成、HTTPS 下载校验、显式确认后导入。永不自动启用/刷写。
/// build32 扩展：匿名直链上传（catbox / litterbox / 0x0.st）、深链 sha256/name 校验、
/// 下载 1088 KB 上限与「最近分享」历史。
private struct ShareImportFailure: Error, Sendable {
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
            shareIncomingName = nil
            log("[ERR] 主题分享链接无效: \(error.message)")
            shareNotice = error.message
            shareError = error.message
        case .success(let payload):
            shareIncomingName = payload.name
            shareError = nil
            shareNotice = nil
            downloadSharedTheme(from: payload.url, expectedSHA256: payload.sha256)
        }
    }

    /// Download a shared .ntm over HTTPS, validate it and surface a preview.
    /// Nothing is imported, enabled or flashed until the user explicitly confirms.
    func downloadSharedTheme(from url: URL, expectedSHA256: String? = nil) {
        guard url.scheme?.lowercased() == "https" else {
            let message = ThemeShareDownloadError.insecureScheme(url.scheme ?? "unknown").message
            log("[ERR] \(message)")
            shareError = message
            return
        }
        shareDownloading = true
        sharePreview = nil
        shareError = nil
        log("正在通过 HTTPS 下载分享主题: \(url.host ?? "")\(url.path)" + (expectedSHA256 != nil ? " · 将校验 SHA-256" : ""))
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let fileName = url.lastPathComponent.isEmpty ? "shared.ntm" : url.lastPathComponent
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let contentLength = response?.expectedContentLength ?? -1
            Task { @MainActor in
                guard let self else { return }
                self.shareDownloading = false
                if let error = error {
                    let message = ThemeShareDownloadError.transport(error.localizedDescription).message
                    self.shareError = message
                    self.log("[ERR] \(message)")
                    return
                }
                guard status == 200 || status == 0 else {
                    let message = ThemeShareDownloadError.transport("HTTP \(status)").message
                    self.shareError = message
                    self.log("[ERR] \(message)")
                    return
                }
                if contentLength > Int64(ThemeShareDownloadPolicy.maxBytes) {
                    let failure = ThemeShareDownloadError.tooLarge(Int(contentLength))
                    self.shareError = failure.message
                    self.log("[ERR] 分享主题校验失败: \(failure.message)")
                    return
                }
                let payload = data ?? Data()
                if payload.count > ThemeShareDownloadPolicy.maxBytes {
                    let failure = ThemeShareDownloadError.tooLarge(payload.count)
                    self.shareError = failure.message
                    self.log("[ERR] 分享主题校验失败: \(failure.message)")
                    return
                }
                let bytes = [UInt8](payload)
                switch ThemeShareImportPolicy.evaluate(sourceURL: url,
                                                       fileName: fileName,
                                                       data: bytes,
                                                       expectedSHA256: expectedSHA256) {
                case .failure(let failure):
                    self.shareError = failure.message
                    self.log("[ERR] 分享主题校验失败: \(failure.message)")
                case .success(let preview):
                    self.sharePreview = preview
                    self.sharePreviewData = payload
                    self.log("分享主题校验通过: \(preview.themeName) · \(preview.sizeLabel) · SHA-256 \(preview.sha256.prefix(16))…（等待用户确认导入）")
                }
            }
        }.resume()
    }

    /// Explicit user confirmation to import a verified preview into Documents.
    /// Never enables or flashes automatically.
    func confirmImportSharedTheme(_ preview: ThemeSharePreview) {
        guard case .import(let approved) = ThemeShareImportPolicy.importDecision(preview: preview, userConfirmed: true) else {
            log("[WARN] 用户未确认导入或主题包无效")
            return
        }
        let data = sharePreviewData
        guard !data.isEmpty else {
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
                var guardCount = 0
                while fm.fileExists(atPath: destURL.path) && guardCount < 8 {
                    name = ThemeFileNaming.uniqueImportFileName(original: approved.fileName,
                                                                existing: existing.union([name]),
                                                                date: Date())
                    destURL = docs.appendingPathComponent(name)
                    guardCount += 1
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
        guard let url = AppModel.bundledURL(theme.rawValue, "ntm") else {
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
        shareUploader = nil
    }

    /// 开始上传：`route == nil` 表示自动（catbox → litterbox → 0x0.st 回退）。
    func startShareUpload(asset: ThemeShareAsset, route: ShareRoute?) {
        resetShareUploadState()
        let generation = shareUploadGeneration
        let candidates = route.map { [$0] } ?? ShareRoute.autoOrder
        shareUploadAssetID = asset.id
        shareUploading = true
        shareUploadStates = Dictionary(uniqueKeysWithValues: candidates.map { ($0, .pending) })
        log("开始上传主题到匿名直链主机: \(asset.uploadFileName)（\(asset.sizeLabel)）· 线路: \(route?.title ?? "自动（catbox → litterbox → 0x0.st）")")
        Task { @MainActor in
            var lastError: String?
            for candidate in candidates {
                guard self.shareUploadGeneration == generation else { return }
                self.shareUploadStates[candidate] = .uploading(0)
                let uploader = ThemeShareUploader()
                self.shareUploader = uploader
                let result = await uploader.upload(route: candidate,
                                                   fileName: asset.uploadFileName,
                                                   data: asset.data) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.shareUploadGeneration == generation else { return }
                        if case .uploading = self.shareUploadStates[candidate] {
                            self.shareUploadStates[candidate] = .uploading(fraction)
                        }
                    }
                }
                guard self.shareUploadGeneration == generation else { return }
                self.shareUploader = nil
                switch result {
                case .success(let url):
                    self.shareUploadStates[candidate] = .success(url)
                    let entry = ShareHistoryEntry.make(themeName: asset.themeName,
                                                       route: candidate,
                                                       url: url,
                                                       sha256: asset.sha256)
                    self.shareHistory = self.shareHistoryStore.add(entry)
                    self.shareUploadResult = ShareUploadOutcome(assetID: asset.id,
                                                                themeName: asset.themeName,
                                                                fileName: asset.fileName,
                                                                size: asset.size,
                                                                sha256: asset.sha256,
                                                                route: candidate,
                                                                url: url,
                                                                historyEntry: entry)
                    self.shareUploading = false
                    self.log("主题已上传到 \(candidate.title): \(url.absoluteString)（\(candidate.shortExpiryLabel)）")
                    return
                case .failure(let error):
                    self.shareUploadStates[candidate] = error == .cancelled ? .cancelled : .failure(error.message)
                    lastError = error.message
                    self.log("[WARN] 上传到 \(candidate.title) 失败: \(error.message)")
                    if error == .cancelled {
                        self.shareUploading = false
                        self.shareUploadError = "已取消上传"
                        return
                    }
                }
            }
            self.shareUploading = false
            self.shareUploadError = lastError.map { "上传失败：\($0)" } ?? "上传失败"
            self.log("[ERR] \(self.shareUploadError ?? "上传失败")")
        }
    }

    func cancelShareUpload(silent: Bool = false) {
        guard shareUploading || !silent else { return }
        shareUploadGeneration += 1
        shareUploader?.cancel()
        shareUploader = nil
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
        let entry = ShareHistoryEntry.make(themeName: themeName,
                                           route: nil,
                                           url: url,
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
