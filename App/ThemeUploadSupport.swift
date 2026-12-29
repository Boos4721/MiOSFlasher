import Foundation
import MiOSFlasherCore

/// 演示视频导出与主题一键启用/上传/槽位选择删除（自 AppModel.swift 纯移动拆分，行为不变）。
@MainActor
extension AppModel {
    // MARK: - Tour MP4 export (F7) + 主题一键启用/上传/槽位

    func exportTourVideo(builtinTheme theme: BuiltinTheme) {
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            notice = "内置 \(theme.title) 主题缺失，无法导出演示视频。"
            return
        }
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard let data = data else {
                self.notice = "无法读取主题文件。"
                return
            }
            self.tourExportRequest = TourExportRequest(themeName: theme.title, data: data)
        }
    }

    func exportTourVideo(file entry: ThemeFileEntry) {
        let url = entry.url
        let name = entry.displayName
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard let data = data else {
                self.notice = "无法读取主题文件。"
                return
            }
            self.tourExportRequest = TourExportRequest(themeName: name, data: data)
        }
    }

    func closeTourExport() {
        tourExportRequest = nil
    }

    func startThemeOneTapBuiltin(_ theme: BuiltinTheme) {
        startThemeOneTap(source: .builtin(theme))
    }

    func startThemeOneTapFile(_ entry: ThemeFileEntry) {
        startThemeOneTap(source: .file(entry))
    }

    func startThemeOneTap(source: ThemeUploadSource) {
        if let reason = oneTapBlockedReason {
            themeFailed = true
            themeProgress = 0
            themeStage = "一键启用已拦截: \(reason)"
            notice = reason
            log("[ERR] 一键启用已拦截: \(reason)")
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "一键启用主题")
            self.themeFailed = true
            self.themeProgress = 0
            self.themeStage = "一键启用失败: \(reason)"
            return
        }
        let importedData = importedThemeData
        let importedName = importedThemeName
        themeBusy = true
        themeFailed = false
        themeProgress = 0
        themeStage = "一键启用: 正在准备主题包..."
        beginFlashGuard(.themeUpload)
        Task {
            let loadOutcome = await Task.detached(priority: .userInitiated) {
                AppModel.loadThemeSource(source, importedData: importedData, importedName: importedName)
            }.value
            let loaded: LoadedTheme
            switch loadOutcome {
            case .success(let value):
                loaded = value
            case .failure(let message):
                self.themeBusy = false
                self.endOperation(.theme)
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "一键启用失败: \(message)"
                self.log("[ERR] 一键启用失败: \(message)")
                self.finishFlashGuardFailure(.themeUpload, reason: message)
                return
            }
            if case .file(let entry) = source {
                self.importedThemeData = loaded.data
                self.importedThemeName = entry.fileName
                self.importedThemePath = entry.path
            }
            self.log("一键启用开始: \(loaded.info.displayLabel) | \(loaded.info.size) B | CRC \(loaded.info.crcLabel)")
            self.beginThemeJournal(kind: .themeOneTap, loaded: loaded, host: host)
            let data = loaded.data
            let outcome = await Task.detached(priority: .userInitiated) { () -> (ThemeOneTapOutcome, MthClient.Catalog?) in
                do {
                    let package = try NtmPackage.validate(data)
                    let client = try self.makeThemeClient(host: host)
                    defer { client.close() }
                    if let baseline = try? client.catalog() {
                        self.updateJournalBaseline(catalog: baseline)
                    }
                    let throttle = ProgressThrottle()
                    return client.enableOneTap(package: package, data: data, progress: { offset, total, message in
                        let percent = total > 0 ? offset * 100 / total : 0
                        let isStageMessage = !message.hasPrefix("已上传")
                        guard throttle.shouldEmit(percent: percent, force: isStageMessage) else { return }
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.themeProgress = total > 0 ? Double(offset) / Double(total) : 0
                            self.themeStage = message
                        }
                    }, eventHandler: { event in
                        self.handleThemeUploadEvent(event)
                    })
                } catch {
                    return (.failure(step: .upload, reason: FriendlyError.message(for: error, context: "上传主题")), nil)
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            if let catalog = outcome.1 {
                self.catalog = catalog
            }
            switch outcome.0 {
            case .success(let slot, let label):
                self.themeProgress = 1
                self.themeFailed = false
                self.themeStage = "一键启用成功: \(label) -> 槽位 #\(slot)"
                self.log("一键启用成功: \(label) -> 槽位 #\(slot)")
                self.finishJournalSuccess()
                self.finishFlashGuardSuccess(.themeUpload, detail: "\(label) -> 槽位 #\(slot)")
            case .uploadedButUnverified(let slot, let reason):
                self.themeFailed = true
                self.themeProgress = 1
                self.themeStage = reason
                let slotText = slot.map { "#\($0)" } ?? "未知"
                self.log("[WARN] 主题已上传但未确认启用 (槽位 \(slotText)): \(reason)")
                self.finishJournalFailure(reason)
                self.finishFlashGuardFailure(.themeUpload, reason: reason)
                self.reconcileOperationRecoveryIfNeeded()
            case .failure(let step, let reason):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "一键启用失败[\(step.title)]: \(reason)"
                self.log("[ERR] 一键启用失败[\(step.title)]: \(reason)")
                self.finishJournalFailure(reason)
                self.finishFlashGuardFailure(.themeUpload, reason: reason)
            }
        }
    }

    nonisolated private static func loadThemeSource(_ source: ThemeUploadSource,
                                                    importedData: [UInt8]?,
                                                    importedName: String?) -> ThemeLoadOutcome {
        do {
            let data: [UInt8]
            let label: String
            switch source {
            case .builtin(let theme):
                guard let url = effectiveBuiltinThemeURL(for: theme) else {
                    throw NinebotError.validation("内置 \(theme.title) 主题缺失，请改用本地主题导入")
                }
                data = [UInt8](try Data(contentsOf: url))
                label = theme.fileLabel
            case .imported:
                guard let data0 = importedData, let name = importedName else {
                    throw NinebotError.validation("请先选择本地 .ntm 主题包")
                }
                data = data0
                label = name
            case .file(let entry):
                guard FileManager.default.fileExists(atPath: entry.path) else {
                    throw NinebotError.validation("本机主题文件不存在: \(entry.fileName)")
                }
                if let values = try? entry.url.resourceValues(forKeys: [.fileSizeKey]),
                   let size = values.fileSize, size > maxThemeImportBytes {
                    throw NinebotError.validation("主题包超过 1024 KB (1 MB) 上限")
                }
                let bytes = [UInt8](try Data(contentsOf: entry.url))
                guard bytes.count <= maxThemeImportBytes else {
                    throw NinebotError.validation("主题包超过 1024 KB (1 MB) 上限")
                }
                data = bytes
                label = entry.fileName
            }
            let package = try NtmPackage.validate(data)
            return .success(LoadedTheme(data: data, label: label, info: ThemePackageInfo(package: package)))
        } catch {
            return .failure(FriendlyError.message(for: error, context: "加载主题包"))
        }
    }

    func startThemeUpload(source: ThemeUploadSource) {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "上传主题")
            self.themeFailed = true
            self.themeProgress = 0
            self.themeStage = "主题上传失败: \(reason)"
            return
        }
        let importedData = importedThemeData
        let importedName = importedThemeName
        themeBusy = true
        themeFailed = false
        themeProgress = 0
        themeStage = "正在准备主题包..."
        beginFlashGuard(.themeUpload)
        Task {
            let loadOutcome = await Task.detached(priority: .userInitiated) {
                AppModel.loadThemeSource(source, importedData: importedData, importedName: importedName)
            }.value
            let loaded: LoadedTheme
            switch loadOutcome {
            case .success(let value):
                loaded = value
            case .failure(let message):
                self.themeBusy = false
                self.endOperation(.theme)
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "主题上传失败: \(message)"
                self.log("[ERR] 主题上传失败: \(message)")
                self.finishFlashGuardFailure(.themeUpload, reason: message)
                return
            }
            if case .file(let entry) = source {
                self.importedThemeData = loaded.data
                self.importedThemeName = entry.fileName
                self.importedThemePath = entry.path
            }
            self.log("主题包校验通过: \(loaded.info.displayLabel) | \(loaded.info.size) B | CRC \(loaded.info.crcLabel)")
            self.beginThemeJournal(kind: .themeUpload, loaded: loaded, host: host)
            let data = loaded.data
            let label = loaded.label
            let outcome = await Task.detached(priority: .userInitiated) { () -> ThemeUploadOutcome in
                do {
                    let package = try NtmPackage.validate(data)
                    let client = try self.makeThemeClient(host: host)
                    if let baseline = try? client.catalog() {
                        self.updateJournalBaseline(catalog: baseline)
                    }
                    let throttle = ProgressThrottle()
                    let slot = try client.upload(package, data: data, autoActivate: true, progress: { offset, total, message in
                        let percent = total > 0 ? offset * 100 / total : 0
                        let isStageMessage = !message.hasPrefix("已上传")
                        guard throttle.shouldEmit(percent: percent, force: isStageMessage) else { return }
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.themeProgress = total > 0 ? Double(offset) / Double(total) : 0
                            self.themeStage = "\(message)"
                        }
                        self.updateJournalProgress(offset: offset, total: total)
                    }, eventHandler: { event in
                        self.handleThemeUploadEvent(event)
                    })
                    let catalog = try client.catalog()
                    client.close()
                    let matched = catalog.slots.contains { $0.used && $0.slot == slot && $0.crc32 == package.fullCrc32 }
                    return ThemeUploadOutcome(label: label, slot: slot, catalog: catalog, matched: matched, error: nil)
                } catch {
                    return ThemeUploadOutcome(label: "", slot: -1, catalog: nil, matched: false, error: FriendlyError.message(for: error, context: "上传主题"))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            if let error = outcome.error {
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "主题上传失败: \(error)"
                self.log("[ERR] 主题上传失败: \(error)")
                self.finishJournalFailure(error)
                self.finishFlashGuardFailure(.themeUpload, reason: error)
            } else if let catalog = outcome.catalog {
                self.themeProgress = 1
                self.catalog = catalog
                if catalog.activeSlot != outcome.slot || !outcome.matched {
                    self.themeFailed = true
                    self.themeStage = "主题已上传，但还没确认启用成功：请刷新目录查看当前主题，必要时手动切换"
                    self.finishJournalFailure("主题已上传，但还没确认启用成功")
                    self.finishFlashGuardFailure(.themeUpload,
                                                 reason: "主题已上传，但还没确认启用成功：请刷新目录查看当前主题，必要时手动切换")
                    self.reconcileOperationRecoveryIfNeeded()
                } else {
                    self.themeFailed = false
                    self.themeStage = "主题切换成功: \(outcome.label) -> 槽位 #\(outcome.slot)"
                    self.log("主题上传完成: \(outcome.label) -> 槽位 #\(outcome.slot)")
                    self.finishJournalSuccess()
                    self.finishFlashGuardSuccess(.themeUpload, detail: "\(outcome.label) -> 槽位 #\(outcome.slot)")
                }
            }
        }
    }

    func selectSlot(_ slot: Int) {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy, let catalog = catalog else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "切换主题")
            self.themeFailed = true
            self.themeStage = "切换失败: \(reason)"
            return
        }
        let target = catalog.slots.first { $0.slot == slot }
        let expectedSeq = catalog.seq
        let expectedCrc = target?.crc32 ?? 0
        themeBusy = true
        themeFailed = false
        themeStage = "正在切换主题 -> 槽位 #\(slot) ..."
        Task {
            let outcome: Result<MthClient.SelectResult, FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let result = try client.select(slot: slot,
                                                   expectedSeq: expectedSeq,
                                                   expectedCrc: expectedCrc,
                                                   enforceIdentity: true)
                    client.close()
                    return .success(result)
                } catch {
                    return .failure(FailureMessage(message: FriendlyError.message(for: error, context: "切换车机主题槽位")))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let result):
                self.themeFailed = result.activeSlot != slot
                self.themeStage = result.activeSlot == slot
                    ? "主题切换成功: 槽位 #\(slot)"
                    : "切换还没生效：请刷新目录确认当前主题，必要时再切换一次"
                self.log("切换槽位 #\(slot) -> 激活 #\(result.activeSlot)")
                self.refreshCatalog()
            case .failure(let failure):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "切换失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }

    func selectBuiltinTheme() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy, let catalog = catalog else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "切回内置主题")
            self.themeFailed = true
            self.themeStage = "切回内置失败: \(reason)"
            return
        }
        let expectedSeq = catalog.seq
        themeBusy = true
        themeFailed = false
        themeStage = "正在切回内置主题..."
        Task {
            let outcome: Result<MthClient.SelectResult, FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let result = try client.select(slot: MthClient.builtinSlot,
                                                   expectedSeq: expectedSeq,
                                                   expectedCrc: 0,
                                                   enforceIdentity: false)
                    client.close()
                    return .success(result)
                } catch {
                    return .failure(FailureMessage(message: FriendlyError.message(for: error, context: "启用内置主题")))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let result):
                let switched = result.activeSlot == MthClient.builtinSlot
                self.themeFailed = !switched
                self.themeStage = switched
                    ? "主题切换成功: 已切回内置主题"
                    : "切换还没生效：请刷新目录确认当前主题，必要时再切换一次"
                let activeLabel = switched ? "内置" : "#\(result.activeSlot)"
                self.log("切回内置主题 -> 激活 \(activeLabel)")
                self.refreshCatalog()
            case .failure(let failure):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "切回内置失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }

    func deleteSlot(_ slot: Int) {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy, let catalog = catalog else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "删除槽位")
            self.themeFailed = true
            self.themeStage = "删除失败: \(reason)"
            return
        }
        let target = catalog.slots.first { $0.slot == slot }
        let expectedSeq = catalog.seq
        let expectedCrc = target?.crc32 ?? 0
        themeBusy = true
        themeFailed = false
        themeStage = "正在删除槽位 #\(slot) ..."
        Task {
            let failure: FailureMessage? = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    try client.delete(slot: slot,
                                      expectedSeq: expectedSeq,
                                      expectedCrc: expectedCrc,
                                      enforceIdentity: true)
                    client.close()
                    return nil
                } catch {
                    return FailureMessage(message: FriendlyError.message(for: error, context: "删除车机主题槽位"))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            if let failure = failure {
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "删除失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            } else {
                self.themeStage = "已删除外部主题: 槽位 #\(slot)"
                self.log("删除槽位 #\(slot)")
                self.refreshCatalog()
            }
        }
    }

    func clearSavedKeys() {
        keyStore.clearAll()
        refreshLocalKeyState()
        log("已清除本机保存的配对密钥")
        if identity != nil, !authenticated {
            statusText = "已清除本机配对密钥，请点击「临时配对」并按车把键确认"
            statusColor = Palette.amber
        }
    }

}
