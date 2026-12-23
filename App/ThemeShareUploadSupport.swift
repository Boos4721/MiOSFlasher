import SwiftUI
import UIKit
import CoreImage
import MiOSFlasherCore

// MARK: - Share asset

/// 待分享的主题包（内存字节 + 主题元数据）。
struct ThemeShareAsset: Identifiable, Equatable, Sendable {
    let id: String
    let themeName: String
    let fileName: String
    let slug: String?
    let data: Data
    let sha256: String
    let size: Int

    init?(themeName: String, fileName: String, slug: String?, data: Data) {
        guard !data.isEmpty else { return nil }
        let sha = ThemeShareDigest.sha256Hex(of: data)
        self.id = "\(sha)-\(fileName)"
        self.themeName = themeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? fileName : themeName
        self.fileName = fileName
        self.slug = slug
        self.data = data
        self.sha256 = sha
        self.size = data.count
    }

    var uploadFileName: String {
        let stem = (fileName as NSString).deletingPathExtension
        let rawSlug = (slug?.isEmpty == false) ? slug : stem
        return ThemeShareNaming.uploadFileName(slug: rawSlug, sha256: sha256)
    }

    var sizeLabel: String { FileSizeText.format(size) }
    var shortSHA256: String { ThemeShareDigest.short(sha256, length: 12) }
}

// MARK: - Upload state

enum ShareRouteUploadState: Equatable {
    case pending
    case uploading(Double)
    case success(URL)
    case failure(String)
    case cancelled
}

struct ShareSheetDemoConfig: Equatable {
    var tab: String?
    var pasteURL: String?
    var pasteSHA: String?
    var pasteName: String?
    var autoGeneratePaste = false
    var showHistoryQR = false
    var scrollToQR = false
}

struct ShareUploadOutcome: Equatable {
    let assetID: String
    let themeName: String
    let fileName: String
    let size: Int
    let sha256: String
    let route: ShareRoute
    let url: URL
    /// 冗余上传成功的备用链（线路 + 直链），随二维码 alt 参数下发。
    let altLinks: [(route: ShareRoute, url: URL)]
    let historyEntry: ShareHistoryEntry

    static func == (lhs: ShareUploadOutcome, rhs: ShareUploadOutcome) -> Bool {
        lhs.assetID == rhs.assetID && lhs.url == rhs.url && lhs.sha256 == rhs.sha256
            && lhs.altLinks.map(\.url) == rhs.altLinks.map(\.url)
    }

    var altURLs: [URL] { altLinks.map(\.url) }

    var deepLink: String? {
        ThemeShareLink.make(url: url, sha256: sha256, name: themeName, altURLs: altURLs)
    }

    /// 二维码卡片线路说明：主链有效期 + 备用链提示。
    var routeNote: String {
        var note = route.expiryNote
        if !altLinks.isEmpty {
            let alts = altLinks.map { "\($0.route.shortTitle)（\($0.route.shortExpiryLabel)）" }.joined(separator: "、")
            note += " · 备用链 \(alts)，任一链可用即可导入"
        }
        return note
    }
}

// MARK: - Uploader

/// 匿名直链上传：catbox multipart / filebin 原始字节 POST，支持进度与取消。
final class ThemeShareUploader: NSObject, URLSessionTaskDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private var session: URLSession?
    private var task: URLSessionUploadTask?
    private var responseData = Data()
    private var route: ShareRoute = .catbox
    private var fileName = ""
    private var expectedBytes = 0
    private var progressHandler: ((Double) -> Void)?
    private var continuation: CheckedContinuation<Result<URL, ShareUploadError>, Never>?
    private var finished = false

    func upload(route: ShareRoute,
                fileName: String,
                data: Data,
                onProgress: @escaping (Double) -> Void) async -> Result<URL, ShareUploadError> {
        // 重试复用同一 uploader（build61）：必须重置完成标志与
        // 响应缓冲，否则二试回调被 guard !finished 吞掉挂死。
        finished = false
        responseData = Data()
        continuation = nil
        session?.invalidateAndCancel()
        session = nil
        task = nil
        self.route = route
        self.fileName = fileName
        self.expectedBytes = data.count
        self.progressHandler = onProgress
        let spec = ShareUploadRequestBuilder.spec(route: route, fileName: fileName, data: data)
        var request = URLRequest(url: spec.url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(spec.contentType, forHTTPHeaderField: "Content-Type")
        // 上传头与下载头严格分离：catbox/litterbox 的 WAF 会对非浏览器 UA
        // 重置 TLS 连接（SSL 错误），上传统一用浏览器兼容头（build39）。
        for (field, value) in ThemeShareUploadPolicy.requestHeaders() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.setValue("\(spec.body.count)", forHTTPHeaderField: "Content-Length")

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 120
            configuration.timeoutIntervalForResource = 240
            configuration.waitsForConnectivity = true
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
            self.session = session
            let task = session.uploadTask(with: request, from: spec.body)
            self.task = task
            task.resume()
        }
    }

    func cancel() {
        task?.cancel()
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = min(1, max(0, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
        progressHandler?(fraction)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        responseData.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished else { return }
        finished = true
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(decoding: responseData, as: UTF8.self)
        if let error = error as NSError? {
            if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
                finish(.failure(.cancelled))
            } else {
                finish(.failure(.transport(Self.transportReason(error))))
            }
        } else {
            finish(ShareUploadResponse.validate(route: route, statusCode: status, body: body,
                                                fileName: fileName, expectedBytes: expectedBytes))
        }
        session.invalidateAndCancel()
        self.session = nil
        self.task = nil
    }

    /// 传输层错误的人话说明（区分 TLS 重置 / 连接中断 / 超时 / 无网络），
    /// 便于用户判断是主机拦截还是本地网络问题。
    private static func transportReason(_ error: NSError) -> String {
        guard error.domain == NSURLErrorDomain else { return error.localizedDescription }
        switch error.code {
        case NSURLErrorSecureConnectionFailed:
            return "TLS 连接被服务器重置（主机拦截或网络中间设备）"
        case NSURLErrorNetworkConnectionLost:
            return "连接中途中断"
        case NSURLErrorTimedOut:
            return "连接超时"
        case NSURLErrorNotConnectedToInternet:
            return "设备无网络连接"
        case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "无法连接服务器（DNS/网络不可达）"
        default:
            return error.localizedDescription
        }
    }

    private func finish(_ result: Result<URL, ShareUploadError>) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: result)
    }
}

// MARK: - QR card renderer

struct ThemeShareCardModel: Equatable, Sendable {
    let themeName: String
    let sizeLabel: String?
    let sha256: String?
    let directURL: String
    let deepLink: String
    let routeNote: String
    let routeLabel: String?
}

@MainActor
enum ThemeShareCardRenderer {
    static let cardSize = CGSize(width: 720, height: 1120)

    private static func color(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha)
    }

    private static let evaOrange = color(0xFF7A1A)
    private static let nervCyan = color(0x22D3EE)
    private static let qrInk = color(0x0E141B)
    private static let qrPaper = UIColor.white

    static func qrImage(for text: String,
                        foreground: UIColor = qrInk,
                        background: UIColor = qrPaper) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        var image = scaled
        if let falseColor = CIFilter(name: "CIFalseColor") {
            falseColor.setValue(scaled, forKey: kCIInputImageKey)
            falseColor.setValue(CIColor(color: foreground), forKey: "inputColor0")
            falseColor.setValue(CIColor(color: background), forKey: "inputColor1")
            if let tinted = falseColor.outputImage { image = tinted }
        }
        let context = CIContext()
        guard let cg = context.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func render(_ model: ThemeShareCardModel, isDark: Bool) -> UIImage {
        let size = cardSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.interpolationQuality = .none
            let bg = isDark ? color(0x0B1218) : color(0xFFF9F2)
            let text = isDark ? UIColor(white: 0.94, alpha: 1) : color(0x14181F)
            let secondary = isDark ? UIColor(white: 0.68, alpha: 1) : color(0x4A5361)
            let accent = isDark ? nervCyan : color(0xAD430A)
            let panel = isDark ? color(0x101B24) : UIColor.white

            bg.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Dual-tone top rule (EVA orange + NERV cyan).
            evaOrange.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: 14))
            nervCyan.setFill()
            cg.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: 14))

            draw("MiOSFlasher · 主题分享", in: CGRect(x: 48, y: 48, width: 624, height: 42),
                 font: .systemFont(ofSize: 30, weight: .bold), color: evaOrange)
            draw("扫码导入主题", in: CGRect(x: 48, y: 94, width: 460, height: 32),
                 font: .systemFont(ofSize: 23, weight: .semibold), color: secondary)
            if let routeLabel = model.routeLabel, !routeLabel.isEmpty {
                let badgeRect = CGRect(x: 520, y: 94, width: 152, height: 34)
                let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: 17)
                (isDark ? nervCyan : evaOrange).withAlphaComponent(0.16).setFill()
                badgePath.fill()
                (isDark ? nervCyan : evaOrange).withAlphaComponent(0.55).setStroke()
                badgePath.lineWidth = 1.5
                badgePath.stroke()
                draw(routeLabel, in: badgeRect.insetBy(dx: 8, dy: 6),
                     font: .systemFont(ofSize: 17, weight: .bold), color: accent, alignment: .center)
            }

            draw(model.themeName, in: CGRect(x: 48, y: 144, width: 624, height: 104),
                 font: .systemFont(ofSize: 44, weight: .heavy), color: text, maxLines: 2)

            var metaParts: [String] = []
            if let sizeLabel = model.sizeLabel { metaParts.append(sizeLabel) }
            if let sha = model.sha256 {
                metaParts.append("SHA-256 \(ThemeShareDigest.short(sha, length: 12))…")
            }
            if !metaParts.isEmpty {
                draw(metaParts.joined(separator: " · "),
                     in: CGRect(x: 48, y: 250, width: 624, height: 30),
                     font: .monospacedSystemFont(ofSize: 21, weight: .medium), color: secondary)
            }

            // QR panel with orange/cyan split border.
            let panelRect = CGRect(x: 48, y: 302, width: 624, height: 624)
            let panelPath = UIBezierPath(roundedRect: panelRect, cornerRadius: 32)
            panel.setFill()
            panelPath.fill()

            cg.saveGState()
            cg.addPath(panelPath.cgPath)
            cg.clip()
            evaOrange.setFill()
            cg.fill(CGRect(x: panelRect.minX, y: panelRect.minY, width: 8, height: panelRect.height))
            nervCyan.setFill()
            cg.fill(CGRect(x: panelRect.maxX - 8, y: panelRect.minY, width: 8, height: panelRect.height))
            evaOrange.setFill()
            cg.fill(CGRect(x: panelRect.minX, y: panelRect.minY, width: panelRect.width / 2, height: 8))
            nervCyan.setFill()
            cg.fill(CGRect(x: panelRect.midX, y: panelRect.minY, width: panelRect.width / 2, height: 8))
            evaOrange.setFill()
            cg.fill(CGRect(x: panelRect.minX, y: panelRect.maxY - 8, width: panelRect.width / 2, height: 8))
            nervCyan.setFill()
            cg.fill(CGRect(x: panelRect.midX, y: panelRect.maxY - 8, width: panelRect.width / 2, height: 8))
            cg.restoreGState()

            let qrRect = panelRect.insetBy(dx: 76, dy: 76)
            if let qr = qrImage(for: model.deepLink, foreground: qrInk, background: qrPaper) {
                qr.draw(in: qrRect)
            }

            draw(model.routeNote, in: CGRect(x: 48, y: 956, width: 624, height: 64),
                 font: .systemFont(ofSize: 21, weight: .semibold), color: accent, maxLines: 2)
            draw("扫码后仅通过 HTTPS 下载并校验 NTM1，导入前需手动确认；绝不会自动启用或刷写。",
                 in: CGRect(x: 48, y: 1024, width: 624, height: 64),
                 font: .systemFont(ofSize: 19, weight: .regular), color: secondary, maxLines: 2)
        }
    }

    private static func draw(_ text: String,
                             in rect: CGRect,
                             font: UIFont,
                             color: UIColor,
                             maxLines: Int = 1,
                             alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = maxLines <= 1 ? .byTruncatingTail : .byWordWrapping
        style.alignment = alignment
        style.lineSpacing = 4
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        (text as NSString).draw(with: rect,
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: attributes,
                                context: nil)
    }
}

/// 分享二维码卡片：渲染整张卡片（含二维码、主题名、大小、SHA-256 短值、线路/有效期说明），
/// 提供保存到相册、系统分享、复制链接、复制直链。
struct ThemeShareQRCard: View {
    let model: ThemeShareCardModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var renderedImage: UIImage?
    @State private var toast: String?
    @State private var toastIsError = false
    @State private var toastTask: Task<Void, Never>?
    @State private var photoAlert: PhotoSaveAlert?

    private var cacheKey: String {
        "\(colorScheme == .dark ? "dark" : "light")|\(model.themeName)|\(model.directURL)|\(model.sha256 ?? "")|\(model.routeNote)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let image = renderedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Palette.border, lineWidth: 1))
                    .accessibilityLabel("主题分享二维码卡片：\(model.themeName)")
                    .accessibilityIdentifier("theme-share-qr-card")
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Palette.surfaceInset)
                    .aspectRatio(720.0 / 1120.0, contentMode: .fit)
                    .overlay(ProgressView())
            }
            AdaptiveActionRow {
                AppButton(title: "保存到相册", icon: "square.and.arrow.down", tone: .accent, filled: true,
                          compact: true, expand: true) {
                    saveToPhotos()
                }
                AppButton(title: "系统分享", icon: "square.and.arrow.up", tone: .secondary,
                          compact: true, expand: true) {
                    shareCard()
                }
            }
            AdaptiveActionRow {
                AppButton(title: "复制链接", icon: "link", tone: .secondary, compact: true, expand: true) {
                    UIPasteboard.general.string = model.deepLink
                    showToast("已复制深链（含 SHA-256 与主题名）")
                }
                AppButton(title: "复制直链", icon: "doc.on.doc", tone: .neutral, compact: true, expand: true) {
                    UIPasteboard.general.string = model.directURL
                    showToast("已复制直链")
                }
            }
            if let toast = toast {
                PhotoSaveToast(text: toast, isError: toastIsError)
                    .transition(.opacity)
            }
        }
        .task(id: cacheKey) {
            renderedImage = ThemeShareCardRenderer.render(model, isDark: colorScheme == .dark)
        }
        .photoSaveAlert($photoAlert)
    }

    private func saveToPhotos() {
        let image = renderedImage ?? ThemeShareCardRenderer.render(model, isDark: colorScheme == .dark)
        Task {
            do {
                try await PhotoLibrarySaver.saveImage(image)
                showToast("二维码卡片已保存到相册")
            } catch PhotoLibrarySaveError.permissionDenied {
                photoAlert = PhotoSaveAlert(kind: .permissionDenied)
            } catch {
                showToast((error as? PhotoLibrarySaveError)?.message ?? "保存失败：\(error.localizedDescription)", error: true)
            }
        }
    }

    private func shareCard() {
        let image = renderedImage ?? ThemeShareCardRenderer.render(model, isDark: colorScheme == .dark)
        let sheet = UIActivityViewController(activityItems: [model.deepLink, image], applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
            var top = root
            while let presented = top.presentedViewController { top = presented }
            sheet.popoverPresentationController?.sourceView = top.view
            top.present(sheet, animated: true)
        }
    }

    private func showToast(_ text: String, error: Bool = false) {
        toast = text
        toastIsError = error
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }
}
