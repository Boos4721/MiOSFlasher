import Foundation
import MiOSFlasherCore

/// 固件版本列表下载状态（降级回退到旧版本，如 v1.6.2）。
enum FirmwareDownloadState: Equatable {
    case downloading(tag: String, route: AppDownloadRoute)
    case failed(tag: String, message: String)
    case done(tag: String)
}

extension AppModel {
    /// 经代理线路下载指定版本固件（首选线路与应用更新相同，失败依次回退），
    /// 校验大小与 D2X5 结构后载入为自定义固件，刷写走现有校验/强警告流程。
    func downloadFirmware(_ entry: FirmwareCatalogEntry) {
        guard firmwareDownloadTask == nil, !flashing else { return }
        let preferred = appUpdateRoute
        firmwareDownloadState = .downloading(tag: entry.tag, route: preferred)
        log("[固件] 开始下载 \(entry.assetName)（\(entry.size) B，首选线路 \(preferred.title)，失败将依次回退）")
        firmwareDownloadTask = Task { @MainActor [weak self] in
            defer { self?.firmwareDownloadTask = nil }
            var lastError = "无可用线路"
            for route in AppDownloadRoute.fallbackOrder(preferred: preferred) {
                guard let self, !Task.isCancelled else { return }
                self.firmwareDownloadState = .downloading(tag: entry.tag, route: route)
                do {
                    var request = URLRequest(url: entry.url(route: route))
                    request.timeoutInterval = 120
                    let (data, response) = try await URLSession.shared.data(for: request)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        throw NinebotError.validation("HTTP \(http.statusCode)")
                    }
                    let bytes = [UInt8](data)
                    guard bytes.count == entry.size else {
                        throw NinebotError.validation("大小不匹配: \(bytes.count) != \(entry.size)")
                    }
                    _ = try FirmwareValidator.validate(bytes)
                    self.importedFirmwareData = bytes
                    self.importedFirmwareName = entry.assetName
                    self.importedFirmwareStamp = "download|\(entry.tag)|\(bytes.count)"
                    self.firmwareChoice = .custom
                    self.firmwareDownloadState = .done(tag: entry.tag)
                    let downgrade = entry.isDowngrade
                        ? "注意：这是降级回退（内置为 v\(FirmwareCatalog.bundledVersion)），旧固件缺少新寄存器（EXT199 等），新主题部分功能会回退。"
                        : ""
                    let message = "已下载并载入固件 \(entry.tag)（\(bytes.count) B，线路 \(route.title)）。\(downgrade)刷写前请点「校验固件包」。"
                    self.log("[固件] \(message)")
                    self.notice = message
                    return
                } catch is CancellationError {
                    self.firmwareDownloadState = nil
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
