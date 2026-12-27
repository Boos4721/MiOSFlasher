import Foundation

/// 「一键启用」主题的步骤与结果判定（纯逻辑，便于单元测试）。
public enum ThemeOneTapStep: String, Equatable, Sendable {
    case selectBuiltin
    case upload
    case selectUploaded
    case refreshCatalog
    case verify

    public var title: String {
        switch self {
        case .selectBuiltin: return "切回内置槽位"
        case .upload: return "上传主题"
        case .selectUploaded: return "激活新槽位"
        case .refreshCatalog: return "刷新目录"
        case .verify: return "确认激活状态"
        }
    }
}

public enum ThemeOneTapOutcome: Equatable, Sendable {
    case success(slot: Int, label: String)
    /// 上传成功但最终激活/目录核验失败：必须按「已上传但未确认」警示，而不是普通失败。
    case uploadedButUnverified(slot: Int?, reason: String)
    case failure(step: ThemeOneTapStep, reason: String)

    public var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    public var uploadedButUnverified: Bool {
        if case .uploadedButUnverified = self { return true }
        return false
    }
}

public enum ThemeOneTapSequencer {
    /// 初始激活槽位已是内置 (255) 时跳过重复切换，其余步骤固定执行。
    public static func initialSteps(activeSlot: Int) -> [ThemeOneTapStep] {
        var steps: [ThemeOneTapStep] = []
        if activeSlot != MthClient.builtinSlot {
            steps.append(.selectBuiltin)
        }
        steps.append(.upload)
        steps.append(.selectUploaded)
        steps.append(.refreshCatalog)
        steps.append(.verify)
        return steps
    }

    /// 失败归类：只有上传已经成功后的失败才是「已上传但未确认」。
    public static func classifyFailure(step: ThemeOneTapStep,
                                       uploadSucceeded: Bool,
                                       uploadedSlot: Int?,
                                       reason: String) -> ThemeOneTapOutcome {
        if uploadSucceeded && (step == .selectUploaded || step == .refreshCatalog || step == .verify) {
            return .uploadedButUnverified(slot: uploadedSlot, reason: reason)
        }
        return .failure(step: step, reason: reason)
    }

    /// 刷新目录后确认：激活槽位必须等于新上传槽位，且目录中该槽位的 CRC 与刚上传包一致。
    public static func evaluateCatalog(_ catalog: MthClient.Catalog,
                                       uploadedSlot: Int,
                                       expectedCrc: UInt32,
                                       label: String) -> ThemeOneTapOutcome {
        let matched = catalog.slots.contains {
            $0.used && $0.slot == uploadedSlot && $0.crc32 == expectedCrc
        }
        if catalog.activeSlot == uploadedSlot && matched {
            return .success(slot: uploadedSlot, label: label)
        }
        if catalog.activeSlot != uploadedSlot {
            return .uploadedButUnverified(
                slot: uploadedSlot,
                reason: "上传后目录核验不一致 (激活 #\(catalog.activeSlot), 期望 #\(uploadedSlot))"
            )
        }
        return .uploadedButUnverified(
            slot: uploadedSlot,
            reason: "上传后目录核验不一致 (槽位 #\(uploadedSlot) 的 CRC 与已上传包不一致)"
        )
    }
}

public extension MthClient {
    /// 一键启用：可选先切回内置槽位 -> 上传（不自动激活）-> 明确激活新槽位 -> 刷新目录并确认。
    func enableOneTap(package: NtmPackage,
                      data: [UInt8],
                      progress: ProgressHandler? = nil,
                      eventHandler: UploadEventHandler? = nil) -> (outcome: ThemeOneTapOutcome, catalog: Catalog?) {
        var uploadSucceeded = false
        var uploadedSlot: Int?

        do {
            let initial = try catalog()
            if initial.activeSlot != MthClient.builtinSlot {
                eventHandler?(.switchingToBuiltin)
                progress?(0, package.totalBytes, "① 切换回内置主题 (槽位 #\(MthClient.builtinSlot))...")
                _ = try select(slot: MthClient.builtinSlot,
                               expectedSeq: initial.seq,
                               expectedCrc: 0,
                               enforceIdentity: false)
            } else {
                progress?(0, package.totalBytes, "当前已是内置主题，跳过切回内置槽位")
            }
        } catch {
            let outcome = ThemeOneTapSequencer.classifyFailure(step: .selectBuiltin,
                                                               uploadSucceeded: false,
                                                               uploadedSlot: nil,
                                                               reason: error.localizedDescription)
            return (outcome, nil)
        }

        do {
            progress?(0, package.totalBytes, "② 上传主题包...")
            let slot = try upload(package, data: data, autoActivate: false, progress: progress, eventHandler: eventHandler)
            uploadedSlot = slot
            uploadSucceeded = true
        } catch let outcomeError as MthCommitOutcomeError {
            // 提交断链已由 upload 内部重连核对定性：已写入待启用按「已上传但未确认」警示，未写入则明确可重试。
            switch outcomeError.outcome {
            case .writtenPendingActivate, .unknown:
                return (.uploadedButUnverified(slot: outcomeError.slot,
                                               reason: outcomeError.localizedDescription), nil)
            case .notWritten:
                return (.failure(step: .upload, reason: outcomeError.localizedDescription), nil)
            }
        } catch let indeterminate as MthIndeterminateCommitError {
            return (.uploadedButUnverified(slot: indeterminate.slot,
                                           reason: indeterminate.localizedDescription), nil)
        } catch {
            let outcome = ThemeOneTapSequencer.classifyFailure(step: .upload,
                                                               uploadSucceeded: false,
                                                               uploadedSlot: nil,
                                                               reason: error.localizedDescription)
            return (outcome, nil)
        }

        guard let slot = uploadedSlot else {
            return (.failure(step: .upload, reason: "车机未返回分配的槽位"), nil)
        }

        // 阶段 3 前置：读取目录获得新槽位 CRC 与最新 seq（select 身份校验需要）。
        let afterUpload: Catalog
        do {
            afterUpload = try catalogWithRecovery()
        } catch {
            let outcome = ThemeOneTapSequencer.classifyFailure(
                step: .selectUploaded,
                uploadSucceeded: uploadSucceeded,
                uploadedSlot: slot,
                reason: "主题已上传到槽位 #\(slot)，但读取目录核验失败: \(error.localizedDescription)"
            )
            return (outcome, nil)
        }
        guard let slotInfo = afterUpload.slots.first(where: { $0.slot == slot && $0.used }) else {
            return (.uploadedButUnverified(slot: slot,
                                           reason: "主题已上传到槽位 #\(slot)，但目录中未找到该槽位"),
                    afterUpload)
        }

        do {
            eventHandler?(.activating(slot: slot))
            progress?(package.totalBytes, package.totalBytes, "③ 激活新上传的槽位 #\(slot)...")
            _ = try selectWithRecovery(slot: slot, expectedCrc: slotInfo.crc32)
        } catch {
            let outcome = ThemeOneTapSequencer.classifyFailure(
                step: .selectUploaded,
                uploadSucceeded: uploadSucceeded,
                uploadedSlot: slot,
                reason: "主题已上传到槽位 #\(slot)，但启用失败: \(error.localizedDescription)"
            )
            return (outcome, afterUpload)
        }

        // 阶段 4：刷新目录并确认激活槽位与 CRC。
        eventHandler?(.verifying)
        progress?(package.totalBytes, package.totalBytes, "④ 刷新目录并确认激活状态...")
        let finalCatalog: Catalog
        do {
            finalCatalog = try catalogWithRecovery()
        } catch {
            let outcome = ThemeOneTapSequencer.classifyFailure(
                step: .refreshCatalog,
                uploadSucceeded: uploadSucceeded,
                uploadedSlot: slot,
                reason: "主题已上传到槽位 #\(slot)，但刷新目录确认失败: \(error.localizedDescription)"
            )
            return (outcome, nil)
        }
        let outcome = ThemeOneTapSequencer.evaluateCatalog(finalCatalog,
                                                           uploadedSlot: slot,
                                                           expectedCrc: package.fullCrc32,
                                                           label: package.displayLabel)
        return (outcome, finalCatalog)
    }
}
