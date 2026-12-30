import Foundation

/// Ordered stages of the one-tap flash pipeline.
public enum FlashPipelineStage: String, CaseIterable, Equatable, Sendable {
    case connect
    case authenticate
    case readWifi
    case joinHotspot
    case validateFirmware
    case confirm
    case flash
    case cooldown
    case reconnectVerify

    public var title: String {
        switch self {
        case .connect: return "连接车辆"
        case .authenticate: return "自动登录 / 配对"
        case .readWifi: return "读取 Wi-Fi 参数"
        case .joinHotspot: return "连接车机热点"
        case .validateFirmware: return "校验固件"
        case .confirm: return "刷前确认"
        case .flash: return "刷写固件"
        case .cooldown: return "刷后冷却"
        case .reconnectVerify: return "重连核对版本"
        }
    }

    public var orderIndex: Int {
        FlashPipelineStage.allCases.firstIndex(of: self) ?? 0
    }
}

/// Everything the user explicitly confirms before any flash command is sent.
public struct FlashPipelineTarget: Equatable, Sendable {
    public let serial: String
    public let ip: String
    public let port: Int
    public let firmwareLabel: String
    public let firmwareVersion: String
    public let tftVersionRaw: Int
    /// D2X5 头 fwVer 原始值（build49）：非 0x0002050F 时确认面板强警告。
    public let firmwareVersionRaw: Int32
    /// build62 强制刷入（未检查包头）：确认面板显示免责强警告。
    public let isForced: Bool
    /// build81「不保留主题数据」勾选：纳入确认目标，体检合并确认把关。
    public let discardThemeData: Bool
    /// build83 刷写传输：Wi-Fi（默认）或蓝牙（跳过热点，ip/port 不适用）。
    public let transport: TftFlashTransport

    public init(serial: String,
                ip: String,
                port: Int,
                firmwareLabel: String,
                firmwareVersion: String,
                tftVersionRaw: Int,
                firmwareVersionRaw: Int32 = FirmwareValidator.tft215FirmwareVersion,
                isForced: Bool = false,
                discardThemeData: Bool = false,
                transport: TftFlashTransport = .wifi) {
        self.serial = serial
        self.ip = ip
        self.port = port
        self.firmwareLabel = firmwareLabel
        self.firmwareVersion = firmwareVersion
        self.tftVersionRaw = tftVersionRaw
        self.firmwareVersionRaw = firmwareVersionRaw
        self.isForced = isForced
        self.discardThemeData = discardThemeData
        self.transport = transport
    }

    /// 勾选「不保留主题数据」时的强警告；未勾选为 nil（默认保留）。
    public var discardThemeDataWarning: String? {
        discardThemeData ? ThemeDataWipePolicy.strongWarning : nil
    }

    /// 非标准固件头强警告（build49）；标准头为 nil。
    public var nonstandardFirmwareWarning: String? {
        if isForced {
            return "强制刷入：未检查包头/结构/分区，App 无法确认该固件适用于目标车辆。刷错可能导致仪表无法启动且无法回滚，风险自担；确认前请再次核对文件名与目标 SN。"
        }
        guard firmwareVersionRaw != FirmwareValidator.tft215FirmwareVersion else { return nil }
        let info = FirmwareValidator.PackageInfo(firmwareVersion: firmwareVersionRaw,
                                                 totalBytes: 0, md5: [], partitions: [],
                                                 versionLabel: firmwareVersion,
                                                 isForced: false)
        return FirmwareValidator.nonstandardWarning(info: info, fileName: firmwareLabel)
    }

    /// 跨版本（升级/强制降级）强警告（build80）；同版本/强制包为 nil。
    public var crossVersionWarning: String? {
        let decision = TftVersionCheck.evaluate(currentRaw: tftVersionRaw,
                                                targetFirmwareVersion: firmwareVersionRaw,
                                                isForced: isForced,
                                                scene: .firmwareFlash)
        return decision.requiresSecondConfirmation ? decision.detail : nil
    }
}

public struct FlashPipelineFailure: Equatable, Sendable {
    public let stage: FlashPipelineStage
    public let reason: String
    public let retryStage: FlashPipelineStage

    public init(stage: FlashPipelineStage, reason: String, retryStage: FlashPipelineStage) {
        self.stage = stage
        self.reason = reason
        self.retryStage = retryStage
    }
}

/// Pure gate checks and retry policy for the one-tap flash pipeline.
public enum FlashPipelinePolicy {
    public static func nextStage(after stage: FlashPipelineStage) -> FlashPipelineStage? {
        let all = FlashPipelineStage.allCases
        guard let index = all.firstIndex(of: stage), index + 1 < all.count else { return nil }
        return all[index + 1]
    }

    /// Mirrors `OperationGate` + cooldown so the pipeline never starts while another operation is running or while th…
    public static func canStart(operation: OperationState,
                                cooldownRemaining: TimeInterval) -> String? {
        if operation != .idle {
            let title: String
            switch operation {
            case .idle: title = "空闲"
            case .connecting: title = "蓝牙连接/配对"
            case .wifi: title = "Wi-Fi 操作"
            case .flashing: title = "刷机"
            case .theme: title = "主题操作"
            }
            return "\(title)进行中，请等待完成后再启动一键刷机"
        }
        if cooldownRemaining > 0 {
            return "仪表重启校验中，请等待冷却倒计时结束（剩余 \(Int(ceil(cooldownRemaining))) 秒）"
        }
        return nil
    }

    /// 早期阶段（目标包未校验）只拦未知当前版本；跨版本判定等目标包版本已知后在 tftGateError 做。
    public static func tftKnownGateError(versionRaw: Int?) -> String? {
        guard TftVersionCheck.validCurrentRaw(versionRaw) != nil else {
            return "未读取到有效的 TFT 版本寄存器，无法确认当前版本，已拒绝刷机"
        }
        return nil
    }

    /// TFT 版本硬门槛：单一判定 TftVersionCheck。升级/强制降级放行到强警告+二次确认，不在此拦截；
    /// 未知当前版本、未知目标（当前非 2.5.15）、强制包非 2.5.15 阻止。
    public static func tftGateError(versionRaw: Int?,
                                    targetFirmwareVersionRaw: Int32?,
                                    isForced: Bool = false) -> String? {
        let decision = TftVersionCheck.evaluate(currentRaw: versionRaw,
                                                targetFirmwareVersion: targetFirmwareVersionRaw,
                                                isForced: isForced,
                                                scene: .firmwareFlash)
        return decision.isBlocked ? "\(decision.detail)，已拒绝刷机（\(decision.basis)）" : nil
    }

    /// The explicit pre-flash confirmation must show a complete, valid target;flashing is never allowed with a missin…
    public static func confirmationProblem(_ target: FlashPipelineTarget) -> String? {
        guard VehicleModelCatalog.isSerial(target.serial) else {
            return "目标车辆 SN 无效，无法确认刷机"
        }
        if target.transport == .wifi {
            let host = target.ip.trimmingCharacters(in: .whitespaces)
            guard HotspotAutoJoinPolicy.isValidIPv4(host) else {
                return "目标车机 IP 无效，无法确认刷机"
            }
            guard (1...65535).contains(target.port) else {
                return "目标车机端口无效，无法确认刷机"
            }
        }
        // 蓝牙路径删主题数据不成立（需 Wi-Fi 16869）：勾选即阻止确认。
        if let block = FlashTransportPolicy.discardThemeDataBlockReason(
            transport: target.transport, discardThemeData: target.discardThemeData) {
            return block
        }
        guard !target.firmwareLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "缺少固件名称，无法确认刷机"
        }
        guard !target.firmwareVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "缺少固件版本，无法确认刷机"
        }
        if let gate = tftGateError(versionRaw: target.tftVersionRaw,
                                   targetFirmwareVersionRaw: target.firmwareVersionRaw,
                                   isForced: target.isForced) {
            return gate
        }
        return nil
    }

    /// Safe retry point after a stage fails.
    public static func retryStage(after stage: FlashPipelineStage) -> FlashPipelineStage {
        switch stage {
        case .connect, .authenticate, .readWifi, .joinHotspot, .validateFirmware:
            return stage
        case .confirm, .flash:
            return .validateFirmware
        case .cooldown, .reconnectVerify:
            return .reconnectVerify
        }
    }
}

/// Pure stage machine for the one-tap flash pipeline (Item 3).Network / BLE / UI side effects stay in the app lay…
public struct FlashPipelineMachine: Equatable, Sendable {
    /// 本轮流水线传输（启动时快照，中途切换选择不影响本轮）。
    public private(set) var transport: TftFlashTransport = .wifi
    public private(set) var stage: FlashPipelineStage?
    public private(set) var completed: Set<FlashPipelineStage> = []
    public private(set) var failure: FlashPipelineFailure?
    public private(set) var confirmation: FlashPipelineTarget?
    public private(set) var confirmed: Bool = false
    public private(set) var finished: Bool = false

    public init() {}

    public var isActive: Bool { stage != nil && !finished }
    public var isRunning: Bool { stage != nil && failure == nil && !finished }
    public var isAwaitingConfirmation: Bool { stage == .confirm && confirmation != nil && !confirmed }
    public var isConfirmed: Bool { confirmed }

    @discardableResult
    public mutating func start(transport: TftFlashTransport = .wifi) -> Bool {
        guard !isActive else { return false }
        self.transport = transport
        stage = .connect
        completed = []
        failure = nil
        confirmation = nil
        confirmed = false
        finished = false
        return true
    }

    /// Moves to the next stage in order, recording all earlier stages as done.Stages cannot be skipped, and `.flash`…
    @discardableResult
    public mutating func advance(to next: FlashPipelineStage) -> Bool {
        guard isRunning, let current = stage else { return false }
        // 蓝牙传输跳过读 Wi-Fi 参数与加入热点两段：认证后直达校验固件。
        // 其余跳段一律不允许，.flash 仍只能经 confirmFlash 进入。
        let bluetoothSkip = transport == .bluetooth
            && current == .authenticate && next == .validateFirmware
        guard bluetoothSkip || next == FlashPipelinePolicy.nextStage(after: current) else { return false }
        guard next != .flash else { return false }
        if next == .confirm {
            confirmation = nil
            confirmed = false
        }
        for item in FlashPipelineStage.allCases where item.orderIndex < next.orderIndex {
            // 跳过的热点两段不记为已完成，避免界面假报已连热点。
            if transport == .bluetooth, item == .readWifi || item == .joinHotspot {
                continue
            }
            completed.insert(item)
        }
        stage = next
        return true
    }

    /// Enters the pre-flash confirmation pause with the exact target shown to the user.
    @discardableResult
    public mutating func awaitConfirmation(for target: FlashPipelineTarget) -> Bool {
        guard isRunning, stage == .confirm, !confirmed else { return false }
        guard FlashPipelinePolicy.confirmationProblem(target) == nil else { return false }
        confirmation = target
        return true
    }

    /// Explicit user confirmation. This is the only transition into `.flash`.
    @discardableResult
    public mutating func confirmFlash() -> Bool {
        guard isRunning, stage == .confirm, !confirmed, let target = confirmation,
              FlashPipelinePolicy.confirmationProblem(target) == nil else { return false }
        confirmed = true
        completed.insert(.confirm)
        stage = .flash
        return true
    }

    /// Marks the current stage complete and moves to the next one.
    @discardableResult
    public mutating func completeCurrent() -> FlashPipelineStage? {
        guard isRunning, let current = stage else { return nil }
        guard current != .confirm else { return nil }
        completed.insert(current)
        if let next = FlashPipelinePolicy.nextStage(after: current) {
            stage = next
            return next
        }
        stage = nil
        finished = true
        confirmed = false
        confirmation = nil
        return nil
    }

    /// Stops the pipeline at the current stage with a retry-safe target stage.
    @discardableResult
    public mutating func fail(_ reason: String) -> FlashPipelineFailure? {
        guard isRunning, let current = stage else { return nil }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let failure = FlashPipelineFailure(stage: current,
                                           reason: trimmed.isEmpty ? "未知错误" : trimmed,
                                           retryStage: FlashPipelinePolicy.retryStage(after: current))
        self.failure = failure
        return failure
    }

    /// Clears the failure and rewinds to a safe stage (never forward).`override` lets the app layer rewind further, e…
    @discardableResult
    public mutating func retry(to override: FlashPipelineStage? = nil) -> Bool {
        guard failure != nil, let currentStage = stage, !finished else { return false }
        let target: FlashPipelineStage
        if let override {
            guard override.orderIndex <= currentStage.orderIndex else { return false }
            target = override
        } else {
            guard let policyTarget = failure?.retryStage,
                  policyTarget.orderIndex <= currentStage.orderIndex else { return false }
            target = policyTarget
        }
        failure = nil
        completed = Set(completed.filter { $0.orderIndex < target.orderIndex })
        if target.orderIndex <= FlashPipelineStage.confirm.orderIndex {
            confirmed = false
            if target.orderIndex < FlashPipelineStage.confirm.orderIndex {
                confirmation = nil
            }
        }
        stage = target
        return true
    }

    public mutating func cancel() {
        stage = nil
        completed = []
        failure = nil
        confirmation = nil
        confirmed = false
        finished = false
    }
}
