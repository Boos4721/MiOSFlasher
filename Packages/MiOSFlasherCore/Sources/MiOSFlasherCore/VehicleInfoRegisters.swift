import Foundation

/// 乐干面协议研究报告（2026-12-21）第六节的只读寄存器集：容量、电池电压、
/// 仪表电量、版本与骑行模式。全部只读（cmd=0x01），绝不写入。
/// 寄存器语义来自脱壳代码证据、未经真机验证，解码带合理性守卫：
/// 不合理读数一律为 nil（展示「未读取」），不推算、不补假值。
public enum VehicleInfoField: String, CaseIterable, Equatable, Sendable {
    case totalCapacity
    case remainingCapacity
    case batteryVoltage
    case dashBattery
    case profile
    case dashVersion
    case colorScreenVersion
    case centralVersion

    public struct Descriptor: Equatable, Sendable {
        public let board: UInt8
        public let register: UInt8
        public let length: Int
        public let timeout: TimeInterval

        public init(board: UInt8, register: UInt8, length: Int, timeout: TimeInterval) {
            self.board = board
            self.register = register
            self.length = length
            self.timeout = timeout
        }
    }

    /// BMS 板（0x10）应答慢，给足 3 秒（build46 电量误读的教训）；其余 1.2 秒。
    public var descriptor: Descriptor {
        switch self {
        case .totalCapacity:
            return Descriptor(board: 0x10, register: 0x1C, length: 2, timeout: 3.0)
        case .profile:
            return Descriptor(board: 0x10, register: 0x00, length: 1, timeout: 3.0)
        case .remainingCapacity:
            return Descriptor(board: 0x01, register: 0x44, length: 2, timeout: 1.2)
        case .batteryVoltage:
            return Descriptor(board: 0x01, register: 0xB1, length: 2, timeout: 1.2)
        case .dashBattery:
            return Descriptor(board: 0x01, register: 0xB5, length: 2, timeout: 1.2)
        case .dashVersion:
            return Descriptor(board: 0x01, register: 0x3D, length: 2, timeout: 1.2)
        case .colorScreenVersion:
            return Descriptor(board: 0x01, register: 0xD1, length: 2, timeout: 1.2)
        case .centralVersion:
            return Descriptor(board: 0x09, register: 0x02, length: 2, timeout: 1.2)
        }
    }
}

/// 一次乐干面只读寄存器探测的解码结果。nil = 未应答或读数不合理。
public struct VehicleInfoReadings: Equatable, Sendable {
    public var totalCapacityAh: Double?
    public var remainingCapacityAh: Double?
    public var batteryVoltageV: Double?
    public var dashBatteryPercent: Double?
    public var profileRaw: Int?
    public var dashVersionRaw: Int?
    public var colorScreenVersionRaw: Int?
    public var centralVersionRaw: Int?
    /// 实际应答并解码成功的字段（诊断用）。
    public var answeredFields: [VehicleInfoField]

    public init(totalCapacityAh: Double? = nil,
                remainingCapacityAh: Double? = nil,
                batteryVoltageV: Double? = nil,
                dashBatteryPercent: Double? = nil,
                profileRaw: Int? = nil,
                dashVersionRaw: Int? = nil,
                colorScreenVersionRaw: Int? = nil,
                centralVersionRaw: Int? = nil,
                answeredFields: [VehicleInfoField] = []) {
        self.totalCapacityAh = totalCapacityAh
        self.remainingCapacityAh = remainingCapacityAh
        self.batteryVoltageV = batteryVoltageV
        self.dashBatteryPercent = dashBatteryPercent
        self.profileRaw = profileRaw
        self.dashVersionRaw = dashVersionRaw
        self.colorScreenVersionRaw = colorScreenVersionRaw
        self.centralVersionRaw = centralVersionRaw
        self.answeredFields = answeredFields
    }

    /// 剩余容量占总容量的百分比（两者都有有效读数时）。
    public var remainingPercent: Double? {
        guard let total = totalCapacityAh, total > 0, let remaining = remainingCapacityAh else { return nil }
        return remaining / total * 100
    }
}

public enum VehicleInfoRegisterDecoder {
    /// 容量寄存器读长 2（两个寄存器字）：应答 ≥4 字节按 u32 小端，
    /// 只有 2 字节按 u16 小端；原始值单位 mAh，÷1000 得 Ah。
    /// 0 或 >1000 Ah 视为不合理读数。
    public static func capacityAh(bytes: [UInt8]) -> Double? {
        let milliAh: Double
        if bytes.count >= 4 {
            milliAh = Double(UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24))
        } else if bytes.count >= 2 {
            milliAh = Double(UInt16(bytes[0]) | (UInt16(bytes[1]) << 8))
        } else {
            return nil
        }
        let ah = milliAh / 1000
        guard ah > 0, ah <= 1000 else { return nil }
        return ah
    }

    /// 电池电压：u16 小端，0.01 V 单位。0 或 >200 V 视为不合理。
    public static func batteryVoltageV(bytes: [UInt8]) -> Double? {
        guard bytes.count >= 2 else { return nil }
        let volts = Double(UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)) * 0.01
        guard volts > 0, volts <= 200 else { return nil }
        return volts
    }

    /// 仪表电量：u16 小端百分比，0...100 之外视为不合理。
    public static func dashBatteryPercent(bytes: [UInt8]) -> Double? {
        guard bytes.count >= 2 else { return nil }
        let percent = Double(UInt16(bytes[0]) | (UInt16(bytes[1]) << 8))
        guard percent >= 0, percent <= 100 else { return nil }
        return percent
    }

    /// 版本寄存器原始值：u16 小端。0 视为未读到版本。
    public static func versionRaw(bytes: [UInt8]) -> Int? {
        guard bytes.count >= 2 else { return nil }
        let raw = Int(UInt16(bytes[0]) | (UInt16(bytes[1]) << 8))
        return raw > 0 ? raw : nil
    }

    /// 骑行模式 PROFILE 原始值：u8。
    public static func profileRaw(bytes: [UInt8]) -> Int? {
        guard let first = bytes.first else { return nil }
        return Int(first)
    }

    /// 把一组寄存器应答组装成读数。剩余容量与总容量交叉守卫：
    /// 剩余 > 总容量 ×1.05 时判定该寄存器语义不符（如返回状态位），
    /// 剩余容量作废为未读取，避免把状态位误报成容量。
    public static func assemble(responses: [VehicleInfoField: [UInt8]?]) -> VehicleInfoReadings {
        var readings = VehicleInfoReadings()
        var answered: [VehicleInfoField] = []

        func bytes(_ field: VehicleInfoField) -> [UInt8]? {
            guard let raw = responses[field], let bytes = raw, !bytes.isEmpty else { return nil }
            return bytes
        }

        if let raw = bytes(.totalCapacity), let value = capacityAh(bytes: raw) {
            readings.totalCapacityAh = value
            answered.append(.totalCapacity)
        }
        if let raw = bytes(.remainingCapacity), let value = capacityAh(bytes: raw) {
            if let total = readings.totalCapacityAh, value > total * 1.05 {
                // 语义不符：不计入应答，剩余容量保持未读取。
            } else {
                readings.remainingCapacityAh = value
                answered.append(.remainingCapacity)
            }
        }
        if let raw = bytes(.batteryVoltage), let value = batteryVoltageV(bytes: raw) {
            readings.batteryVoltageV = value
            answered.append(.batteryVoltage)
        }
        if let raw = bytes(.dashBattery), let value = dashBatteryPercent(bytes: raw) {
            readings.dashBatteryPercent = value
            answered.append(.dashBattery)
        }
        if let raw = bytes(.profile), let value = profileRaw(bytes: raw) {
            readings.profileRaw = value
            answered.append(.profile)
        }
        if let raw = bytes(.dashVersion), let value = versionRaw(bytes: raw) {
            readings.dashVersionRaw = value
            answered.append(.dashVersion)
        }
        if let raw = bytes(.colorScreenVersion), let value = versionRaw(bytes: raw) {
            readings.colorScreenVersionRaw = value
            answered.append(.colorScreenVersion)
        }
        if let raw = bytes(.centralVersion), let value = versionRaw(bytes: raw) {
            readings.centralVersionRaw = value
            answered.append(.centralVersion)
        }
        readings.answeredFields = answered
        return readings
    }
}

/// 车况历史读数（电量/电压小曲线用）。vehicleKey 为脱敏 SN，避免明文落盘。
public struct VehicleInfoHistoryEntry: Codable, Equatable, Sendable {
    public let at: Date
    public let vehicleKey: String
    public let socPercent: Double?
    public let voltageV: Double?
    public let remainingCapacityAh: Double?

    public init(at: Date,
                vehicleKey: String,
                socPercent: Double?,
                voltageV: Double?,
                remainingCapacityAh: Double?) {
        self.at = at
        self.vehicleKey = vehicleKey
        self.socPercent = socPercent
        self.voltageV = voltageV
        self.remainingCapacityAh = remainingCapacityAh
    }
}

public enum VehicleInfoHistory {
    public static let defaultLimit = 200

    /// 追加一条读数并按时间升序保留最近 `limit` 条（纯函数）。
    public static func appending(_ entry: VehicleInfoHistoryEntry,
                                 to entries: [VehicleInfoHistoryEntry],
                                 limit: Int = defaultLimit) -> [VehicleInfoHistoryEntry] {
        var next = entries + [entry]
        next.sort { $0.at < $1.at }
        if next.count > limit {
            next = Array(next.suffix(limit))
        }
        return next
    }

    /// 取某辆车的历史（升序）。serial 为 nil 时返回全部（未连接时展示最近车辆历史）。
    public static func entries(for serial: String?, in entries: [VehicleInfoHistoryEntry]) -> [VehicleInfoHistoryEntry] {
        let sorted = entries.sorted { $0.at < $1.at }
        guard let key = VehicleStatusBuilder.maskedSerial(serial) else { return sorted }
        let filtered = sorted.filter { $0.vehicleKey == key }
        return filtered.isEmpty ? sorted : filtered
    }

    /// 抽取一条数值序列（跳过 nil），供小曲线绘制。
    public static func series(_ entries: [VehicleInfoHistoryEntry],
                              _ pick: (VehicleInfoHistoryEntry) -> Double?) -> [Double] {
        entries.compactMap(pick)
    }
}
