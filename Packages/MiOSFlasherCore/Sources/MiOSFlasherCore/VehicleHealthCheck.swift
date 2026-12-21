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
    case battery
    case linkQuality
    case serialMatch
    case activeSlot
    case charging

    public var title: String {
        switch self {
        case .tftVersion: return "TFT 固件版本"
        case .battery: return "车辆电量"
        case .linkQuality: return "BLE 链路质量"
        case .serialMatch: return "车辆 SN 一致性"
        case .activeSlot: return "当前激活槽位主题"
        case .charging: return "充电状态"
        }
    }

    public var logKey: String {
        switch self {
        case .tftVersion: return "TFT版本"
        case .battery: return "车辆电量"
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

/// Read-only observations passed to the evaluator. `nil` means the item could
/// not be verified (probe did not answer / unavailable) and is shown as 未验证.
public struct VehicleHealthInput: Equatable, Sendable {
    public var purpose: VehicleHealthPurpose
    public var tftVersionRaw: Int?
    public var batteryPercent: Double?
    public var rssi: Int?
    public var connectedSN: String?
    public var targetSN: String?
    public var activeSlot: Int?
    public var activeSlotTitle: String?
    public var charging: Bool?

    public init(purpose: VehicleHealthPurpose,
                tftVersionRaw: Int? = nil,
                batteryPercent: Double? = nil,
                rssi: Int? = nil,
                connectedSN: String? = nil,
                targetSN: String? = nil,
                activeSlot: Int? = nil,
                activeSlotTitle: String? = nil,
                charging: Bool? = nil) {
        self.purpose = purpose
        self.tftVersionRaw = tftVersionRaw
        self.batteryPercent = batteryPercent
        self.rssi = rssi
        self.connectedSN = connectedSN
        self.targetSN = targetSN
        self.activeSlot = activeSlot
        self.activeSlotTitle = activeSlotTitle
        self.charging = charging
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

/// Pure verdict logic for the pre-flash / pre-enable read-only vehicle check.
///
/// Rules:
/// - Red (abnormal, blocks) only for hard facts: wrong TFT version, SN mismatch,
///   and metered battery critically low (0% < battery <10%) for firmware flash.
/// - A battery reading of exactly 0% means no metering module answered with a
///   real charge level (swap-battery models read 0% while every other register
///   responds normally). That is a warning requiring explicit confirmation,
///   never a hard block: a truly empty battery could not power the BLE link
///   that produced the reading.
/// - Missing/unverified observations are marked 未验证 and never hard-block;
///   they downgrade the verdict to warning, which requires explicit confirmation.
/// - Warnings (low battery 10-19%, weak BLE RSSI, not charging for flash) also
///   require explicit confirmation.
public enum VehicleHealthEvaluator {
    public static let batteryWarningPercent: Double = 20
    public static let batteryCriticalFlashPercent: Double = 10
    public static let rssiGoodThreshold: Int = -70
    public static let rssiWeakThreshold: Int = -85

    public static func evaluate(_ input: VehicleHealthInput,
                                now: Date = Date()) -> VehicleHealthReport {
        let items: [VehicleHealthItem] = [
            tftVersionItem(input.tftVersionRaw),
            batteryItem(input),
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

    private static func tftVersionItem(_ raw: Int?) -> VehicleHealthItem {
        guard let raw else {
            return VehicleHealthItem(kind: .tftVersion,
                                     status: .unverified,
                                     detail: "未验证：未读到 TFT 版本寄存器")
        }
        let formatted = "\(NinebotVersion.format(raw)) (0x\(hex4(raw)))"
        if raw == NinebotVersion.tft215Raw {
            return VehicleHealthItem(kind: .tftVersion, status: .ok, detail: formatted)
        }
        return VehicleHealthItem(kind: .tftVersion,
                                 status: .abnormal,
                                 detail: "检测到 \(formatted)，仅 2.5.15 (0x025F) 可继续",
                                 hardBlock: true)
    }

    private static func batteryItem(_ input: VehicleHealthInput) -> VehicleHealthItem {
        let percent = input.batteryPercent
        let purpose = input.purpose
        guard let percent, percent.isFinite else {
            return VehicleHealthItem(kind: .battery,
                                     status: .unverified,
                                     detail: "未验证：电量寄存器未应答")
        }
        let clamped = Swift.min(100, Swift.max(0, percent))
        let label = String(format: "%.0f%%", clamped)
        // 读数恰为 0%：无计量模块（换电车型）的特征读数。其他寄存器正常应答
        // 时判定为换电车型；即使其他寄存器也未应答，0% 读数本身来自一次成功
        // 的 BLE 读取，真没电的车辆无法给出该读数。两种情况都只警告、需显式
        // 确认，绝不硬阻止；硬阻止只针对有计量读数且低于 10%。
        if clamped <= 0 {
            let othersRespond = input.tftVersionRaw != nil
                || input.charging != nil
                || input.activeSlot != nil
                || input.rssi != nil
                || !(input.connectedSN?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            return VehicleHealthItem(
                kind: .battery,
                status: .warning,
                detail: othersRespond
                    ? "未检测到电量计量（换电车型），请自行确认电量充足"
                    : "电量读数为 0 且其他寄存器未应答，无法确认计量状态，请自行确认电量充足")
        }
        switch purpose {
        case .firmwareFlash:
            if clamped < batteryCriticalFlashPercent {
                return VehicleHealthItem(kind: .battery,
                                         status: .abnormal,
                                         detail: "电量 \(label) 低于 10%，禁止刷机",
                                         hardBlock: true)
            }
            if clamped < batteryWarningPercent {
                return VehicleHealthItem(kind: .battery,
                                         status: .warning,
                                         detail: "电量 \(label) 偏低，建议充电后再刷机")
            }
            return VehicleHealthItem(kind: .battery, status: .ok, detail: label)
        case .themeEnable:
            if clamped < batteryWarningPercent {
                return VehicleHealthItem(kind: .battery,
                                         status: .warning,
                                         detail: "电量 \(label) 偏低，建议充电后再启用")
            }
            return VehicleHealthItem(kind: .battery, status: .ok, detail: label)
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
        guard let connected, !connected.isEmpty, let target, !target.isEmpty else {
            return VehicleHealthItem(kind: .serialMatch,
                                     status: .unverified,
                                     detail: "未验证：缺少已连接 SN 或目标 SN")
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
