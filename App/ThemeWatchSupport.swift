import Foundation
import UIKit
import MiOSFlasherCore

/// 构建文件夹热重载（F2）所需的 App 侧存储。
///
/// 说明：iOS 沙盒不能直接监听 Mac 上的构建目录，因此 App 选择的「构建文件夹」
/// 实际是用户放进「文件」App（iCloud 云盘 / 我的 iPhone）的文件夹；Mac 侧把主题
/// 构建输出（或符号链接）放进该 iCloud 云盘文件夹即可同步到手机。
extension AppModel {
    static let watchPollInterval: TimeInterval = 1.5

    // MARK: - Public state

    var watchFolderConfigured: Bool { watchFolderName != nil }

    /// 选择新的构建文件夹（由 FolderPicker 回调）。
    func pickWatchFolder(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: .minimalBookmark,
                                                includingResourceValuesForKeys: nil,
                                                relativeTo: nil)
            let name = url.lastPathComponent.isEmpty ? "构建文件夹" : url.lastPathComponent
            watchPreferences.save(bookmark: bookmark, name: name)
            watchFolderName = name
            watchFolderURL = url
            watchState = WatchedFolderState(folderName: name)
            watchedThemes = []
            log("已选择热重载构建文件夹: \(name)")
            startWatching()
            refreshWatchedThemes(force: true)
        } catch {
            log("[ERR] 保存构建文件夹书签失败: \(error.localizedDescription)")
            notice = "无法保存文件夹访问权限: \(error.localizedDescription)"
        }
    }

    func clearWatchFolder() {
        stopWatching()
        watchPreferences.clear()
        watchFolderName = nil
        watchFolderURL = nil
        watchState = WatchedFolderState()
        watchedThemes = []
        log("已移除热重载构建文件夹")
    }

    /// 单次扫描构建文件夹（轮询与手动刷新共用）。
    func refreshWatchedThemes(force: Bool = false) {
        guard let url = watchFolderURL else {
            // 尝试从书签恢复。
            restoreWatchFolderIfNeeded()
            return
        }
        guard !watchScanInFlight else { return }
        watchScanInFlight = true
        let now = Date()
        Task {
            let items = await Task.detached(priority: .utility) { () -> [WatchedThemeScanItem] in
                AppModel.scanWatchFolder(url: url)
            }.value
            self.watchScanInFlight = false
            self.watchLastScanAt = now
            let changes = self.watchState.applyScan(items, now: now)
            self.watchedThemes = self.watchState.entries
            self.watchFolderAvailable = true
            for change in changes {
                let kind = change.isNewFile ? "新文件" : "已更新"
                self.log("构建文件夹\(kind): \(change.fileName)（\(FileSizeText.format(change.current.size))）")
                self.handleWatchedThemeChange(change)
            }
        }
    }

    // MARK: - Removed simulator source tracking

    /// 页面跳转时建立书签。
    func restoreWatchFolderIfNeeded() {
        guard let bookmark = watchPreferences.bookmarkData else { return }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: bookmark,
                              options: [.withoutUI],
                              relativeTo: nil,
                              bookmarkDataIsStale: &stale)
            watchFolderURL = url
            watchFolderName = watchPreferences.folderName ?? url.lastPathComponent
            watchState = WatchedFolderState(folderName: watchFolderName)
            if stale, let fresh = try? url.bookmarkData(options: .minimalBookmark,
                                                        includingResourceValuesForKeys: nil,
                                                        relativeTo: nil) {
                watchPreferences.save(bookmark: fresh, name: watchFolderName ?? url.lastPathComponent)
            }
            startWatching()
            refreshWatchedThemes(force: true)
        } catch {
            log("[WARN] 恢复热重载文件夹书签失败: \(error.localizedDescription)")
            watchFolderName = nil
            watchFolderURL = nil
        }
    }

    func startWatching() {
        guard watchFolderURL != nil else { return }
        watchTimer?.invalidate()
        watchTimer = Timer.scheduledTimer(withTimeInterval: AppModel.watchPollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard UIApplication.shared.applicationState == .active else { return }
                self.refreshWatchedThemes()
            }
        }
    }

    func stopWatching() {
        watchTimer?.invalidate()
        watchTimer = nil
    }

    // MARK: - Change -> simulator hot reload

    private func handleWatchedThemeChange(_ change: WatchedThemeChange) {
        guard WatchedFolderState.shouldReloadSimulator(change: change, openThemePath: openSimulatorPath) else {
            return
        }
        guard change.current.size <= AppModel.maxThemeImportBytes else {
            log("[WARN] 热重载跳过: \(change.fileName) 超过 1024 KB 上限")
            return
        }
        let url = URL(fileURLWithPath: change.path)
        Task {
            let data = await Task.detached(priority: .userInitiated) { () -> Data? in
                try? Data(contentsOf: url)
            }.value
            guard let data = data, !data.isEmpty else {
                self.log("[WARN] 热重载读取失败: \(change.fileName)")
                return
            }
            let validation = NtmValidation.evaluate([UInt8](data))
            guard validation.isValid else {
                self.log("[WARN] 热重载跳过: \(change.fileName) 校验失败（\(validation.failureReason ?? "未知")）")
                return
            }
            self.simulatorReload = SimulatorHotReload(title: change.fileName, data: data, at: Date())
            self.log("模拟器已热重载: \(change.fileName)（遥测状态保持不变）")
        }
    }

    // MARK: - Scanning (background)

    nonisolated static func scanWatchFolder(url: URL) -> [WatchedThemeScanItem] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let items = try? fm.contentsOfDirectory(at: url,
                                                      includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles]) else {
            return []
        }
        var results: [WatchedThemeScanItem] = []
        for item in items {
            let resolved = item.resolvingSymlinksInPath().standardizedFileURL
            guard resolved.pathExtension.lowercased() == "ntm" else { continue }
            let values = try? resolved.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            let size = values?.fileSize ?? 0
            let modifiedAt = values?.contentModificationDate ?? .distantPast
            let validation: NtmValidation
            let fingerprint: ThemeFileFingerprint
            if size > NtmPackage.maxBytes {
                validation = .invalid(reason: NtmValidation.oversizeReason)
                fingerprint = ThemeFileFingerprint(size: size, modifiedAt: modifiedAt, sha256: "oversize:\(size):\(modifiedAt.timeIntervalSince1970)")
            } else if let data = try? Data(contentsOf: resolved) {
                let bytes = [UInt8](data)
                validation = NtmValidation.evaluate(bytes)
                fingerprint = ThemeFileFingerprint.make(data: bytes, modifiedAt: modifiedAt)
            } else {
                validation = .invalid(reason: "读取失败")
                fingerprint = ThemeFileFingerprint(size: 0, modifiedAt: modifiedAt, sha256: "unreadable:\(item.lastPathComponent)")
            }
            results.append(WatchedThemeScanItem(path: item.standardizedFileURL.path,
                                                fileName: item.lastPathComponent,
                                                fingerprint: fingerprint,
                                                validation: validation))
        }
        return results
    }

    // MARK: - Open in simulator

    /// 从监听列表一键打开模拟器（保留来源路径用于热重载匹配）。
    func openSimulator(watched entry: WatchedThemeEntry, autoPlayTour: Bool = false) {
        openSimulator(file: entry.fileEntry, autoPlayTour: autoPlayTour)
    }
}
