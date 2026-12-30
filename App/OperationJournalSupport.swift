import Foundation
import MiOSFlasherCore

/// App-layer store for the write-ahead operation journal (build72).
/// Single active journal + staged package copy under Application Support,
/// excluded from backup. Never stores a full serial, Wi-Fi password or
/// pairing key (see OperationJournal in Core).
enum OperationJournalStore {
    private static let lock = NSLock()

    static var rootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MiOSFlasher/OperationJournal", isDirectory: true)
    }

    private static var journalURL: URL { rootDirectory.appendingPathComponent("journal.json") }
    private static var stagedURL: URL { rootDirectory.appendingPathComponent("package.bin") }

    static func load() -> OperationJournal? {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: journalURL) else { return nil }
        return try? JSONDecoder().decode(OperationJournal.self, from: data)
    }

    @discardableResult
    static func save(_ journal: OperationJournal) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return saveLocked(journal)
    }

    private static func saveLocked(_ journal: OperationJournal) -> Bool {
        do {
            try FileManager.default.createDirectory(at: rootDirectory,
                                                    withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var dir = rootDirectory
            try? dir.setResourceValues(values)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(journal).write(to: journalURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Load-modify-save under one lock; used by background event callbacks.
    static func update(_ transform: (inout OperationJournal) -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: journalURL),
              var journal = try? JSONDecoder().decode(OperationJournal.self, from: data)
        else { return }
        transform(&journal)
        journal.updatedAt = Date()
        _ = saveLocked(journal)
    }

    /// Stage a package copy so recovery can restart with the exact same
    /// bytes even if the original import is gone. Returns the journal
    /// packageSource value, or nil when staging failed.
    static func stage(data: [UInt8]) -> String? {
        lock.lock(); defer { lock.unlock() }
        do {
            try FileManager.default.createDirectory(at: rootDirectory,
                                                    withIntermediateDirectories: true)
            try Data(data).write(to: stagedURL, options: .atomic)
            return "staged:package.bin"
        } catch {
            return nil
        }
    }

    static func stagedData() -> [UInt8]? {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: stagedURL) else { return nil }
        return [UInt8](data)
    }

    static func clear() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: rootDirectory)
    }
}

@MainActor
extension AppModel {
    // MARK: - Identity helpers

    nonisolated static func serialFingerprint(_ serial: String) -> String {
        Hex.encode(SHA256Hash.hash(Array("mios-journal-v1|\(serial)".utf8)))
    }

    private var journalIdentityFields: (masked: String?, fingerprint: String?) {
        guard let identity else { return (nil, nil) }
        return (VehicleStatusBuilder.maskedSerial(identity.serial),
                Self.serialFingerprint(identity.serial))
    }

    // MARK: - Launch / lifecycle

    func loadOperationRecoveryOnLaunch() {
        guard let journal = OperationJournalStore.load() else { return }
        if journal.phase == .done {
            OperationJournalStore.clear()
            return
        }
        recoveryJournal = journal
        recoveryDecision = nil
        recoveryMessage = "上次\(journal.kind.title)（\(journal.packageLabel)）被中断，已保存断点记录。连接同一辆车后会自动只读核对车机状态；核对前不会自动写入，继续前需要你确认。"
        log("[恢复] 发现未完成操作记录: \(journal.kind.title) \(journal.packageLabel) 阶段=\(journal.phase.rawValue)")
    }

    func dismissRecoveryMessage() {
        if recoveryJournal == nil {
            recoveryMessage = nil
            recoveryDecision = nil
        }
    }

    func abandonOperationRecovery() {
        OperationJournalStore.clear()
        recoveryJournal = nil
        recoveryDecision = nil
        recoveryMessage = "已放弃上次中断操作的断点记录。车机当前状态请以目录/版本核对为准。"
        log("[恢复] 用户放弃中断操作记录")
    }

    func acknowledgeResetSentRecovery() {
        OperationJournalStore.clear()
        recoveryJournal = nil
        recoveryDecision = nil
        recoveryMessage = "已清除刷写记录。注意：版本显示正常不能单独证明新固件已写入，请以仪表实际界面与功能为准。"
        log("[恢复] 用户确认仪表状态后清除 RESET 记录")
    }

    // MARK: - Journal creation (write-ahead, before dangerous commands)

    @discardableResult
    func beginThemeJournal(kind: OperationJournal.Kind,
                           loaded: LoadedTheme,
                           host: String) -> Bool {
        let identityFields = journalIdentityFields
        let source = OperationJournalStore.stage(data: loaded.data) ?? "staged:package.bin"
        var journal = OperationJournal(
            kind: kind,
            maskedSerial: identityFields.masked,
            serialFingerprint: identityFields.fingerprint,
            tftVersionRawAtStart: tftVersionRaw,
            host: host, port: 16869,
            packageLabel: loaded.label,
            packageSource: source,
            slug: loaded.info.slug,
            totalBytes: loaded.data.count,
            crc32: loaded.info.fullCrc32,
            baselineCatalogSeq: catalog?.seq,
            baselineActiveSlot: catalog?.activeSlot,
            baselineSlotDigest: catalog.map { Self.slotDigest($0) })
        if let existing = OperationJournalStore.load(),
           existing.crc32 == journal.crc32, existing.totalBytes == journal.totalBytes {
            journal.attemptCount = existing.attemptCount + 1
        }
        let saved = OperationJournalStore.save(journal)
        if saved {
            recoveryJournal = nil
            recoveryDecision = nil
            recoveryMessage = nil
            log("[恢复] 已落盘主题操作记录: \(loaded.label) CRC \(loaded.info.crcLabel)")
        } else {
            log("[WARN] 主题操作记录落盘失败，被杀后将无法自动核对")
        }
        return saved
    }

    @discardableResult
    func beginFirmwareJournal(validated: ValidatedFirmware,
                              choice: FirmwareChoice,
                              host: String,
                              port: UInt16,
                              transport: TftFlashTransport = .wifi) -> Bool {
        let identityFields = journalIdentityFields
        let source: String
        switch choice {
        case .mios: source = "builtin:mios"
        case .stock: source = "builtin:stock"
        case .custom:
            source = OperationJournalStore.stage(data: validated.data) ?? "staged:package.bin"
        }
        var journal = OperationJournal(
            kind: pipelineActive ? .firmwarePipeline : .firmwareManual,
            phase: .awaitingConfirm,
            maskedSerial: identityFields.masked,
            serialFingerprint: identityFields.fingerprint,
            tftVersionRawAtStart: tftVersionRaw,
            host: host, port: Int(port),
            flashTransport: transport,
            packageLabel: validated.label,
            packageSource: source,
            totalBytes: validated.data.count,
            md5Hex: Hex.encode(validated.info.md5),
            isForced: validated.info.isForced,
            isNonstandard: !validated.info.isForced && !validated.info.isStandardFirmwareVersion)
        if let existing = OperationJournalStore.load(),
           existing.md5Hex == journal.md5Hex, existing.totalBytes == journal.totalBytes {
            journal.attemptCount = existing.attemptCount + 1
        }
        let saved = OperationJournalStore.save(journal)
        if saved {
            recoveryJournal = nil
            recoveryDecision = nil
            recoveryMessage = nil
            log("[恢复] 已落盘刷写操作记录: \(validated.label) \(validated.data.count) B")
        } else {
            log("[WARN] 刷写操作记录落盘失败，被杀后将无法自动核对")
        }
        return saved
    }

    nonisolated static func slotDigest(_ catalog: MthClient.Catalog) -> String {
        OperationJournal.slotDigest(catalog.slots.map {
            (slot: $0.slot, used: $0.used, size: $0.size, crc32: $0.crc32, slug: $0.slug)
        })
    }

    /// Refresh the baseline from a fresh read-only catalog read taken just
    /// before the operation's first write.
    nonisolated func updateJournalBaseline(catalog: MthClient.Catalog) {
        OperationJournalStore.update { journal in
            journal.baselineCatalogSeq = catalog.seq
            journal.baselineActiveSlot = catalog.activeSlot
            journal.baselineSlotDigest = Self.slotDigest(catalog)
        }
    }

    // MARK: - Event wiring

    nonisolated func handleThemeUploadEvent(_ event: MthClient.UploadEvent) {
        OperationJournalStore.update { journal in
            switch event {
            case .switchingToBuiltin:
                journal.enter(.switchingToBuiltin)
            case .uploading:
                journal.enter(.uploading)
            case .beginAssigned(let slot):
                journal.assignedSlot = slot
                journal.enter(.uploading)
            case .committing(let slot):
                journal.assignedSlot = slot
                journal.enter(.committing)
            case .committed(let slot):
                journal.assignedSlot = slot
                journal.enter(.uploadedPendingActivate)
            case .activating(let slot):
                journal.assignedSlot = slot
                journal.enter(.activating)
            case .verifying:
                journal.enter(.verifying)
            }
        }
    }

    nonisolated func handleFirmwareEvent(_ event: TftOtaSession.Event) {
        OperationJournalStore.update { journal in
            switch event {
            case .beginSent:
                journal.enter(.beginSent)
            case .beginAcknowledged(let resumeIndex, let totalPackets):
                journal.resumeIndexAtBegin = resumeIndex
                journal.progressOffset = resumeIndex * TftOtaSession.chunkSize
                journal.progressTotal = totalPackets * TftOtaSession.chunkSize
                journal.enter(.transferring)
            case .transferring(let packetIndex, let totalPackets):
                journal.progressOffset = packetIndex * TftOtaSession.chunkSize
                journal.progressTotal = totalPackets * TftOtaSession.chunkSize
                if journal.phase != .transferring { journal.enter(.transferring) }
            case .crcSent:
                journal.enter(.crcSent)
            case .resetSent:
                journal.enter(.resetSent)
            }
        }
    }

    nonisolated func updateJournalProgress(offset: Int, total: Int) {
        OperationJournalStore.update { journal in
            journal.progressOffset = offset
            journal.progressTotal = total
        }
    }

    // MARK: - Terminal handling

    func finishJournalSuccess() {
        OperationJournalStore.clear()
        recoveryJournal = nil
        recoveryDecision = nil
        recoveryMessage = nil
    }

    /// Failure/unknown keeps the journal for read-only reconciliation.
    func finishJournalFailure(_ message: String) {
        OperationJournalStore.update { journal in
            journal.lastError = message
            if journal.phase != .resetSent && journal.phase != .crcSent {
                journal.enter(.failed)
            }
        }
        if let journal = OperationJournalStore.load() {
            recoveryJournal = journal
            recoveryDecision = nil
            recoveryMessage = "上次\(journal.kind.title)未确认完成，已保存断点记录。连接同一辆车后会自动只读核对；不会自动重写，继续前需要你确认。"
        }
    }

    // MARK: - Reconciliation (read-only)

    func reconcileOperationRecoveryIfNeeded() {
        guard let journal = recoveryJournal ?? OperationJournalStore.load(),
              !recoveryChecking, !themeBusy, !flashing, operation == .idle
        else { return }
        recoveryJournal = journal
        let identityMatches: Bool?
        if let fingerprint = journal.serialFingerprint {
            identityMatches = identity.map { Self.serialFingerprint($0.serial) == fingerprint }
        } else {
            identityMatches = nil
        }
        // With a recorded fingerprint, wait for BLE identity before trusting
        // any catalog read.
        if journal.serialFingerprint != nil, identity == nil {
            recoveryDecision = OperationRecovery.decide(
                journal: journal,
                snapshot: .init(identityMatches: nil),
                catalogReadable: false)
            recoveryMessage = "上次\(journal.kind.title)（\(journal.packageLabel)）被中断。请先连接并认证同一辆车，再自动只读核对；核对前不会自动写入。"
            return
        }
        recoveryChecking = true
        Task {
            defer { self.recoveryChecking = false }
            if journal.kind.isTheme {
                await self.reconcileThemeRecovery(journal: journal,
                                                  identityMatches: identityMatches)
            } else {
                self.reconcileFirmwareRecovery(journal: journal,
                                               identityMatches: identityMatches)
            }
        }
    }

    private func reconcileThemeRecovery(journal: OperationJournal,
                                        identityMatches: Bool?) async {
        let host = journal.host
        let outcome: Result<MthClient.Catalog, FailureMessage> =
            await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let catalog = try client.catalog()
                    client.close()
                    return .success(catalog)
                } catch {
                    return .failure(FailureMessage(
                        message: FriendlyError.message(for: error, context: "核对车机主题目录")))
                }
            }.value
        switch outcome {
        case .success(let catalog):
            self.catalog = catalog
            let snapshot = OperationRecoverySnapshot(
                identityMatches: identityMatches,
                catalogActiveSlot: catalog.activeSlot,
                catalogSlots: catalog.slots.map {
                    .init(slot: $0.slot, used: $0.used, size: $0.size,
                          crc32: $0.crc32, slug: $0.slug)
                },
                tftVersionRaw: tftVersionRaw,
                packageAvailable: Self.themePackageAvailable(journal))
            applyRecoveryDecision(
                OperationRecovery.decide(journal: journal, snapshot: snapshot,
                                         catalogReadable: true),
                journal: journal)
        case .failure(let failure):
            let snapshot = OperationRecoverySnapshot(
                identityMatches: identityMatches,
                tftVersionRaw: tftVersionRaw,
                packageAvailable: Self.themePackageAvailable(journal))
            let decision = OperationRecovery.decide(
                journal: journal, snapshot: snapshot, catalogReadable: false)
            recoveryDecision = decision
            recoveryMessage = "暂时读不到车机主题目录（\(failure.message)），无法确认上次上传是否已写入。连接车机热点后点「重新核对」，不要重复上传。"
            log("[恢复] 主题目录核对失败: \(failure.message)")
        }
    }

    private func reconcileFirmwareRecovery(journal: OperationJournal,
                                           identityMatches: Bool?) {
        let snapshot = OperationRecoverySnapshot(
            identityMatches: identityMatches,
            tftVersionRaw: tftVersionRaw,
            packageAvailable: Self.firmwarePackageAvailable(journal))
        applyRecoveryDecision(
            OperationRecovery.decide(journal: journal, snapshot: snapshot,
                                     catalogReadable: false),
            journal: journal)
    }

    private func applyRecoveryDecision(_ decision: OperationRecoveryDecision,
                                       journal: OperationJournal) {
        recoveryDecision = decision
        switch decision {
        case .themeCompleted(let slot):
            OperationJournalStore.clear()
            recoveryJournal = nil
            recoveryMessage = "已核对车机目录：上次主题已写入并启用（槽位 #\(slot)，CRC 一致），无需重新上传。"
            themeStage = "主题传输状态: 已核对启用槽位 #\(slot)"
            log("[恢复] 主题已写入并启用 slot=\(slot)，清除记录")
        case .themeUploadedPendingActivate(let slot):
            recoveryMessage = "已核对车机目录：主题已写入槽位 #\(slot)（CRC 一致）但尚未启用。点「启用该槽位」即可，不用重新上传。"
            log("[恢复] 主题已写入待启用 slot=\(slot)")
        case .themeNotWritten:
            recoveryMessage = "已核对车机目录：上次主题未写入车机。确认连接的是同一辆车、保持通电不锁屏后，点「重新上传同一主题」整包重传。"
            log("[恢复] 主题未写入，可整包重传")
        case .firmwareMayResume:
            recoveryMessage = "上次刷写在传输阶段中断，RESET 尚未发送。点「恢复同一固件包」后请重新核对车辆、保持通电不锁屏并完成确认，再手动开始刷机；车机会以 BEGIN 断点索引续传。不会自动刷写。"
            log("[恢复] 固件可由用户确认后续传")
        case .firmwareResetSentObserveOnly:
            recoveryMessage = "上次刷写已发送 RESET，仪表应已重启进入刷写/校验。不要断电，确认仪表界面正常后再清除记录；版本显示正常不能单独证明新固件已写入。"
            log("[恢复] RESET 已发送，仅观察核对")
        case .unknown(let reason), .needsManualConfirmation(let reason):
            recoveryMessage = reason
            log("[恢复] 状态需人工确认: \(reason)")
        }
    }

    nonisolated static func themePackageAvailable(_ journal: OperationJournal) -> Bool {
        guard let data = OperationJournalStore.stagedData(),
              data.count == journal.totalBytes else { return false }
        if let crc = journal.crc32, CRC32.checksum(data) != crc { return false }
        return true
    }

    nonisolated static func firmwarePackageAvailable(_ journal: OperationJournal) -> Bool {
        if journal.packageSource.hasPrefix("builtin:") { return true }
        guard let data = OperationJournalStore.stagedData(),
              data.count == journal.totalBytes else { return false }
        if let md5 = journal.md5Hex, Hex.encode(MD5Hash.hash(data)) != md5 { return false }
        return true
    }

    // MARK: - Recovery actions (all user-confirmed)

    func activateRecoveredTheme(slot: Int) {
        guard let journal = recoveryJournal, let catalog,
              let target = catalog.slots.first(where: { $0.slot == slot }),
              !themeBusy else { return }
        let host = journal.host
        guard beginOperation(.theme) else {
            notice = rejectOperation(.theme, action: "启用恢复槽位")
            return
        }
        OperationJournalStore.update { $0.enter(.activating); $0.assignedSlot = slot }
        themeBusy = true
        themeFailed = false
        themeStage = "正在启用已写入的槽位 #\(slot) ..."
        beginFlashGuard(.themeUpload)
        let expectedSeq = catalog.seq
        let expectedCrc = target.crc32
        Task {
            let outcome: Result<MthClient.SelectResult, FailureMessage> =
                await Task.detached(priority: .userInitiated) {
                    do {
                        let client = try self.makeThemeClient(host: host)
                        let result = try client.select(slot: slot,
                                                       expectedSeq: expectedSeq,
                                                       expectedCrc: expectedCrc,
                                                       enforceIdentity: true)
                        client.close()
                        return .success(result)
                    } catch {
                        return .failure(FailureMessage(
                            message: FriendlyError.message(for: error, context: "启用恢复槽位")))
                    }
                }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let result) where result.activeSlot == slot:
                self.themeProgress = 1
                self.themeFailed = false
                self.themeStage = "主题切换成功: 槽位 #\(slot)"
                self.finishJournalSuccess()
                self.recoveryMessage = "已启用槽位 #\(slot)，恢复完成。"
                self.finishFlashGuardSuccess(.themeUpload, detail: "槽位 #\(slot)")
                self.refreshCatalog()
            case .success:
                self.themeFailed = true
                self.themeStage = "切换还没生效：请刷新目录确认当前主题"
                self.finishJournalFailure("启用恢复槽位后目录未确认生效")
                self.finishFlashGuardFailure(.themeUpload, reason: "切换还没生效")
                self.reconcileOperationRecoveryIfNeeded()
            case .failure(let failure):
                self.themeFailed = true
                self.themeStage = "启用恢复槽位失败: \(failure.message)"
                self.finishJournalFailure(failure.message)
                self.finishFlashGuardFailure(.themeUpload, reason: failure.message)
            }
        }
    }

    func restartRecoveredThemeUpload() {
        guard let journal = recoveryJournal,
              let data = OperationJournalStore.stagedData(),
              Self.themePackageAvailable(journal) else {
            notice = "找不到上次主题包或校验不一致，请重新选择同一 .ntm 文件后再上传。"
            return
        }
        importedThemeData = data
        importedThemeName = journal.packageLabel
        importedThemePath = nil
        tftIP = journal.host
        log("[恢复] 用户确认重新上传同一主题: \(journal.packageLabel)")
        if journal.kind == .themeOneTap {
            startThemeOneTap(source: .imported)
        } else {
            startThemeUpload(source: .imported)
        }
    }

    func prepareRecoveredFirmwareResume() {
        guard let journal = recoveryJournal,
              Self.firmwarePackageAvailable(journal) else {
            notice = "找不到上次固件包或校验不一致，请重新选择同一文件并核对后再继续。"
            return
        }
        if journal.flashTransport == .bluetooth {
            // 蓝牙中断恢复：切回蓝牙传输，不把占位 host 写进 IP 输入框；
            // 用户也可改选 Wi-Fi 后手动开始，同样以 BEGIN 断点续传。
            flashTransport = .bluetooth
        } else {
            tftIP = journal.host
            tftPort = String(journal.port)
        }
        switch journal.packageSource {
        case "builtin:mios":
            firmwareChoice = .mios
        case "builtin:stock":
            firmwareChoice = .stock
        default:
            guard let data = OperationJournalStore.stagedData() else { return }
            importedFirmwareData = data
            importedFirmwareName = journal.packageLabel
            firmwareChoice = .custom
        }
        // Confirmations never carry across a kill: force/nonstandard must be
        // confirmed again in this session.
        confirmedForceFlashCacheKey = nil
        confirmedNonstandardCacheKeyForHealthSet(nil)
        forceFlashEnabled = journal.isForced && canForceFlash
        flashFailed = false
        flashStage = "状态: 已恢复同一固件包，未自动刷写；请核对车辆后重新确认并手动开始"
        notice = journal.flashTransport == .bluetooth
            ? "已恢复同一固件包（\(journal.packageLabel)）并切回蓝牙传输，未自动刷写。请确认同一辆车、保持通电不锁屏、重新连接认证后完成免责/非标准确认，再点开始刷机；车机会报 BEGIN 断点索引续传。也可以改选 Wi-Fi 刷写。"
            : "已恢复同一固件包（\(journal.packageLabel)）和车机地址，未自动刷写。请确认同一辆车、保持通电不锁屏，重新完成免责/非标准确认后，再点开始刷机；车机会报 BEGIN 断点索引续传。"
        log("[恢复] 用户恢复同一固件包，等待重新确认后手动刷机")
    }
}
