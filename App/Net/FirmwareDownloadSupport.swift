import Foundation
import MiOSFlasherCore

/// 固件版本列表下载状态（降级回退到旧版本）。
enum FirmwareDownloadState: Equatable {
    case downloading(tag: String, route: AppDownloadRoute, received: Int, total: Int, bytesPerSecond: Double)
    case validating(tag: String)
    case failed(tag: String, message: String)
    case done(tag: String)

    var tag: String {
        switch self {
        case .downloading(let tag, _, _, _, _), .validating(let tag),
             .failed(let tag, _), .done(let tag):
            return tag
        }
    }

    /// 下载/校验进行中（期间禁止其它版本下载，防误触覆盖已载入包）。
    var isBusy: Bool {
        switch self {
        case .downloading, .validating: return true
        case .failed, .done: return false
        }
    }
}

/// URLSession 下载进度代理：节流回报已下载字节，完成后读回临时文件。
private final class FirmwareDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Int, Int) -> Void)?
    private var continuation: CheckedContinuation<Data, Error>?
    private var statusCode: Int?

    func download(request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                session.downloadTask(with: request).resume()
            }
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        onProgress?(Int(totalBytesWritten), Int(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        statusCode = (downloadTask.response as? HTTPURLResponse)?.statusCode
        do {
            let data = try Data(contentsOf: location)
            if let statusCode, statusCode != 200 {
                continuation?.resume(throwing: NinebotError.validation("HTTP \(statusCode)"))
            } else {
                continuation?.resume(returning: data)
            }
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

extension AppModel {
    /// 经代理线路下载指定版本固件（首选线路与应用更新相同，失败依次回退），
    /// 回报进度/速度，校验大小与 D2X5 结构后载入为自定义固件，
    /// 刷写走现有校验/强警告流程。下载前由 UI 二次确认（防误触），此处不弹窗。
    func downloadFirmware(_ entry: FirmwareCatalogEntry) {
        guard firmwareDownloadTask == nil, !flashing else { return }
        let preferred = appUpdateRoute
        firmwareDownloadState = .downloading(tag: entry.tag, route: preferred,
                                             received: 0, total: entry.size, bytesPerSecond: 0)
        log("[固件] 开始下载 \(entry.assetName)（\(entry.sizeText)，首选线路 \(preferred.title)，失败将依次回退）")
        firmwareDownloadTask = Task { @MainActor [weak self] in
            defer { self?.firmwareDownloadTask = nil }
            var lastError = "无可用线路"
            for route in AppDownloadRoute.fallbackOrder(preferred: preferred) {
                guard let self, !Task.isCancelled else { return }
                self.firmwareDownloadState = .downloading(tag: entry.tag, route: route,
                                                          received: 0, total: entry.size, bytesPerSecond: 0)
                do {
                    var request = URLRequest(url: entry.url(route: route))
                    request.timeoutInterval = 120
                    let delegate = FirmwareDownloadDelegate()
                    let start = Date()
                    var lastReport = Date.distantPast
                    delegate.onProgress = { [weak self] received, expected in
                        let now = Date()
                        guard now.timeIntervalSince(lastReport) >= 0.25 else { return }
                        lastReport = now
                        let elapsed = now.timeIntervalSince(start)
                        let speed = elapsed > 0 ? Double(received) / elapsed : 0
                        let total = expected > 0 ? expected : entry.size
                        Task { @MainActor [weak self] in
                            guard let self, self.firmwareDownloadState?.isBusy == true,
                                  self.firmwareDownloadState?.tag == entry.tag else { return }
                            self.firmwareDownloadState = .downloading(
                                tag: entry.tag, route: route, received: received,
                                total: total, bytesPerSecond: speed)
                        }
                    }
                    let data = try await delegate.download(request: request)
                    let bytes = [UInt8](data)
                    guard bytes.count == entry.size else {
                        throw NinebotError.validation("大小不匹配: \(bytes.count) != \(entry.size)")
                    }
                    self.firmwareDownloadState = .validating(tag: entry.tag)
                    _ = try FirmwareValidator.validate(bytes)
                    self.importedFirmwareData = bytes
                    self.importedFirmwareName = entry.assetName
                    self.importedFirmwareStamp = "download|\(entry.tag)|\(bytes.count)"
                    self.firmwareChoice = .custom
                    self.firmwareDownloadState = .done(tag: entry.tag)
                    let downgrade = entry.isDowngrade
                        ? "注意：这是降级回退（内置为 v\(FirmwareCatalog.bundledVersion)），旧固件缺少新寄存器（EXT199 等），新主题部分功能会回退。"
                        : ""
                    let message = "已下载并载入固件 \(entry.tag)（\(entry.sizeText)，线路 \(route.title)）。\(downgrade)刷写前请点「校验固件包」。"
                    self.log("[固件] \(message)")
                    self.notice = message
                    return
                } catch is CancellationError {
                    self.firmwareDownloadState = nil
                    self.log("[固件] 已取消下载 \(entry.assetName)")
                    return
                } catch let error as URLError where error.code == .cancelled {
                    self.firmwareDownloadState = nil
                    self.log("[固件] 已取消下载 \(entry.assetName)")
                    return
                } catch {
                    lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    self.log("[WARN] [固件] 线路 \(route.title) 下载失败: \(lastError)，尝试下一线路")
                }
            }
            self?.firmwareDownloadState = .failed(tag: entry.tag, message: lastError)
            self?.log("[ERR] [固件] \(entry.assetName) 全部线路下载失败: \(lastError)")
            self?.notice = "固件 \(entry.tag) 下载失败: \(lastError)"
        }
    }

    func cancelFirmwareDownload() {
        firmwareDownloadTask?.cancel()
        firmwareDownloadState = nil
    }
}
