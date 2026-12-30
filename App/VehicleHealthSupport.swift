import Foundation
import MiOSFlasherCore

/// 触发体检后要执行的操作：只有用户显式确认体检结果后才会继续。
enum VehicleHealthAction: Equatable {
    case manualFlash
    case pipelineFlash
    case themeOneTapBuiltin(BuiltinTheme)
    case themeOneTapFile(ThemeFileEntry)
}

struct VehicleHealthCheckRequest: Identifiable {
    let id = UUID()
    let purpose: VehicleHealthPurpose
    let subject: String
    let action: VehicleHealthAction
}

/// N3 刷前 / 一键启用前只读车辆体检（复用 F6 probe 管线：只读取已验证寄存器）。
@MainActor
extension AppModel {

    /// 手动刷机入口（build49）：先校验固件包，非标准头先强警告二次确认，再体检，确认后再 startFlash()。
    func requestPreFlashHealthCheck() {
        // build62 强制刷入：跳过包头校验，先免责倒计时，再体检。
        if forceFlashActive {
            if forceFlashConfirmed {
                proceedPreFlashHealthCheck()
            } else {
                beginForceFlashDisclaimer(pipeline: false)
            }
            return
        }
        let choice = firmwareChoice
        let customData = importedFirmwareData
        let customName = importedFirmwareName
        let cacheKey = currentFirmwareCacheKeyForHealth()
        let cached = validatedFirmwareCacheForHealth()
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                AppModel.validateFirmwareForHealth(choice: choice,
                                                   customData: customData,
                                                   customName: customName,
                                                   cacheKey: cacheKey,
                                                   cached: cached)
            }.value
            switch outcome {
            case .success(let validated):
                storeValidatedFirmwareForHealth(validated)
                if let warning = FirmwareValidator.nonstandardWarning(info: validated.info,
                                                                      fileName: validated.label),
                   confirmedNonstandardCacheKeyForHealth() != validated.cacheKey {
                    log("[WARN] 非标准固件头强警告：\(warning)")
                    nonstandardFirmwareWarning = warning
                    return
                }
                proceedPreFlashHealthCheck()
            case .failure(let failure):
                flashFailed = true
                flashStage = FriendlyError.message(forRaw: failure.message, context: "校验固件包")
                log("[ERR] 固件包校验失败: \(failure.message)")
            }
        }
    }

    /// 非标准头强警告二次确认：确认后继续体检流程。
    func confirmNonstandardFirmwareFlash() {
        confirmedNonstandardCacheKeyForHealthSet(currentFirmwareCacheKeyForHealth())
        nonstandardFirmwareWarning = nil
        log("[WARN] 用户已二次确认非标准固件头，继续刷前体检")
        proceedPreFlashHealthCheck()
    }

    func cancelNonstandardFirmwareFlash() {
        nonstandardFirmwareWarning = nil
        log("用户取消非标准固件头刷机")
    }

    func proceedPreFlashHealthCheckAfterForceConfirm() {
        proceedPreFlashHealthCheck()
    }

    private func proceedPreFlashHealthCheck() {
        let serial = identity?.serial ?? "未连接车辆"
        if effectiveFlashTransport == .bluetooth {
            // 蓝牙手动刷机：勾选删主题数据先阻止并说明需 Wi-Fi，
            // 不进体检、不假装能删。
            if let block = FlashTransportPolicy.discardThemeDataBlockReason(
                transport: .bluetooth, discardThemeData: flashDiscardThemeData) {
                flashFailed = true
                flashStage = "状态: \(block)"
                log("[ERR] \(block)")
                return
            }
            requestVehicleHealthCheck(purpose: .firmwareFlash,
                                      subject: "手动蓝牙刷机 → \(serial) · TFT 板 0x23（跳过热点）",
                                      action: .manualFlash)
            return
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        let portText = tftPort.trimmingCharacters(in: .whitespaces)
        let port = portText.isEmpty ? "16868" : portText
        let target = host.isEmpty ? "未设置车机 IP" : "\(host):\(port)"
        requestVehicleHealthCheck(purpose: .firmwareFlash,
                                  subject: "手动刷机 → \(serial) · \(target)",
                                  action: .manualFlash)
    }

    func requestVehicleHealthCheck(purpose: VehicleHealthPurpose,
                                   subject: String,
                                   action: VehicleHealthAction) {
        guard vehicleHealthCheckRequest == nil else { return }
        let request = VehicleHealthCheckRequest(purpose: purpose, subject: subject, action: action)
        vehicleHealthCheckRequest = request
        vehicleHealthCheckReport = nil
        vehicleHealthCheckRunning = true
        let targetSN = identity?.serial
        log("[\(purpose.logTag)] 开始只读车辆体检: \(subject)")
        Task {
            let input = await collectVehicleHealthInput(purpose: purpose, targetSN: targetSN)
            guard self.vehicleHealthCheckRequest?.id == request.id else { return }
            let report = VehicleHealthEvaluator.evaluate(input)
            self.vehicleHealthCheckReport = report
            self.vehicleHealthCheckRunning = false
            for line in report.logLines() {
                self.log(line)
            }
        }
    }

    /// 体检清单确认继续：仅在未阻止且（有警告/未验证时）已显式确认后执行原操作。
    func confirmVehicleHealthCheck() {
        guard let request = vehicleHealthCheckRequest,
              let report = vehicleHealthCheckReport else { return }
        guard !report.isBlocked else {
            log("[\(request.purpose.logTag)] 已阻止: \(report.blockingReasons.joined(separator: "; "))")
            return
        }
        vehicleHealthCheckRequest = nil
        vehicleHealthCheckReport = nil
        vehicleHealthCheckRunning = false
        log("[\(request.purpose.logTag)] 用户确认继续: \(request.subject)（\(report.verdict.logLabel)）")
        switch request.action {
        case .manualFlash:
            startFlash()
        case .pipelineFlash:
            performConfirmFlashPipelineTarget()
        case .themeOneTapBuiltin(let theme):
            startThemeOneTapBuiltin(theme)
        case .themeOneTapFile(let entry):
            startThemeOneTapFile(entry)
        }
    }

    func cancelVehicleHealthCheck() {
        guard let request = vehicleHealthCheckRequest else { return }
        log("[\(request.purpose.logTag)] 用户取消: \(request.subject)")
        vehicleHealthCheckRequest = nil
        vehicleHealthCheckReport = nil
        vehicleHealthCheckRunning = false
    }

    // MARK: - Read-only collection

    private func collectVehicleHealthInput(purpose: VehicleHealthPurpose,
                                           targetSN: String?) async -> VehicleHealthInput {
        var tftVersion: Int?
        var charging: Bool?
        let authenticatedNow = authenticated
        if authenticatedNow {
            // TFT 版本：沿用已认证链路的只读版本寄存器探测 (TFT reg 1 / 26)。
            let versions = await registerProbeSession.probeVersions()
            if let fresh = versions.tft {
                tftVersion = fresh
                tftVersionRaw = fresh
            }
            if let dis = versions.dis {
                disVersionRaw = dis
            }
            // F6 probe 管线：仅探测并解码应答的充电候选寄存器，绝不写入。
            charging = await AppModel.probeHealthCharging(session: registerProbeSession)
        }

        let rssi = await registerProbeSession.readRSSI()

        let slot = await resolveActiveSlotForHealthCheck()

        let targetInfo = purpose == .firmwareFlash
            ? (pipelineValidatedFirmwareForHealth() ?? validatedFirmwareCacheForHealth())?.info
            : nil
        return VehicleHealthInput(purpose: purpose,
                                  tftVersionRaw: tftVersion,
                                  rssi: rssi,
                                  connectedSN: identity?.serial,
                                  targetSN: targetSN,
                                  activeSlot: slot.slot,
                                  activeSlotTitle: slot.title,
                                  charging: charging,
                                  targetFirmwareVersionRaw: targetInfo?.firmwareVersion,
                                  targetIsForced: targetInfo?.isForced ?? forceFlashActive)
    }

    /// F6 probe pipeline subset for charging state only.
    private nonisolated static func probeHealthCharging(session: VehicleSession) async -> Bool? {
        let candidates = TelemetryRegisterTable.candidates(for: .charging)
        var responses: [String: [UInt8]?] = [:]
        for candidate in candidates {
            let raw: [UInt8]?
            do {
                raw = try await session.readRegister(board: candidate.boardAddress,
                                                     register: candidate.register,
                                                     length: max(1, candidate.length),
                                                     timeout: 1.2)
            } catch {
                raw = nil
            }
            responses[candidate.key] = raw
        }
        let result = TelemetryRegisterProbe.filter(candidates: candidates, responses: responses)
        for entry in result.verified {
            guard let candidate = candidates.first(where: {
                $0.field == entry.field && $0.board == entry.board && $0.register == entry.register
            }) else { continue }
            let bytes = Hex.decode(entry.rawHex)
            guard let value = TelemetryRegisterProbe.decode(candidate: candidate, bytes: bytes) else { continue }
            return value >= 0.5
        }
        return nil
    }

    private func resolveActiveSlotForHealthCheck() async -> (slot: Int?, title: String?) {
        if let catalog = catalog {
            return AppModel.activeSlotInfo(from: catalog)
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        let wifiReady = wifiStatus.contains("已就绪") || wifiStatus.contains("可刷机/可传主题")
        guard !host.isEmpty, wifiReady else { return (nil, nil) }
        let fetched: MthClient.Catalog? = await Task.detached(priority: .utility) { [weak self] in
            guard let self else { return nil }
            do {
                let client = try self.makeThemeClient(host: host)
                defer { client.close() }
                return try client.catalog()
            } catch {
                return nil
            }
        }.value
        if let fetched {
            catalog = fetched
            return AppModel.activeSlotInfo(from: fetched)
        }
        return (nil, nil)
    }

    private nonisolated static func activeSlotInfo(from catalog: MthClient.Catalog) -> (slot: Int?, title: String?) {
        let slot = catalog.activeSlot
        guard slot != MthClient.builtinSlot else { return (slot, nil) }
        let title = catalog.slots.first(where: { $0.used && $0.slot == slot })?.title
        return (slot, title)
    }
}

#if DEBUG
@MainActor
extension AppModel {
    /// 截图/预览用：注入刷前体检结果（green / yellow / red）。
    func applyDemoVehicleHealthCheck(_ mode: String) {
        var input = VehicleHealthInput(purpose: .firmwareFlash,
                                       tftVersionRaw: NinebotVersion.tft215Raw,
                                       rssi: -52,
                                       connectedSN: "2PDE1234567890",
                                       targetSN: "2PDE1234567890",
                                       activeSlot: 3,
                                       activeSlotTitle: "EVA 战术蜂窝",
                                       charging: true)
        switch mode {
        case "yellow":
            input.rssi = -78
            input.charging = false
            input.activeSlot = nil
            input.activeSlotTitle = nil
        case "red":
            input.tftVersionRaw = 0x0250
            input.connectedSN = "2PDE1234567890"
            input.targetSN = "2PDE0000000000"
        default:
            break
        }
        let report = VehicleHealthEvaluator.evaluate(input)
        vehicleHealthCheckRequest = VehicleHealthCheckRequest(
            purpose: .firmwareFlash,
            subject: "手动刷机 → 2PDE1234567890 · 192.168.1.1:16868",
            action: .manualFlash)
        vehicleHealthCheckReport = report
        vehicleHealthCheckRunning = false
    }
}
#endif
