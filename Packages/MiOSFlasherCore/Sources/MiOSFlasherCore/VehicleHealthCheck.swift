import Foundation

public enum VehicleHealthPurpose: String, Equatable, Sendable, Codable {
    case firmwareFlash
    case themeEnable

    public var title: String {
        switch self {
        case .firmwareFlash: return "刷机前车辆体检"
        case .themeEnable: return "一键启用前车辆体检"
        }
    }

    public var logTag: String {
        switch self {
        case .firmwareFlash: return "刷前体检"
        case .themeEnable: return "启用前体检"
        }
    }
}

public enum VehicleHealthItemKind: String, CaseIterable, Equatable, Sendable, Codable {
    case tftVersion
    case linkQuality
    case serialMatch
    case activeSlot
    case charging

    public var title: String {
        switch self {
        case .tftVersion: return "TFT 固件版本"
        case .linkQuality: return "BLE 链路质量"
        case .serialMatch: return "车辆 SN 一致性"
        case .activeSlot: return "当前激活槽位主题"
        case .charging: return "充电状态"
        }
    }

    public var logKey: String {
        switch self {
        case .tftVersion: return "TFT版本"
        case .linkQuality: return "BLE链路"
        case .serialMatch: return "SN一致性"
        case .activeSlot: return "激活槽位"
        case .charging: return "充电状态"
        }
    }
}

public enum VehicleHealthStatus: String, Equatable, Sendable, Codable {
    case ok
    case warning
    case unverified
    case abnormal

    public var label: String {
        switch self {
        case .ok: return "正常"
        case .warning: return "警告"
        case .unverified: return "未验证"
        case .abnormal: return "异常"
        }
    }

    public var logLabel: String {
        switch self {
        case .ok: return "[正常]"
        case .warning: return "[警告]"
        case .unverified: return "[未验证]"
        case .abnormal: return "[异常]"
        }
    }
}

public struct VehicleHealthItem: Equatable, Sendable {
    public let kind: VehicleHealthItemKind
    public let status: VehicleHealthStatus
    public let detail: String
    /// True only for hard facts that must block the operation.
    public let hardBlock: Bool

    public init(kind: VehicleHealthItemKind,
                status: VehicleHealthStatus,
                detail: String,
                hardBlock: Bool = false) {
        self.kind = kind
        self.status = status
        self.detail = detail
        self.hardBlock = hardBlock
    }

    public var title: String { kind.title }
    public var isVerified: Bool { status != .unverified }
    public var isBlocking: Bool { status == .abnormal && hardBlock }
}

public enum VehicleHealthVerdict: Equatable, Sendable {
    /// All items verified and OK.
    case ok
    /// Warnings and/or unverified items: continue requires explicit user confirmation.
    case warning([String])
    /// Hard fact violation: operation is blocked.
    case blocked([String])

    public var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }

    public var requiresExplicitConfirmation: Bool {
        if case .warning = self { return true }
        return false
    }

    public var reasons: [String] {
        switch self {
        case .ok: return []
        case .warning(let reasons), .blocked(let reasons): return reasons
        }
    }

    public var logLabel: String {
        switch self {
        case .ok: return "通过"
        case .warning: return "需确认"
        case .blocked: return "阻止"
        }
    }
}

/// Read-only observations passed to the evaluator.
public struct VehicleHealthInput: Equatable, Sendable {
    public var purpose: VehicleHealthPurpose
    public var tftVersionRaw: Int?
    public var rssi: Int?
    public var connectedSN: String?
    public var targetSN: String?
    public var activeSlot: Int?
    public var activeSlotTitle: String?
    public var charging: Bool?
    /// 目标固件包 D2X5 fwVer（build80 跨版本判定）；主题启用为 nil。
    public var targetFirmwareVersionRaw: Int32?
    public var targetIsForced: Bool
    /// 当前激活 TFT 分区（协议不可读时 nil，车机自动选非激活分区）。
    public var activePartition: TftPartition?

    public init(purpose: VehicleHealthPurpose,
                tftVersionRaw: Int? = nil,
                rssi: Int? = nil,
                connectedSN: String? = nil,
                targetSN: String? = nil,
                activeSlot: Int? = nil,
                activeSlotTitle: String? = nil,
                charging: Bool? = nil,
                targetFirmwareVersionRaw: Int32? = nil,
                targetIsForced: Bool = false,
                activePartition: TftPartition? = nil) {
        self.purpose = purpose
        self.tftVersionRaw = tftVersionRaw
        self.rssi = rssi
        self.connectedSN = connectedSN
        self.targetSN = targetSN
        self.activeSlot = activeSlot
        self.activeSlotTitle = activeSlotTitle
        self.charging = charging
        self.targetFirmwareVersionRaw = targetFirmwareVersionRaw
        self.targetIsForced = targetIsForced
        self.activePartition = activePartition
    }
}

public struct VehicleHealthReport: Equatable, Sendable {
    public let purpose: VehicleHealthPurpose
    public let items: [VehicleHealthItem]
    public let verdict: VehicleHealthVerdict
    public let createdAt: Date

    public init(purpose: VehicleHealthPurpose,
                items: [VehicleHealthItem],
                verdict: VehicleHealthVerdict,
                createdAt: Date = Date()) {
        self.purpose = purpose
        self.items = items
        self.verdict = verdict
        self.createdAt = createdAt
    }

    public var isBlocked: Bool { verdict.isBlocked }
    public var requiresExplicitConfirmation: Bool { verdict.requiresExplicitConfirmation }
    public var canProceedDirectly: Bool {
        if case .ok = verdict { return true }
        return false
    }
    public var blockingReasons: [String] {
        if case .blocked(let reasons) = verdict { return reasons }
        return []
    }
    public var warningReasons: [String] {
        if case .warning(let reasons) = verdict { return reasons }
        return []
    }
    public var hasUnverifiedItems: Bool { items.contains { $0.status == .unverified } }
    public var verifiedCount: Int { items.filter(\.isVerified).count }

    public var summary: String {
        let ok = items.filter { $0.status == .ok }.count
        let warning = items.filter { $0.status == .warning }.count
        let unverified = items.filter { $0.status == .unverified }.count
        let abnormal = items.filter { $0.status == .abnormal }.count
        return "正常 \(ok) · 警告 \(warning) · 未验证 \(unverified) · 异常 \(abnormal)"
    }

    /// Lines written into the exported log (via AppModel.log).
    public func logLines() -> [String] {
        var lines: [String] = []
        lines.append("[\(purpose.logTag)] 结论: \(verdict.logLabel) · \(summary)")
        for item in items {
            lines.append("[\(purpose.logTag)] \(item.kind.logKey) \(item.status.logLabel) \(item.detail)")
        }
        for reason in verdict.reasons {
            lines.append("[\(purpose.logTag)] \(verdict.isBlocked ? "阻止原因" : "需确认"): \(reason)")
        }
        return lines
    }
}

/// Pure verdict logic for the pre-flash / pre-enable read-only vehicle check.Rules:- Red (abnormal, blocks) only…
public enum VehicleHealthEvaluator {
    public static let rssiGoodThreshold: Int = -70
    public static let rssiWeakThreshold: Int = -85

    public static func evaluate(_ input: VehicleHealthInput,
                                now: Date = Date()) -> VehicleHealthReport {
        let items: [VehicleHealthItem] = [
            tftVersionItem(input.tftVersionRaw, purpose: input.purpose, targetFirmwareVersionRaw: input.targetFirmwareVersionRaw, targetIsForced: input.targetIsForced, activePartition: input.activePartition),
            linkQualityItem(input.rssi),
            serialMatchItem(connectedSN: input.connectedSN, targetSN: input.targetSN),
            activeSlotItem(slot: input.activeSlot, title: input.activeSlotTitle),
            chargingItem(charging: input.charging, purpose: input.purpose)
        ]

        let blocking = items.filter(\.isBlocking).map { "\($0.title)：\($0.detail)" }
        if !blocking.isEmpty {
            return VehicleHealthReport(purpose: input.purpose,
                                       items: items,
                                       verdict: .blocked(blocking),
                                       createdAt: now)
        }

        let notes = items.filter { $0.status == .warning || $0.status == .unverified }.map {
            "\($0.title)：\($0.detail)"
        }
        if !notes.isEmpty {
            return VehicleHealthReport(purpose: input.purpose,
                                       items: items,
                                       verdict: .warning(notes),
                                       createdAt: now)
        }
        return VehicleHealthReport(purpose: input.purpose,
                                   items: items,
                                   verdict: .ok,
                                   createdAt: now)
    }

    // MARK: - Rules

    private static func tftVersionItem(_ raw: Int?,
                                       purpose: VehicleHealthPurpose,
                                       targetFirmwareVersionRaw: Int32?,
                                       targetIsForced: Bool,
                                       activePartition: TftPartition?) -> VehicleHealthItem {
        guard let raw else {
            return VehicleHealthItem(kind: .tftVersion,
                                     status: .unverified,
                                     detail: "未验证：未读到 TFT 版本寄存器")
        }
        let formatted = "\(NinebotVersion.format(raw)) (0x\(hex4(raw)))"
        let partitionLine = TftPartitionPolicy.displayLine(active: activePartition)
        // 主题启用不放行跨版本：主题依赖 2.5.15 寄存器，先刷固件到 2.5.15 再启用主题。
        if purpose == .themeEnable {
            if raw == NinebotVersion.tft215Raw {
                return VehicleHealthItem(kind: .tftVersion, status: .ok, detail: formatted)
            }
            return VehicleHealthItem(kind: .tftVersion,
                                     status: .abnormal,
                                     detail: "检测到 \(formatted)，主题依赖 2.5.15 (0x025F) 寄存器，请先刷固件升级/降级到 2.5.15 再启用主题",
                                     hardBlock: true)
        }
        // 强制包维持既有口径：仅当前 2.5.15。
        if targetIsForced {
            if raw == NinebotVersion.tft215Raw {
                return VehicleHealthItem(kind: .tftVersion, status: .ok,
                                         detail: "\(formatted)；\(partitionLine)")
            }
            return VehicleHealthItem(kind: .tftVersion,
                                     status: .abnormal,
                                     detail: "检测到 \(formatted)，强制刷入仅 2.5.15 (0x025F) 可继续",
                                     hardBlock: true)
        }
        guard let target = targetFirmwareVersionRaw,
              let change = TftVersionChange.between(currentRaw: raw, targetFirmwareVersion: target) else {
            if raw == NinebotVersion.tft215Raw {
                return VehicleHealthItem(kind: .tftVersion, status: .ok,
                                         detail: "\(formatted)；\(partitionLine)")
            }
            return VehicleHealthItem(kind: .tftVersion,
                                     status: .abnormal,
                                     detail: "检测到 \(formatted)，未取得目标固件包版本，无法判断升级/降级",
                                     hardBlock: true)
        }
        switch change {
        case .equal:
            return VehicleHealthItem(kind: .tftVersion, status: .ok,
                                     detail: "\(formatted)；\(partitionLine)")
        case .upgrade, .downgrade:
            let warning = change.strongWarning(currentRaw: raw, targetFirmwareVersion: target) ?? ""
            return VehicleHealthItem(kind: .tftVersion,
                                     status: .warning,
                                     detail: "\(warning)\(TftPartitionPolicy.warningSuffix)")
        }
    }

    private static func linkQualityItem(_ rssi: Int?) -> VehicleHealthItem {
        guard let rssi else {
            return VehicleHealthItem(kind: .linkQuality,
                                     status: .unverified,
                                     detail: "未验证：未能读取 BLE RSSI")
        }
        if rssi >= rssiGoodThreshold {
            return VehicleHealthItem(kind: .linkQuality, status: .ok, detail: "信号良好 (\(rssi) dBm)")
        }
        if rssi > rssiWeakThreshold {
            return VehicleHealthItem(kind: .linkQuality,
                                     status: .warning,
                                     detail: "信号偏弱 (\(rssi) dBm)，请靠近仪表")
        }
        return VehicleHealthItem(kind: .linkQuality,
                                 status: .warning,
                                 detail: "信号很弱 (\(rssi) dBm)，请靠近仪表后再操作")
    }

    private static func serialMatchItem(connectedSN: String?, targetSN: String?) -> VehicleHealthItem {
        let connected = normalize(connectedSN)
        let target = normalize(targetSN)
        // 没连车直接硬阻止（build61）：此前只算未验证，用户确认警告后仍可一键刷入/刷机。
        guard let connected, !connected.isEmpty else {
            return VehicleHealthItem(kind: .serialMatch,
                                     status: .abnormal,
                                     detail: "未连接车辆，请先在刷机页连接并认证车辆",
                                     hardBlock: true)
        }
        guard let target, !target.isEmpty else {
            return VehicleHealthItem(kind: .serialMatch,
                                     status: .unverified,
                                     detail: "未验证：缺少目标 SN")
        }
        if connected == target {
            return VehicleHealthItem(kind: .serialMatch, status: .ok, detail: "一致 (\(connected))")
        }
        return VehicleHealthItem(kind: .serialMatch,
                                 status: .abnormal,
                                 detail: "不一致：已连接 \(connected) ≠ 目标 \(target)",
                                 hardBlock: true)
    }

    private static func activeSlotItem(slot: Int?, title: String?) -> VehicleHealthItem {
        guard let slot else {
            return VehicleHealthItem(kind: .activeSlot,
                                     status: .unverified,
                                     detail: "未验证：未能读取当前激活槽位")
        }
        if slot == MthClient.builtinSlot {
            return VehicleHealthItem(kind: .activeSlot, status: .ok, detail: "内置默认主题")
        }
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedTitle.isEmpty {
            return VehicleHealthItem(kind: .activeSlot, status: .ok, detail: "槽位 #\(slot)")
        }
        return VehicleHealthItem(kind: .activeSlot, status: .ok, detail: "槽位 #\(slot) · \(trimmedTitle)")
    }

    private static func chargingItem(charging: Bool?, purpose: VehicleHealthPurpose) -> VehicleHealthItem {
        guard let charging else {
            return VehicleHealthItem(kind: .charging,
                                     status: .unverified,
                                     detail: "未验证：充电状态寄存器未应答")
        }
        if charging {
            return VehicleHealthItem(kind: .charging, status: .ok, detail: "充电中")
        }
        switch purpose {
        case .firmwareFlash:
            return VehicleHealthItem(kind: .charging,
                                     status: .warning,
                                     detail: "未接入充电器，刷写期间请保持供电")
        case .themeEnable:
            return VehicleHealthItem(kind: .charging, status: .ok, detail: "未充电")
        }
    }

    private static func normalize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func hex4(_ value: Int) -> String {
        let text = String(value & 0xFFFF, radix: 16, uppercase: true)
        return String(repeating: "0", count: Swift.max(0, 4 - text.count)) + text
    }
}
