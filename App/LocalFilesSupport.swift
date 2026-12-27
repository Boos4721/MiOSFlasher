import Foundation
import MiOSFlasherCore

/// 本机文件管理与版本号派生（自 AppModel.swift 纯移动拆分，行为不变）。
@MainActor
extension AppModel {
    // MARK: - Local files

    /// App 营销版本（Info.plist CFBundleShortVersionString），界面版本号一律从这里派生。
    nonisolated static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// App 构建号（Info.plist CFBundleVersion），更新比较以它为准。
    nonisolated static var appBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// 上游固件版本标签（如上游 release 名），从 assets.json 派生，禁止硬编码版本号。
    nonisolated static var firmwareReleaseLabel: String {
        bundledAssetsManifest?.upstream.release ?? "（版本未知）"
    }

    /// 界面上显示的构建号，用来确认手机上装的是哪一版。
    var buildLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "build \(version)"
    }


    /// 扫描 App 自己的 Documents（含 Inbox）目录，列出可直接导入的 .bin / .ntm。
    func refreshLocalFiles() {
        Task {
            let found = await Task.detached(priority: .utility) {
                AppModel.listLocalFiles()
            }.value
            self.localFiles = found
            self.log("本机文件目录已刷新: \(found.count) 个可用文件 (.bin/.ntm)")
        }
    }

    nonisolated private static func listLocalFiles() -> [LocalFile] {
        let fm = FileManager.default
        var roots: [URL] = []
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            roots.append(docs)
            let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
            if fm.fileExists(atPath: inbox.path) { roots.append(inbox) }
        }
        var found: [LocalFile] = []
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in items {
                let ext = url.pathExtension.lowercased()
                guard ext == "bin" || ext == "ntm" else { continue }
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                found.append(LocalFile(path: url.path,
                                       url: url,
                                       name: url.lastPathComponent,
                                       size: values.fileSize ?? 0))
            }
        }
        found.sort { $0.name.lowercased() < $1.name.lowercased() }
        return found
    }

    func importLocalFile(_ file: LocalFile, asTheme: Bool) {
        if asTheme {
            pickThemeFile(url: file.url)
        } else {
            pickFirmwareFile(url: file.url)
        }
    }

    /// build62 删除本机文件（Documents/Inbox 内的 .bin/.ntm）：此前 bin列表只有导入入口、无删除入口。
    func deleteLocalFile(_ file: LocalFile) {
        guard !flashing, !themeBusy else {
            notice = "刷机/主题传输进行中，不能删除本机文件"
            return
        }
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return FailureMessage(message: "找不到本机文件目录：请重启 App 后重试")
                }
                let target = file.url.standardizedFileURL
                let root = docs.standardizedFileURL.path + "/"
                guard target.path.hasPrefix(root),
                      ["bin", "ntm"].contains(target.pathExtension.lowercased()) else {
                    return FailureMessage(message: "只能删除 App 本机目录内的 .bin/.ntm 文件")
                }
                do {
                    try fm.removeItem(at: target)
                    return nil
                } catch {
                    return FailureMessage(message: FriendlyError.message(for: error, context: "删除文件"))
                }
            }.value
            if let failure {
                self.log("[ERR] 删除本机文件失败: \(file.name) - \(failure.message)")
                self.notice = "删除失败: \(failure.message)"
                return
            }
            self.localFiles.removeAll { $0.path == file.path }
            self.localThemeFiles.removeAll { $0.path == file.path }
            if let stamp = self.importedFirmwareStamp, stamp.hasPrefix(file.path + "|") {
                self.importedFirmwareData = nil
                self.importedFirmwareName = nil
                self.importedFirmwareStamp = nil
                self.forceFlashEnabled = false
                self.confirmedForceFlashCacheKey = nil
            }
            if self.importedThemePath == file.path {
                self.importedThemeData = nil
                self.importedThemeName = nil
                self.importedThemePath = nil
            }
            self.log("已删除本机文件: \(file.name)")
            self.notice = "已删除 \(file.name)"
        }
    }

    /// build62 重命名本机文件（管理本地固件/主题）：保留扩展名，禁止路径分隔符与重名；已载入文件同步更新名称/路径标记。
    func renameLocalFile(_ file: LocalFile, to newBaseName: String) {
        guard !flashing, !themeBusy else {
            notice = "刷机/主题传输进行中，不能重命名本机文件"
            return
        }
        let base = newBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !base.contains("/"), !base.contains("\\"), base != ".", base != ".." else {
            notice = "文件名不能包含 / 或 \\，也不能是空的，请改个名字"
            return
        }
        let ext = file.url.pathExtension
        let dest = file.url.deletingLastPathComponent()
            .appendingPathComponent(base).appendingPathExtension(ext)
        guard dest.path != file.path else { return }
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return FailureMessage(message: "找不到本机文件目录：请重启 App 后重试")
                }
                let root = docs.standardizedFileURL.path + "/"
                guard file.url.standardizedFileURL.path.hasPrefix(root),
                      dest.standardizedFileURL.path.hasPrefix(root) else {
                    return FailureMessage(message: "只能管理 App 本机目录内的文件")
                }
                guard !fm.fileExists(atPath: dest.path) else {
                    return FailureMessage(message: "已存在同名文件")
                }
                do { try fm.moveItem(at: file.url, to: dest); return nil }
                catch { return FailureMessage(message: FriendlyError.message(for: error, context: "重命名文件")) }
            }.value
            if let failure {
                self.notice = "重命名失败: \(failure.message)"
                self.log("[ERR] 重命名本机文件失败: \(file.name) - \(failure.message)")
                return
            }
            if let stamp = self.importedFirmwareStamp, stamp.hasPrefix(file.path + "|") {
                self.importedFirmwareName = dest.lastPathComponent
                self.importedFirmwareStamp = dest.path + String(stamp.dropFirst(file.path.count))
                self.confirmedForceFlashCacheKey = nil
            }
            if self.importedThemePath == file.path {
                self.importedThemeName = dest.lastPathComponent
                self.importedThemePath = dest.path
            }
            self.log("已重命名本机文件: \(file.name) -> \(dest.lastPathComponent)")
            self.notice = "已重命名为 \(dest.lastPathComponent)"
            self.refreshLocalFiles()
        }
    }

}
