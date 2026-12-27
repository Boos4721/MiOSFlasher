import Foundation
import MiOSFlasherCore

/// 本机 .ntm 主题文件扫描/校验/导入/重命名/删除（自 AppModel.swift 纯移动拆分，行为不变）。
@MainActor
extension AppModel {
    // MARK: - Local theme files

    /// 后台扫描 Documents（含 Inbox）中的 .ntm，逐项校验并按 0.2 s 节流发布。
    func refreshLocalThemeFiles() {
        localThemeFileGeneration += 1
        let generation = localThemeFileGeneration
        localThemeFilePublishStep = 0
        localThemeFilesLoading = true
        let throttle = ListPublishThrottle()
        Task {
            let found = await Task.detached(priority: .utility) { () -> [ThemeFileEntry] in
                let urls = AppModel.themeFileURLs()
                var entries: [ThemeFileEntry] = []
                entries.reserveCapacity(urls.count)
                for (index, url) in urls.enumerated() {
                    entries.append(AppModel.probeThemeFile(url: url))
                    if throttle.shouldPublish(force: false) {
                        let snapshot = entries
                        let step = index + 1
                        Task { @MainActor [weak self] in
                            self?.applyThemeFileSnapshot(snapshot, generation: generation, step: step, final: false)
                        }
                    }
                }
                return entries
            }.value
            #if DEBUG
            if self.demoPinsLocalThemeFiles { return }
            #endif
            guard generation == self.localThemeFileGeneration else { return }
            self.applyThemeFileSnapshot(found, generation: generation, step: Int.max, final: true)
            self.log("本机主题文件已刷新: \(found.count) 个 .ntm")
        }
    }

    private func applyThemeFileSnapshot(_ entries: [ThemeFileEntry],
                                        generation: Int,
                                        step: Int,
                                        final: Bool) {
        #if DEBUG
        if demoPinsLocalThemeFiles { return }
        #endif
        guard generation == localThemeFileGeneration else { return }
        if !final && step < localThemeFilePublishStep { return }
        localThemeFilePublishStep = max(step, localThemeFilePublishStep)
        localThemeFiles = entries
        localThemeFilesLoading = !final
    }

    func replaceLocalThemeFile(_ entry: ThemeFileEntry, removing oldPath: String? = nil) {
        var updated = localThemeFiles
        if let oldPath = oldPath {
            updated.removeAll { $0.path == oldPath }
        }
        updated.removeAll { $0.path == entry.path }
        updated.append(entry)
        localThemeFiles = updated
    }

    nonisolated private static func themeFileRoots() -> [URL] {
        let fm = FileManager.default
        var roots: [URL] = []
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            roots.append(docs)
            let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
            if fm.fileExists(atPath: inbox.path) { roots.append(inbox) }
        }
        return roots
    }

    nonisolated private static func themeFileURLs() -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
        for root in themeFileRoots() {
            guard let items = try? fm.contentsOfDirectory(at: root,
                                                          includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in items where url.pathExtension.lowercased() == "ntm" {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                found.append(url.standardizedFileURL)
            }
        }
        found.sort { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        return found
    }

    nonisolated private static func isManagedThemeURL(_ url: URL) -> Bool {
        let parent = url.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().path
        return themeFileRoots().contains { root in
            root.standardizedFileURL.resolvingSymlinksInPath().path == parent
        }
    }

    /// 任意线程可调用：读取文件元信息与内容并在后台完成 `NtmPackage.validate`。
    nonisolated static func probeThemeFile(url: URL) -> ThemeFileEntry {
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey])
        let size = values?.fileSize ?? 0
        let modifiedAt = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
        let validation: NtmValidation
        if size > NtmPackage.maxBytes {
            validation = .invalid(reason: NtmValidation.oversizeReason)
        } else {
            do {
                let data = try Data(contentsOf: url)
                validation = NtmValidation.evaluate([UInt8](data))
            } catch {
                validation = .invalid(reason: FriendlyError.message(for: error, context: "读取主题文件"))
            }
        }
        return ThemeFileEntry(path: url.standardizedFileURL.path,
                              fileName: name,
                              size: size,
                              modifiedAt: modifiedAt,
                              validation: validation)
    }

    /// 后台执行：选择器/分享/AirDrop 传入的 .ntm 复制进 Documents（重名加时间戳后缀）；已在 Documents/Inbox 里的文件原地载入，不重复复制。
    nonisolated static func importThemeFile(from url: URL) -> ThemeImportOutcome {
        let originalName = url.lastPathComponent
        let isNtm = url.pathExtension.lowercased() == "ntm"
        switch readImportedFile(url: url, maxBytes: maxThemeImportBytes) {
        case .tooLarge(let size):
            return .tooLarge(size)
        case .failure(let detail):
            return .failure(detail)
        case .success(let file):
            let validation = NtmValidation.evaluate(file.data)
            guard isNtm else {
                return .success(ThemeImportResult(entry: nil,
                                                  name: originalName,
                                                  data: file.data,
                                                  validation: validation,
                                                  renamedFrom: nil,
                                                  copiedToDocuments: false))
            }
            if isManagedThemeURL(url) {
                let normalized = url.standardizedFileURL
                let entry = ThemeFileEntry(path: normalized.path,
                                           fileName: originalName,
                                           size: file.data.count,
                                           modifiedAt: file.modifiedAt,
                                           validation: validation)
                return .success(ThemeImportResult(entry: entry,
                                                  name: originalName,
                                                  data: file.data,
                                                  validation: validation,
                                                  renamedFrom: nil,
                                                  copiedToDocuments: false))
            }
            let fm = FileManager.default
            guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                return .failure("导入主题失败：找不到本机存储位置。请确认存储空间充足后重试")
            }
            var existing = Set(themeFileURLs().map { $0.lastPathComponent })
            var destName = ThemeFileNaming.uniqueImportFileName(original: originalName,
                                                                existing: existing,
                                                                date: Date())
            var destURL = docs.appendingPathComponent(destName)
            while fm.fileExists(atPath: destURL.path) {
                existing.insert(destName)
                destName = ThemeFileNaming.uniqueImportFileName(original: originalName,
                                                                existing: existing,
                                                                date: Date())
                destURL = docs.appendingPathComponent(destName)
            }
            do {
                try Data(file.data).write(to: destURL, options: .atomic)
                let modified = (try? destURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                let entry = ThemeFileEntry(path: destURL.standardizedFileURL.path,
                                           fileName: destName,
                                           size: file.data.count,
                                           modifiedAt: modified,
                                           validation: validation)
                return .success(ThemeImportResult(entry: entry,
                                                  name: destName,
                                                  data: file.data,
                                                  validation: validation,
                                                  renamedFrom: destName == originalName ? nil : originalName,
                                                  copiedToDocuments: true))
            } catch {
                return .failure(FriendlyError.message(for: error, context: "导入主题"))
            }
        }
    }

    /// 重新在后台校验并更新列表中的条目。
    func revalidateThemeFile(_ entry: ThemeFileEntry) async -> ThemeFileEntry {
        let updated = await Task.detached(priority: .userInitiated) {
            AppModel.probeThemeFile(url: entry.url)
        }.value
        replaceLocalThemeFile(updated)
        if updated.isValid, let info = updated.packageInfo {
            log("重新校验主题文件: \(updated.fileName) 有效 · \(info.displayLabel) · CRC \(info.crcLabel)")
        } else {
            log("[WARN] 重新校验主题文件: \(updated.fileName) 无效 · \(updated.failureReason ?? "未知原因")")
        }
        return updated
    }

    /// 重命名本机主题文件：纯校验在 Core 完成，文件系统改名为后台 I/O。
    func renameThemeFile(_ entry: ThemeFileEntry, to newName: String) {
        let existing = Set(localThemeFiles.map { $0.fileName })
        let validation = ThemeFileNaming.validateRename(newName,
                                                        currentFileName: entry.fileName,
                                                        existing: existing)
        guard let validName = validation.validName else {
            let message = validation.errorMessage ?? "文件名不合法"
            log("[ERR] 重命名失败: \(message)")
            notice = "重命名失败: \(message)"
            return
        }
        Task {
            let outcome: Result<ThemeFileEntry, FailureMessage> = await Task.detached(priority: .userInitiated) {
                let destURL = entry.url.deletingLastPathComponent().appendingPathComponent(validName)
                do {
                    let caseOnlyRename = validName.lowercased() == entry.fileName.lowercased()
                    guard caseOnlyRename || !FileManager.default.fileExists(atPath: destURL.path) else {
                        return .failure(FailureMessage(message: "已存在同名主题文件: \(validName)"))
                    }
                    try FileManager.default.moveItem(at: entry.url, to: destURL)
                    let renamed = ThemeFileEntry(path: destURL.standardizedFileURL.path,
                                                 fileName: validName,
                                                 size: entry.size,
                                                 modifiedAt: entry.modifiedAt,
                                                 validation: entry.validation)
                    return .success(renamed)
                } catch {
                    return .failure(FailureMessage(message: FriendlyError.message(for: error, context: "重命名主题")))
                }
            }.value
            switch outcome {
            case .success(let renamed):
                if self.importedThemePath == entry.path {
                    self.importedThemePath = renamed.path
                    self.importedThemeName = renamed.fileName
                }
                self.replaceLocalThemeFile(renamed, removing: entry.path)
                self.log("本机主题文件已重命名: \(entry.fileName) -> \(renamed.fileName)")
            case .failure(let failure):
                self.log("[ERR] 重命名失败: \(failure.message)")
                self.notice = "重命名失败: \(failure.message)"
            }
        }
    }

    func deleteThemeFile(_ entry: ThemeFileEntry) {
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                do {
                    try FileManager.default.removeItem(atPath: entry.path)
                    return nil
                } catch {
                    return FailureMessage(message: FriendlyError.message(for: error, context: "删除主题"))
                }
            }.value
            if let failure = failure {
                self.log("[ERR] 删除本机主题文件失败: \(failure.message)")
                self.notice = "删除失败: \(failure.message)"
                return
            }
            if self.importedThemePath == entry.path {
                self.importedThemeData = nil
                self.importedThemeName = nil
                self.importedThemePath = nil
            }
            self.localThemeFiles.removeAll { $0.path == entry.path }
            self.log("已删除本机主题文件: \(entry.fileName)")
        }
    }

}
