import Foundation

public enum VehicleModelCatalog {
    private static let models: [String: [String]] = [
        "2PDE": ["MzMIX 2025"],
        "2PDA": ["MzMAX 2025", "MMAX2 110P"],
        "0WDA": ["MzMIX 2024"],
        "2PDD": ["Mz110"],
        "2VDA": ["MMAX110 Mk2"],
        "1RDA": ["MMAX2 110P"],
        "1RDF": ["MMAX2 110P EVA"],
        "N4DE": ["Dz110P"],
        "N4DI": ["Dz110P Mk2"],
        "1PDB": ["Kz110"],
        "0KDK": ["F2z110 MAX"],
        "0MDA": ["Cz90"],
        "26DA": ["Fz1 60"],
        "36DC": ["Fz3 30"],
        "36DB": ["Fz3 110"],
        "3QDB": ["Fz5 110"],
        "4LDA": ["M5 / Mz3 30"],
        "4LDB": ["M5 / Mz3 30 闪骑"],
        "2HDC": ["N3 70c"],
        "23DG": ["M3"],
    ]

    private static func isSerialShaped(_ normalized: String) -> Bool {
        guard normalized.count == 14 else { return false }
        return normalized.unicodeScalars.allSatisfy { scalar in
            (0x30...0x39).contains(scalar.value) || (0x41...0x5A).contains(scalar.value)
        }
    }

    /// True when `raw` (after trim + uppercase) is a 14-character `[A-Z0-9]` serial.
    public static func isSerial(_ raw: String?) -> Bool {
        guard let raw = raw else { return false }
        return isSerialShaped(raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    public static func displayName(serial: String?) -> String? {
        guard let serial = serial else { return nil }
        let normalized = serial.trimmingCharacters(in: .whitespaces).uppercased()
        // Only a bare 4-character catalog prefix or a full 14-character serial resolves; malformed shapes (13/15 chars,…
        guard normalized.count == 4 || isSerialShaped(normalized) else { return nil }
        let prefix = String(normalized.prefix(4))
        if let names = models[prefix], !names.isEmpty {
            var seen = [String]()
            for name in names where !seen.contains(name) {
                seen.append(name)
            }
            return seen.joined(separator: " / ")
        }
        guard isSerialShaped(normalized) else { return nil }
        return "九号车型 · \(prefix)"
    }

    public static func looksLikeNinebotName(_ name: String?) -> Bool {
        guard let name = name, !name.isEmpty else { return false }
        let upper = name.trimmingCharacters(in: .whitespaces).uppercased()
        if upper.hasPrefix("NB") || upper.hasPrefix("NINEBOT") || upper.hasPrefix("SEGWAY") {
            return true
        }
        if isSerialShaped(upper) {
            return true
        }
        // Bare catalog prefixes (exactly 4 chars) still count as Ninebot names; longer strings must be serial-shaped (ha…
        guard upper.count == 4 else { return false }
        return models[upper] != nil
    }
}

public enum NinebotVersion {
    /// 0x025F -> "2.5.15" (nibble packed major.minor.patch)
    public static func format(_ raw: Int) -> String {
        let major = (raw >> 8) & 0xF
        let minor = (raw >> 4) & 0xF
        let patch = raw & 0xF
        return "\(major).\(minor).\(patch)"
    }

    public static let tft215Raw = 607 // 0x025F

    /// 车机寄存器版本分量（nibble 打包）。
    public static func components(raw: Int) -> (major: Int, minor: Int, patch: Int) {
        ((raw >> 8) & 0xF, (raw >> 4) & 0xF, raw & 0xF)
    }

    /// D2X5 包头 fwVer 分量（三字节 major.minor.patch）；未知/强制包（-1）返回 nil。
    public static func packageComponents(firmwareVersion: Int32) -> (major: Int, minor: Int, patch: Int)? {
        guard firmwareVersion >= 0 else { return nil }
        let value = UInt32(bitPattern: firmwareVersion)
        guard value >> 24 == 0 else { return nil }
        return (Int((value >> 16) & 0xFF), Int((value >> 8) & 0xFF), Int(value & 0xFF))
    }

    public static func formatPackage(firmwareVersion: Int32) -> String {
        guard let c = packageComponents(firmwareVersion: firmwareVersion) else { return "未知" }
        return "\(c.major).\(c.minor).\(c.patch)"
    }
}

/// 当前 TFT 与目标固件包的版本关系（build80：低版本升级与高版本强制降级均强警告放行）。
public enum TftVersionChange: Equatable, Sendable {
    case equal
    case upgrade
    case downgrade

    public static func between(currentRaw: Int, targetFirmwareVersion: Int32) -> TftVersionChange? {
        guard let target = NinebotVersion.packageComponents(firmwareVersion: targetFirmwareVersion) else { return nil }
        let current = NinebotVersion.components(raw: currentRaw)
        let a = [current.major, current.minor, current.patch]
        let b = [target.major, target.minor, target.patch]
        if a == b { return .equal }
        return a.lexicographicallyPrecedes(b) ? .upgrade : .downgrade
    }

    /// 跨版本强警告文案（升级与降级同级：强警告 + 二次确认，不轻放行）；同版本为 nil。
    public func strongWarning(currentRaw: Int, targetFirmwareVersion: Int32) -> String? {
        let current = NinebotVersion.format(currentRaw)
        let target = NinebotVersion.formatPackage(firmwareVersion: targetFirmwareVersion)
        switch self {
        case .equal:
            return nil
        case .upgrade:
            return "强警告：当前 TFT \(current)，目标固件 \(target)，将跨版本升级。跨版本刷写存在仪表无法启动、功能/主题不兼容的风险；刷写期间保持供电、不要断开热点/蓝牙、不要关机或远离车辆。失败时回滚路线：重新连接后刷「原厂 2.5.15 回滚包」或原版本固件；若仪表无法开机联网，本 App 无法回滚，需拆机/售后救援。勾选确认并再次点击继续，即二次确认承担该风险。"
        case .downgrade:
            return "强警告：当前 TFT \(current)，目标固件 \(target)，将强制降级。降级可能丢失新版本功能、主题/寄存器不兼容，甚至仪表无法启动；刷写期间保持供电、不要断开热点/蓝牙、不要关机或远离车辆。失败时回滚路线：重新连接后刷回原高版本固件或「原厂 2.5.15 回滚包」；若仪表无法开机联网，本 App 无法回滚，需拆机/售后救援。勾选确认并再次点击继续，即二次确认承担该风险。"
        }
    }
}

public struct VehicleIdentity: Equatable, Sendable {
    public let savedKeyOnVehicle: Bool
    public let authParameter: [UInt8]
    public let serialBytes: [UInt8]
    public let serial: String

    public var modelName: String? {
        return VehicleModelCatalog.displayName(serial: serial)
    }

    /// Builds the identity from a 0x5B handshake reply, tolerating dashboards whose SN segment is missing or shifted…
    public static func make(savedKeyOnVehicle: Bool,
                            authParameter: [UInt8],
                            responseFrame: [UInt8],
                            deviceName: String) throws -> (identity: VehicleIdentity, source: String) {
        guard let resolved = NinebotText.resolveSerial(responseFrame: responseFrame, deviceName: deviceName) else {
            throw NinebotError.validation("车辆未返回有效的 14 字节 SN，且蓝牙广播名也不是 SN")
        }
        let identity = try VehicleIdentity(savedKeyOnVehicle: savedKeyOnVehicle,
                                           authParameter: authParameter,
                                           serialBytes: resolved.bytes)
        return (identity, resolved.source)
    }

    public init(savedKeyOnVehicle: Bool, authParameter: [UInt8], serialBytes: [UInt8]) throws {
        self.savedKeyOnVehicle = savedKeyOnVehicle
        self.authParameter = authParameter
        self.serialBytes = serialBytes
        let raw = String(decoding: serialBytes, as: UTF8.self).replacingOccurrences(of: "\u{0}", with: "")
        self.serial = raw.trimmingCharacters(in: .whitespaces).uppercased()
        guard serial.count == 14, serial.range(of: "^[A-Z0-9]{14}$", options: .regularExpression) != nil else {
            throw NinebotError.validation("车辆未返回有效的 14 字节 SN: \(serial)")
        }
    }
}

public struct TftWifiInfo: Equatable, Sendable {
    public let ssid: String
    public let password: String
    public let ip: String
    public let otaPort: Int

    public init(ssid: String, password: String, ip: String, otaPort: Int) {
        self.ssid = ssid
        self.password = password
        self.ip = ip
        self.otaPort = otaPort
    }
}

public enum NinebotText {
    /// Normalises a candidate SN: drops NUL padding, trims, upper-cases and requires exactly 14 `[A-Z0-9]` characters…
    public static func normalizedSerial(_ raw: [UInt8]) -> String? {
        var text = ""
        for byte in raw where byte != 0 {
            text.append(Character(UnicodeScalar(byte)))
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count == 14,
              trimmed.range(of: "^[A-Z0-9]{14}$", options: .regularExpression) != nil else {
            return nil
        }
        return trimmed
    }

    /// Resolves the vehicle SN from the 0x5B handshake reply.The Android app reads it at `frame[23..<37]` and fails h…
    public static func resolveSerial(responseFrame: [UInt8], deviceName: String) -> (bytes: [UInt8], source: String)? {
        if responseFrame.count >= 37, let serial = normalizedSerial(Array(responseFrame[23..<37])) {
            return (Array(serial.utf8), "0x5B 应答")
        }
        if let serial = scannedSerial(responseFrame) {
            return (Array(serial.utf8), "0x5B 应答内扫描")
        }
        if let serial = normalizedSerial(Array(deviceName.utf8)) {
            return (Array(serial.utf8), "蓝牙广播名")
        }
        return nil
    }

    /// Scans from just before the documented SN offset so a ±2 byte shift caused by a trailer-length mismatch still r…
    private static func scannedSerial(_ frame: [UInt8]) -> String? {
        guard frame.count >= 35 else { return nil }
        var run = [UInt8]()
        for index in 21..<frame.count {
            let byte = frame[index]
            let isAlphanumeric = (0x30...0x39).contains(byte)
                || (0x41...0x5A).contains(byte)
                || (0x61...0x7A).contains(byte)
            if isAlphanumeric {
                run.append(byte)
                if run.count > 14 { run.removeFirst() }
                if run.count == 14, let serial = normalizedSerial(run) {
                    return serial
                }
            } else {
                run.removeAll(keepingCapacity: true)
            }
        }
        return nil
    }

    public static func trimNullAscii(_ raw: [UInt8]) -> String {
        guard !raw.isEmpty else { return "" }
        var end = raw.count
        if let zero = raw.firstIndex(of: 0) { end = zero }
        let text = String(decoding: raw[0..<end], as: UTF8.self)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parseIPv4(_ raw: [UInt8]) -> String? {
        guard raw.count >= 4 else { return nil }
        let b0 = Int(raw[0]), b1 = Int(raw[1]), b2 = Int(raw[2]), b3 = Int(raw[3])
        if b0 == 0 && b1 == 0 && b2 == 0 && b3 == 0 { return "0.0.0.0" }
        let forwardIsPrivate = (b0 == 192 && b1 == 168) || b0 == 10 || (b0 == 172 && b1 >= 16 && b1 <= 31)
        let reverseIsPrivate = (b3 == 192 && b2 == 168) || b3 == 10 || (b3 == 172 && b2 >= 16 && b2 <= 31)
        if forwardIsPrivate || !reverseIsPrivate {
            return "\(b0).\(b1).\(b2).\(b3)"
        }
        return "\(b3).\(b2).\(b1).\(b0)"
    }
}

/// TFT A/B 分区刷写口径（build80）：Wi-Fi OTA BEGIN 只带整包大小+MD5，协议无分区选择字段，
/// 也无当前激活分区可读寄存器；车机自动写入非激活分区（A 激活写 B、B 激活写 A）并在重启后切换，
/// 因此两种激活状态都可刷，App 不按激活分区限制。
public enum TftPartition: String, Equatable, Sendable {
    case a = "A"
    case b = "B"
    public var other: TftPartition { self == .a ? .b : .a }
}

public enum TftPartitionPolicy {
    /// 目标分区 = 非激活分区；激活分区未知时由车机自动选择。
    public static func targetPartition(active: TftPartition?) -> TftPartition? {
        active?.other
    }

    public static func displayLine(active: TftPartition?) -> String {
        if let active, let target = targetPartition(active: active) {
            return "当前激活 \(active.rawValue) 分区，目标 \(target.rawValue) 分区（车机自动写入非激活分区并切换）"
        }
        return "A/B 分区均可刷：当前激活分区协议不可读，车机自动写入非激活分区（A 激活写 B、B 激活写 A）并切换"
    }

    public static let warningSuffix = "分区：A/B 均可刷，车机自动写入非激活分区并在重启后切换，刷写中不要断电。"
}

/// TFT 版本检查单一判定（build80 优化）：体检、刷机硬门槛、一键刷机确认面板共用，
/// 消除三处重复口径。输入当前版本/目标包版本/分区/场景，输出正常/升级强警告/降级强警告/阻止及文案。
public enum TftVersionScene: Equatable, Sendable {
    case firmwareFlash
    case themeEnable
    public var label: String { self == .firmwareFlash ? "固件刷写" : "主题启用" }
}

public enum TftVersionVerdict: Equatable, Sendable {
    case ok
    case upgradeStrongWarning
    case downgradeStrongWarning
    case blocked
}

public struct TftVersionDecision: Equatable, Sendable {
    public let verdict: TftVersionVerdict
    public let detail: String
    /// 判定依据（写入日志）：当前/目标/场景/分区。
    public let basis: String
    public var isBlocked: Bool { verdict == .blocked }
    public var requiresSecondConfirmation: Bool {
        verdict == .upgradeStrongWarning || verdict == .downgradeStrongWarning
    }
}

public enum TftVersionCheck {
    /// 当前版本寄存器容错：nil/负数/超出 nibble 范围/major 为 0 或异常大，一律未知，不误判为低版本。
    public static func validCurrentRaw(_ raw: Int?) -> Int? {
        guard let raw, raw > 0, raw <= 0xFFF else { return nil }
        let major = NinebotVersion.components(raw: raw).major
        guard (1...9).contains(major) else { return nil }
        return raw
    }

    /// 目标包版本容错：强制包 -1、顶字节非零、major 为 0 或异常大，一律未知。
    public static func validTargetVersion(_ firmwareVersion: Int32?) -> Int32? {
        guard let firmwareVersion,
              let c = NinebotVersion.packageComponents(firmwareVersion: firmwareVersion),
              (1...9).contains(c.major) else { return nil }
        return firmwareVersion
    }

    public static func evaluate(currentRaw: Int?,
                                targetFirmwareVersion: Int32?,
                                isForced: Bool = false,
                                activePartition: TftPartition? = nil,
                                scene: TftVersionScene) -> TftVersionDecision {
        let partitionLine = TftPartitionPolicy.displayLine(active: activePartition)
        let targetLabel = validTargetVersion(targetFirmwareVersion)
            .map { NinebotVersion.formatPackage(firmwareVersion: $0) } ?? "未知"
        func basis(current: String) -> String {
            "判定依据：当前 \(current) / 目标 \(targetLabel) / 场景 \(scene.label) / \(partitionLine)"
        }
        guard let raw = validCurrentRaw(currentRaw) else {
            return TftVersionDecision(verdict: .blocked,
                                      detail: "未读取到有效的 TFT 版本寄存器，无法确认当前版本，已拒绝",
                                      basis: basis(current: "未知"))
        }
        let formatted = "\(NinebotVersion.format(raw)) (0x\(String(format: "%04X", raw)))"
        let b = basis(current: formatted)
        // 主题启用不放行跨版本：主题依赖 2.5.15 寄存器。
        if scene == .themeEnable {
            if raw == NinebotVersion.tft215Raw {
                return TftVersionDecision(verdict: .ok, detail: formatted, basis: b)
            }
            return TftVersionDecision(verdict: .blocked,
                                      detail: "检测到 \(formatted)，主题依赖 2.5.15 (0x025F) 寄存器，请先刷固件升级/降级到 2.5.15 再启用主题",
                                      basis: b)
        }
        // 强制包维持既有口径：仅当前 2.5.15。
        if isForced {
            if raw == NinebotVersion.tft215Raw {
                return TftVersionDecision(verdict: .ok, detail: "\(formatted)；\(partitionLine)", basis: b)
            }
            return TftVersionDecision(verdict: .blocked,
                                      detail: "检测到 \(formatted)，强制刷入仅 2.5.15 (0x025F) 可继续",
                                      basis: b)
        }
        guard let target = validTargetVersion(targetFirmwareVersion),
              let change = TftVersionChange.between(currentRaw: raw, targetFirmwareVersion: target) else {
            if raw == NinebotVersion.tft215Raw {
                return TftVersionDecision(verdict: .ok, detail: "\(formatted)；\(partitionLine)", basis: b)
            }
            return TftVersionDecision(verdict: .blocked,
                                      detail: "检测到 \(formatted)，未取得目标固件包版本，无法判断升级/降级",
                                      basis: b)
        }
        switch change {
        case .equal:
            return TftVersionDecision(verdict: .ok, detail: "\(formatted)；\(partitionLine)", basis: b)
        case .upgrade, .downgrade:
            let warning = (change.strongWarning(currentRaw: raw, targetFirmwareVersion: target) ?? "")
                + TftPartitionPolicy.warningSuffix
            return TftVersionDecision(verdict: change == .upgrade ? .upgradeStrongWarning : .downgradeStrongWarning,
                                      detail: warning, basis: b)
        }
    }
}
