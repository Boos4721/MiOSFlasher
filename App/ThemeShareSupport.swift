import Foundation
import UIKit
import CoreImage
import MiOSFlasherCore

/// W3 主题分享：二维码生成、HTTPS 下载校验、显式确认后导入。永不自动启用/刷写。
private struct ShareImportFailure: Error, Sendable {
    let message: String
}

@MainActor
extension AppModel {

    /// 生成深链二维码（内容为 `miosflasher://theme?url=<https-url>`）。
    static func qrCodeImage(for text: String) -> UIImage? {
        let context = CIContext()
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Handle an incoming deep link (app URL or scanned QR).
    func handleIncomingThemeLink(_ raw: String) {
        switch ThemeShareLink.parse(raw) {
        case .failure(let error):
            log("[ERR] 主题分享链接无效: \(error.message)")
            shareNotice = error.message
            shareError = error.message
        case .success(let url):
            shareError = nil
            shareNotice = nil
            downloadSharedTheme(from: url)
        }
    }

    /// Download a shared .ntm over HTTPS, validate it and surface a preview.
    /// Nothing is imported, enabled or flashed until the user explicitly confirms.
    func downloadSharedTheme(from url: URL) {
        guard url.scheme?.lowercased() == "https" else {
            let message = ThemeShareDownloadError.insecureScheme(url.scheme ?? "unknown").message
            log("[ERR] \(message)")
            shareError = message
            return
        }
        shareDownloading = true
        sharePreview = nil
        shareError = nil
        log("正在通过 HTTPS 下载分享主题: \(url.host ?? "")\(url.path)")
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let fileName = url.lastPathComponent.isEmpty ? "shared.ntm" : url.lastPathComponent
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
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
                let bytes = [UInt8](data ?? Data())
                switch ThemeShareImportPolicy.evaluate(sourceURL: url, fileName: fileName, data: bytes) {
                case .failure(let failure):
                    self.shareError = failure.message
                    self.log("[ERR] 分享主题校验失败: \(failure.message)")
                case .success(let preview):
                    self.sharePreview = preview
                    self.sharePreviewData = data ?? Data()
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
}
