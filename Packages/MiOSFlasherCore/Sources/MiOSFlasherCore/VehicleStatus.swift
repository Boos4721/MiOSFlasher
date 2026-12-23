import Foundation

/// 只读车况页（build47）的纯展示模型：把连接状态、版本、BLE 链路与
/// 只读遥测采样整理成可测试的行/分区。未应答或无效的采样一律显示
/// 「未读取」，不推算、不补假值（与路测看板的数据诚实性规则一致）。
public enum VehicleStatusTone: String, Codable, Equatable, Sendable {
    case neutral
    case good
    case warning
    case bad
    case info
}

public struct VehicleStatusRow: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let value: String
    public let detail: String?
    public let icon: String
    public let tone: VehicleStatusTone

    public init(id: String,
                title: String,
                value: String,
                detail: String? = nil,
                icon: String,
                tone: VehicleStatusTone = .neutral) {
        self.id = id
        self.title = title
        self.value = value
        self.detail = detail
        self.icon = icon
        self.tone = tone
    }
}

public struct VehicleStatusSection: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let icon: String
    public let rows: [VehicleStatusRow]

    public init(id: String,
                title: String,
                subtitle: String? = nil,
                icon: String,
                rows: [VehicleStatusRow]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.rows = rows
    }
}

public struct VehicleStatusSnapshot: Codable, Equatable, Sendable {
    public let capturedAt: Date
    public let headline: String
    public let subheadline: String
    public let sections: [VehicleStatusSection]
    public let verifiedFieldCount: Int
    public let missingFieldCount: Int
    public let isStale: Bool
    public let sourceLabel: String
    /// 本车历史读数（升序），供电池小曲线绘制；不足 2 点时为空。
    public let history: [VehicleInfoHistoryEntry]

    public init(capturedAt: Date,
                headline: String,
                subheadline: String,
                sections: [VehicleStatusSection],
                verifiedFieldCount: Int,
                missingFieldCount: Int,
                isStale: Bool,
                sourceLabel: String,
                history: [VehicleInfoHistoryEntry] = []) {
        self.capturedAt = capturedAt
        self.headline = headline
        self.subheadline = subheadline
        self.sections = sections
        self.verifiedFieldCount = verifiedFieldCount
        self.missingFieldCount = missingFieldCount
        self.isStale = isStale
        self.sourceLabel = sourceLabel
        self.history = history
    }

    /// 上次连接车辆信息缓存的来源标签（build55）：未连接时展示落盘快照用。
    public static let cachedLastConnectedSourceLabel = "上次连接车辆信息（缓存）"

    public var isCachedLastConnected: Bool {
        sourceLabel == Self.cachedLastConnectedSourceLabel
    }

    /// 转成「上次连接」缓存展示态：保留捕获时间与全部读数，标记过期与缓存来源，
    /// 避免把旧读数误认为实时数据。
    public func asCachedLastConnected() -> VehicleStatusSnapshot {
        VehicleStatusSnapshot(capturedAt: capturedAt,
                              headline: headline,
                              subheadline: subheadline,
                              sections: sections,
                              verifiedFieldCount: verifiedFieldCount,
                              missingFieldCount: missingFieldCount,
                              isStale: true,
                              sourceLabel: Self.cachedLastConnectedSourceLabel,
                              history: history)
    }

    public func row(id: String) -> VehicleStatusRow? {
        for section in sections {
            if let row = section.rows.first(where: { $0.id == id }) {
                return row
            }
        }
        return nil
    }
}

/// 车况页的只读观测输入。`nil` 表示未读取/未应答，展示层统一为「未读取」。
public struct VehicleStatusInput: Equatable, Sendable {
    public var capturedAt: Date
    public var authenticated: Bool
    public var hasIdentity: Bool
    public var scanning: Bool
    public var bluetoothReady: Bool
    public var statusText: String
    public var serial: String?
    public var modelName: String?
    public var savedKeyOnVehicle: Bool?
    public var tftVersionRaw: Int?
    public var disVersionRaw: Int?
    public var rssi: Int?
    public var encryptionHeadroom: Int?
    public var sample: TelemetrySample?
    public var sampleAgeSeconds: Double?
    public var verifiedFields: [TelemetryRegisterCandidate.Field]
    public var missingFields: [TelemetryRegisterCandidate.Field]
    public var activeSlot: Int?
    public var activeSlotTitle: String?
    public var wifiSSID: String?
    public var wifiIP: String?
    public var wifiPort: Int?
    public var wifiStatus: String?
    public var sourceLabel: String
    /// 乐干面协议只读寄存器读数（容量/电池电压/仪表电量/版本/骑行模式）。
    public var infoReadings: VehicleInfoReadings?
    /// 本车历史读数（电量/电压小曲线用），按时间升序。
    public var history: [VehicleInfoHistoryEntry]

    public init(capturedAt: Date = Date(),
                authenticated: Bool = false,
                hasIdentity: Bool = false,
                scanning: Bool = false,
                bluetoothReady: Bool = false,
                statusText: String = "未连接车辆",
                serial: String? = nil,
                modelName: String? = nil,
                savedKeyOnVehicle: Bool? = nil,
                tftVersionRaw: Int? = nil,
                disVersionRaw: Int? = nil,
                rssi: Int? = nil,
                encryptionHeadroom: Int? = nil,
                sample: TelemetrySample? = nil,
                sampleAgeSeconds: Double? = nil,
                verifiedFields: [TelemetryRegisterCandidate.Field] = [],
                missingFields: [TelemetryRegisterCandidate.Field] = [],
                activeSlot: Int? = nil,
                activeSlotTitle: String? = nil,
                wifiSSID: String? = nil,
                wifiIP: String? = nil,
                wifiPort: Int? = nil,
                wifiStatus: String? = nil,
                sourceLabel: String = "本次只读探测",
                infoReadings: VehicleInfoReadings? = nil,
                history: [VehicleInfoHistoryEntry] = []) {
        self.capturedAt = capturedAt
        self.authenticated = authenticated
        self.hasIdentity = hasIdentity
        self.scanning = scanning
        self.bluetoothReady = bluetoothReady
        self.statusText = statusText
        self.serial = serial
        self.modelName = modelName
        self.savedKeyOnVehicle = savedKeyOnVehicle
        self.tftVersionRaw = tftVersionRaw
        self.disVersionRaw = disVersionRaw
        self.rssi = rssi
        self.encryptionHeadroom = encryptionHeadroom
        self.sample = sample
        self.sampleAgeSeconds = sampleAgeSeconds
        self.verifiedFields = verifiedFields
        self.missingFields = missingFields
        self.activeSlot = activeSlot
        self.activeSlotTitle = activeSlotTitle
        self.wifiSSID = wifiSSID
        self.wifiIP = wifiIP
        self.wifiPort = wifiPort
        self.wifiStatus = wifiStatus
        self.sourceLabel = sourceLabel
        self.infoReadings = infoReadings
        self.history = history
    }
}

public enum VehicleStatusBuilder {
    public static let staleThresholdSeconds: Double = 5
    public static let lowHeadroomThreshold: Int = 1500

    public static func build(_ input: VehicleStatusInput) -> VehicleStatusSnapshot {
        let fields = resolvedFields(input)
        let sample = input.sample
        let isStale = sample != nil && (input.sampleAgeSeconds ?? 0) > staleThresholdSeconds
        let modelName = input.modelName ?? VehicleModelCatalog.displayName(serial: input.serial)
        let headline = modelName ?? maskedSerial(input.serial) ?? "未连接车辆"
        let connection = connectionRow(input)
        let battery = batteryRow(sample)
        let speed = speedRow(sample)

        var subParts: [String] = [connection.value]
        if battery.value != "未读取" { subParts.append("电量 \(battery.value)") }
        if speed.value != "未读取" { subParts.append(speed.value) }
        if isStale { subParts.append("采样可能过期") }

        let sections: [VehicleStatusSection] = [
            VehicleStatusSection(id: "overview",
                                 title: "车辆概览",
                                 subtitle: "连接与身份（SN 脱敏显示）",
                                 icon: "car.fill",
                                 rows: [
                                    connection,
                                    VehicleStatusRow(id: "model",
                                                     title: "车型",
                                                     value: modelName ?? "未识别",
                                                     detail: input.serial == nil ? "连接车辆后读取 SN 并识别车型" : "按 SN 前缀识别",
                                                     icon: "car.fill",
                                                     tone: modelName == nil ? .neutral : .info),
                                    VehicleStatusRow(id: "serial",
                                                     title: "车辆 SN",
                                                     value: maskedSerial(input.serial) ?? "未读取",
                                                     detail: input.serial == nil ? "尚未连接车辆" : "车况页脱敏显示；完整 SN 见连接卡",
                                                     icon: "barcode",
                                                     tone: input.serial == nil ? .neutral : .info),
                                    savedKeyRow(input),
                                    freshnessRow(input, isStale: isStale),
                                 ]),
            VehicleStatusSection(id: "firmware",
                                 title: "版本与链路",
                                 subtitle: "TFT / DIS 版本与 BLE 只读链路状态",
                                 icon: "cpu",
                                 rows: [
                                    tftRow(input.tftVersionRaw),
                                    disRow(input.disVersionRaw),
                                    versionRow(id: "dashVersion", title: "表盘版本",
                                               raw: input.infoReadings?.dashVersionRaw,
                                               detail: "DIS 只读寄存器 0x3D", icon: "dial.medium"),
                                    versionRow(id: "colorScreenVersion", title: "彩屏版本",
                                               raw: input.infoReadings?.colorScreenVersionRaw,
                                               detail: "DIS 只读寄存器 0xD1", icon: "rectangle.inset.filled"),
                                    versionRow(id: "centralVersion", title: "中控版本",
                                               raw: input.infoReadings?.centralVersionRaw,
                                               detail: "中控只读寄存器 0x09/0x02", icon: "cpu.fill"),
                                    rssiRow(input.rssi),
                                    headroomRow(input.encryptionHeadroom),
                                    wifiRow(input),
                                 ]),
            VehicleStatusSection(id: "battery",
                                 title: "电量与动力",
                                 subtitle: "电量只用 BMS/BFG 读数；未应答显示未读取",
                                 icon: "battery.100",
                                 rows: [
                                    battery,
                                    dashBatteryRow(input.infoReadings),
                                    voltageRow(sample, readings: input.infoReadings),
                                    totalCapacityRow(input.infoReadings),
                                    remainingCapacityRow(input.infoReadings),
                                    boolRow(id: "charging", title: "充电状态", value: sample?.charging,
                                            onText: "充电中", offText: "未充电", icon: "bolt.fill",
                                            onTone: .info, offTone: .neutral),
                                    motorTempRow(sample),
                                 ]),
            VehicleStatusSection(id: "drive",
                                 title: "行驶与灯光",
                                 subtitle: "速度、档位、里程与灯光状态（只读采样）",
                                 icon: "gauge",
                                 rows: [
                                    speed,
                                    gearRow(sample),
                                    profileRow(input.infoReadings),
                                    odometerRow(sample),
                                    tripRow(sample),
                                    boolRow(id: "turnLeft", title: "左转向", value: sample?.turnLeft,
                                            onText: "开", offText: "关", icon: "arrow.left.circle", onTone: .info),
                                    boolRow(id: "turnRight", title: "右转向", value: sample?.turnRight,
                                            onText: "开", offText: "关", icon: "arrow.right.circle", onTone: .info),
                                    boolRow(id: "hazard", title: "双闪", value: sample?.hazard,
                                            onText: "开", offText: "关", icon: "exclamationmark.triangle", onTone: .warning),
                                    boolRow(id: "beam", title: "大灯", value: sample?.beamOn,
                                            onText: "开", offText: "关", icon: "lightbulb", onTone: .info),
                                 ]),
            VehicleStatusSection(id: "theme",
                                 title: "主题与寄存器",
                                 subtitle: "当前激活主题只读目录；寄存器应答情况来自只读探测",
                                 icon: "paintpalette.fill",
                                 rows: [
                                    activeThemeRow(input),
                                    verifiedRow(fields.verified),
                                    missingRow(fields.missing),
                                 ]),
        ]

        return VehicleStatusSnapshot(capturedAt: input.capturedAt,
                                     headline: headline,
                                     subheadline: subParts.joined(separator: " · "),
                                     sections: sections,
                                     verifiedFieldCount: fields.verified.count,
                                     missingFieldCount: fields.missing.count,
                                     isStale: isStale,
                                     sourceLabel: input.sourceLabel,
                                     history: VehicleInfoHistory.entries(for: input.serial, in: input.history))
    }

    /// 脱敏 SN：保留前 4 位与后 4 位，中间隐藏。短于 8 位时整体隐藏。
    public static func maskedSerial(_ serial: String?) -> String? {
        guard let serial else { return nil }
        let normalized = serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return nil }
        guard normalized.count >= 8 else { return "已隐藏" }
        return "\(normalized.prefix(4))******\(normalized.suffix(4))"
    }

    public static func fieldName(_ field: TelemetryRegisterCandidate.Field) -> String {
        switch field {
        case .speedKmh: return "速度"
        case .gear: return "档位"
        case .batteryPercent: return "电量"
        case .turnLeft: return "左转向"
        case .turnRight: return "右转向"
        case .hazard: return "双闪"
        case .beamOn: return "大灯"
        case .charging: return "充电"
        case .voltageV: return "电压"
        case .motorTempC: return "电机温度"
        case .odometerKm: return "总里程"
        case .tripKm: return "单次里程"
        }
    }

    // MARK: - Rows

    private static func connectionRow(_ input: VehicleStatusInput) -> VehicleStatusRow {
        if input.authenticated {
            return VehicleStatusRow(id: "connection", title: "连接状态", value: "已连接并认证",
                                    detail: input.statusText, icon: "checkmark.shield.fill", tone: .good)
        }
        if input.hasIdentity {
            return VehicleStatusRow(id: "connection", title: "连接状态", value: "已连接未认证",
                                    detail: "完成配对/自动登录后可刷新完整车况", icon: "lock.open.fill", tone: .warning)
        }
        if input.scanning {
            return VehicleStatusRow(id: "connection", title: "连接状态", value: "扫描中",
                                    detail: input.statusText, icon: "dot.radiowaves.left.and.right", tone: .info)
        }
        if !input.bluetoothReady {
            return VehicleStatusRow(id: "connection", title: "连接状态", value: "蓝牙未就绪",
                                    detail: "请先在系统设置中开启蓝牙", icon: "bluetooth", tone: .warning)
        }
        return VehicleStatusRow(id: "connection", title: "连接状态", value: "未连接",
                                detail: "在「刷机」页扫描并连接车机", icon: "antenna.radiowaves.left.and.right", tone: .warning)
    }

    private static func savedKeyRow(_ input: VehicleStatusInput) -> VehicleStatusRow {
        guard let saved = input.savedKeyOnVehicle else {
            return VehicleStatusRow(id: "savedKey", title: "车辆密钥", value: "未读取",
                                    detail: "连接车辆后显示", icon: "key.fill")
        }
        return VehicleStatusRow(id: "savedKey", title: "车辆密钥",
                                value: saved ? "已保存" : "未保存",
                                detail: saved ? "可自动登录" : "需临时配对（按车把键）",
                                icon: "key.fill", tone: saved ? .good : .warning)
    }

    private static func freshnessRow(_ input: VehicleStatusInput, isStale: Bool) -> VehicleStatusRow {
        guard input.sample != nil else {
            return VehicleStatusRow(id: "freshness", title: "数据来源", value: input.sourceLabel,
                                    detail: "尚无遥测采样", icon: "clock", tone: .neutral)
        }
        guard let age = input.sampleAgeSeconds else {
            return VehicleStatusRow(id: "freshness", title: "数据来源", value: input.sourceLabel,
                                    detail: "本次刷新采样", icon: "clock", tone: .good)
        }
        if isStale {
            return VehicleStatusRow(id: "freshness", title: "数据来源", value: input.sourceLabel,
                                    detail: "采样已 \(Int(age.rounded())) 秒未更新，可能过期", icon: "clock.badge.exclamationmark", tone: .warning)
        }
        return VehicleStatusRow(id: "freshness", title: "数据来源", value: input.sourceLabel,
                                detail: age < 1 ? "刚刚更新" : "\(Int(age.rounded())) 秒前更新", icon: "clock", tone: .good)
    }

    private static func tftRow(_ raw: Int?) -> VehicleStatusRow {
        guard let raw else {
            return VehicleStatusRow(id: "tftVersion", title: "TFT 版本", value: "未读取",
                                    detail: "认证后只读版本寄存器", icon: "cpu")
        }
        let isTarget = raw == NinebotVersion.tft215Raw
        return VehicleStatusRow(id: "tftVersion", title: "TFT 版本",
                                value: NinebotVersion.format(raw),
                                detail: isTarget ? "刷机目标版本 2.5.15" : "非刷机目标版本（目标 2.5.15）",
                                icon: "cpu", tone: isTarget ? .good : .bad)
    }

    private static func disRow(_ raw: Int?) -> VehicleStatusRow {
        guard let raw else {
            return VehicleStatusRow(id: "disVersion", title: "DIS 版本", value: "未读取",
                                    detail: "认证后只读 DIS 版本寄存器", icon: "rectangle.on.rectangle")
        }
        return VehicleStatusRow(id: "disVersion", title: "DIS 版本",
                                value: NinebotVersion.format(raw),
                                detail: "DIS 只读版本寄存器", icon: "rectangle.on.rectangle", tone: .info)
    }

    private static func rssiRow(_ rssi: Int?) -> VehicleStatusRow {
        guard let rssi else {
            return VehicleStatusRow(id: "rssi", title: "BLE 信号", value: "未读取",
                                    detail: "未连接或 RSSI 读取超时", icon: "antenna.radiowaves.left.and.right")
        }
        let tone: VehicleStatusTone
        let label: String
        if rssi >= VehicleHealthEvaluator.rssiGoodThreshold {
            tone = .good; label = "信号良好"
        } else if rssi >= VehicleHealthEvaluator.rssiWeakThreshold {
            tone = .warning; label = "信号一般"
        } else {
            tone = .bad; label = "信号弱"
        }
        return VehicleStatusRow(id: "rssi", title: "BLE 信号", value: "\(rssi) dBm",
                                detail: label, icon: "antenna.radiowaves.left.and.right", tone: tone)
    }

    private static func headroomRow(_ headroom: Int?) -> VehicleStatusRow {
        guard let headroom else {
            return VehicleStatusRow(id: "headroom", title: "加密计数余量", value: "未读取",
                                    detail: "认证后显示", icon: "lock.shield")
        }
        let low = headroom < lowHeadroomThreshold
        return VehicleStatusRow(id: "headroom", title: "加密计数余量", value: "\(headroom)",
                                detail: low ? "余量偏低，建议断开重连" : "余量充足",
                                icon: "lock.shield", tone: low ? .warning : .good)
    }

    private static func wifiRow(_ input: VehicleStatusInput) -> VehicleStatusRow {
        let status = input.wifiStatus?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tone: VehicleStatusTone = {
            guard let status, !status.isEmpty else { return .neutral }
            if status.contains("已就绪") || status.contains("可刷机") || status.contains("可传主题") { return .good }
            if status.contains("失败") || status.contains("未") { return .warning }
            return .info
        }()
        if let ssid = input.wifiSSID?.trimmingCharacters(in: .whitespacesAndNewlines), !ssid.isEmpty {
            let target = wifiTarget(input)
            return VehicleStatusRow(id: "wifi", title: "Wi-Fi 通道", value: ssid,
                                    detail: [target, status].compactMap { $0 }.joined(separator: " · "),
                                    icon: "wifi", tone: tone)
        }
        if let target = wifiTarget(input) {
            return VehicleStatusRow(id: "wifi", title: "Wi-Fi 通道", value: target,
                                    detail: status ?? "已设置车机地址", icon: "wifi", tone: tone)
        }
        return VehicleStatusRow(id: "wifi", title: "Wi-Fi 通道", value: "未读取",
                                detail: status ?? "请先通过蓝牙读取车机 Wi-Fi 参数", icon: "wifi", tone: .neutral)
    }

    private static func wifiTarget(_ input: VehicleStatusInput) -> String? {
        guard let ip = input.wifiIP?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty else { return nil }
        return "\(ip):\(input.wifiPort ?? 16868)"
    }

    private static func batteryRow(_ sample: TelemetrySample?) -> VehicleStatusRow {
        guard let percent = validBattery(sample?.batteryPercent) else {
            return VehicleStatusRow(id: "battery", title: "电量", value: "未读取",
                                    detail: "BMS/BFG 未应答或返回哨兵值，不推算", icon: "battery.0")
        }
        let tone: VehicleStatusTone = percent >= 50 ? .good : (percent >= 20 ? .warning : .bad)
        return VehicleStatusRow(id: "battery", title: "电量", value: "\(Int(percent.rounded()))%",
                                detail: "BMS/BFG 只读寄存器", icon: "battery.100", tone: tone)
    }

    private static func voltageRow(_ sample: TelemetrySample?, readings: VehicleInfoReadings?) -> VehicleStatusRow {
        if let voltage = readings?.batteryVoltageV {
            return VehicleStatusRow(id: "voltage", title: "电池电压", value: String(format: "%.1f V", voltage),
                                    detail: "DIS 电池电压寄存器 0xB1（0.01 V 单位）", icon: "bolt", tone: .info)
        }
        guard let voltage = sample?.voltageV, voltage >= 0, voltage <= 150 else {
            return VehicleStatusRow(id: "voltage", title: "电池电压", value: "未读取",
                                    detail: "电压寄存器未应答", icon: "bolt")
        }
        return VehicleStatusRow(id: "voltage", title: "电池电压", value: String(format: "%.1f V", voltage),
                                detail: "只读采样", icon: "bolt", tone: .info)
    }

    private static func dashBatteryRow(_ readings: VehicleInfoReadings?) -> VehicleStatusRow {
        guard let percent = readings?.dashBatteryPercent else {
            return VehicleStatusRow(id: "dashBattery", title: "仪表电量", value: "未读取",
                                    detail: "DIS 仪表电量寄存器 0xB5 未应答", icon: "battery.50")
        }
        let tone: VehicleStatusTone = percent >= 50 ? .good : (percent >= 20 ? .warning : .bad)
        return VehicleStatusRow(id: "dashBattery", title: "仪表电量", value: "\(Int(percent.rounded()))%",
                                detail: "DIS 仪表电量寄存器 0xB5", icon: "battery.50", tone: tone)
    }

    private static func totalCapacityRow(_ readings: VehicleInfoReadings?) -> VehicleStatusRow {
        guard let ah = readings?.totalCapacityAh else {
            return VehicleStatusRow(id: "totalCapacity", title: "总容量", value: "未读取",
                                    detail: "BMS 总容量寄存器 0x1C 未应答", icon: "battery.100percent")
        }
        return VehicleStatusRow(id: "totalCapacity", title: "总容量", value: String(format: "%.2f Ah", ah),
                                detail: "BMS 总容量寄存器 0x1C", icon: "battery.100percent", tone: .info)
    }

    private static func remainingCapacityRow(_ readings: VehicleInfoReadings?) -> VehicleStatusRow {
        guard let ah = readings?.remainingCapacityAh else {
            return VehicleStatusRow(id: "remainingCapacity", title: "剩余容量", value: "未读取",
                                    detail: "DIS 剩余容量寄存器 0x44 未应答或读数不合理", icon: "battery.25percent")
        }
        var detail = "DIS 剩余容量寄存器 0x44"
        if let percent = readings?.remainingPercent {
            detail += " · 约占总容量 \(Int(percent.rounded()))%"
        }
        return VehicleStatusRow(id: "remainingCapacity", title: "剩余容量", value: String(format: "%.2f Ah", ah),
                                detail: detail, icon: "battery.25percent", tone: .info)
    }

    private static func profileRow(_ readings: VehicleInfoReadings?) -> VehicleStatusRow {
        guard let raw = readings?.profileRaw else {
            return VehicleStatusRow(id: "profile", title: "骑行模式", value: "未读取",
                                    detail: "BMS 骑行档位寄存器 0x00 未应答", icon: "slider.horizontal.3")
        }
        return VehicleStatusRow(id: "profile", title: "骑行模式", value: "模式 \(raw)",
                                detail: "BMS PROFILE 原始值（寄存器 0x00）", icon: "slider.horizontal.3", tone: .info)
    }

    private static func versionRow(id: String, title: String, raw: Int?, detail: String, icon: String) -> VehicleStatusRow {
        guard let raw else {
            return VehicleStatusRow(id: id, title: title, value: "未读取",
                                    detail: "认证后只读版本寄存器", icon: icon)
        }
        return VehicleStatusRow(id: id, title: title,
                                value: NinebotVersion.format(raw),
                                detail: "\(detail) · 0x\(String(format: "%04X", raw))", icon: icon, tone: .info)
    }

    private static func motorTempRow(_ sample: TelemetrySample?) -> VehicleStatusRow {
        guard let temp = sample?.motorTempC, temp >= -40, temp <= 180 else {
            return VehicleStatusRow(id: "motorTemp", title: "电机温度", value: "未读取",
                                    detail: "温度寄存器未应答", icon: "thermometer.medium")
        }
        let tone: VehicleStatusTone = temp > 120 ? .bad : (temp > 100 ? .warning : .info)
        return VehicleStatusRow(id: "motorTemp", title: "电机温度", value: "\(Int(temp.rounded()))°C",
                                detail: "只读采样", icon: "thermometer.medium", tone: tone)
    }

    private static func speedRow(_ sample: TelemetrySample?) -> VehicleStatusRow {
        guard let speed = validSpeed(sample?.speedKmh) else {
            return VehicleStatusRow(id: "speed", title: "当前速度", value: "未读取",
                                    detail: "速度寄存器未应答或采样异常", icon: "gauge")
        }
        return VehicleStatusRow(id: "speed", title: "当前速度", value: String(format: "%.1f km/h", speed),
                                detail: "只读采样", icon: "gauge", tone: .info)
    }

    private static func gearRow(_ sample: TelemetrySample?) -> VehicleStatusRow {
        if let code = sample?.gearCode, (0...6).contains(code) {
            let value = code == 0 ? "P/H" : (sample?.gear ?? TelemetryRegisterProbe.gearName(code: Double(code)) ?? "未读取")
            return VehicleStatusRow(id: "gear", title: "档位", value: value,
                                    detail: "NR_GEAR_ID=\(code)", icon: "gearshape.fill", tone: .info)
        }
        if let gear = sample?.gear, !gear.isEmpty {
            return VehicleStatusRow(id: "gear", title: "档位", value: gear,
                                    detail: "只读采样", icon: "gearshape.fill", tone: .info)
        }
        return VehicleStatusRow(id: "gear", title: "档位", value: "未读取",
                                detail: "档位寄存器未应答或档位码无效", icon: "gearshape.fill")
    }

    private static func odometerRow(_ sample: TelemetrySample?) -> VehicleStatusRow {
        guard let km = sample?.odometerKm, km >= 0, km <= 1_000_000 else {
            return VehicleStatusRow(id: "odometer", title: "总里程", value: "未读取",
                                    detail: "里程寄存器未应答", icon: "road.lanes")
        }
        return VehicleStatusRow(id: "odometer", title: "总里程", value: String(format: "%.1f km", km),
                                detail: "只读采样", icon: "road.lanes", tone: .info)
    }

    private static func tripRow(_ sample: TelemetrySample?) -> VehicleStatusRow {
        guard let km = sample?.tripKm, km >= 0, km <= 100_000 else {
            return VehicleStatusRow(id: "trip", title: "单次里程", value: "未读取",
                                    detail: "单次里程寄存器未应答", icon: "point.topleft.down.curvedto.point.bottomright.up")
        }
        return VehicleStatusRow(id: "trip", title: "单次里程", value: String(format: "%.2f km", km),
                                detail: "只读采样", icon: "point.topleft.down.curvedto.point.bottomright.up", tone: .info)
    }

    private static func boolRow(id: String,
                                title: String,
                                value: Bool?,
                                onText: String,
                                offText: String,
                                icon: String,
                                onTone: VehicleStatusTone = .info,
                                offTone: VehicleStatusTone = .neutral) -> VehicleStatusRow {
        guard let value else {
            return VehicleStatusRow(id: id, title: title, value: "未读取",
                                    detail: "状态寄存器未应答", icon: icon)
        }
        return VehicleStatusRow(id: id, title: title, value: value ? onText : offText,
                                detail: "只读采样", icon: icon, tone: value ? onTone : offTone)
    }

    private static func activeThemeRow(_ input: VehicleStatusInput) -> VehicleStatusRow {
        guard let slot = input.activeSlot else {
            return VehicleStatusRow(id: "activeTheme", title: "当前激活主题", value: "未读取",
                                    detail: "Wi-Fi 通道就绪后只读主题目录", icon: "paintpalette.fill")
        }
        if slot == MthClient.builtinSlot {
            return VehicleStatusRow(id: "activeTheme", title: "当前激活主题", value: "内置主题",
                                    detail: "槽位 \(slot)（内置）", icon: "paintpalette.fill", tone: .info)
        }
        let title = input.activeSlotTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (title?.isEmpty == false) ? "#\(slot) · \(title!)" : "#\(slot)"
        return VehicleStatusRow(id: "activeTheme", title: "当前激活主题", value: value,
                                detail: "只读主题目录", icon: "paintpalette.fill", tone: .good)
    }

    private static func verifiedRow(_ verified: [TelemetryRegisterCandidate.Field]) -> VehicleStatusRow {
        let total = TelemetryRegisterCandidate.Field.allCases.count
        return VehicleStatusRow(id: "verifiedRegisters", title: "已验证寄存器",
                                value: "\(verified.count)/\(total) 个字段",
                                detail: verified.isEmpty ? "尚无字段通过只读探测" : verified.map(fieldName).joined(separator: "、"),
                                icon: "checkmark.circle.fill", tone: verified.isEmpty ? .neutral : .good)
    }

    private static func missingRow(_ missing: [TelemetryRegisterCandidate.Field]) -> VehicleStatusRow {
        return VehicleStatusRow(id: "missingRegisters", title: "未应答字段",
                                value: missing.isEmpty ? "无" : "\(missing.count) 个字段",
                                detail: missing.isEmpty ? "候选字段均有读数" : missing.map(fieldName).joined(separator: "、"),
                                icon: "questionmark.circle.fill", tone: missing.isEmpty ? .good : .warning)
    }

    // MARK: - Field resolution

    private static func resolvedFields(_ input: VehicleStatusInput)
        -> (verified: [TelemetryRegisterCandidate.Field], missing: [TelemetryRegisterCandidate.Field]) {
        if !input.verifiedFields.isEmpty || !input.missingFields.isEmpty {
            return (unique(input.verifiedFields), unique(input.missingFields))
        }
        guard let sample = input.sample else {
            return ([], TelemetryRegisterCandidate.Field.allCases)
        }
        let verified = TelemetryRegisterCandidate.Field.allCases.filter { fieldPresent(sample, $0) }
        let missing = TelemetryRegisterCandidate.Field.allCases.filter { !verified.contains($0) }
        return (verified, missing)
    }

    private static func unique(_ fields: [TelemetryRegisterCandidate.Field]) -> [TelemetryRegisterCandidate.Field] {
        var seen = Set<TelemetryRegisterCandidate.Field>()
        return fields.filter { seen.insert($0).inserted }
    }

    private static func fieldPresent(_ sample: TelemetrySample, _ field: TelemetryRegisterCandidate.Field) -> Bool {
        switch field {
        case .speedKmh: return validSpeed(sample.speedKmh) != nil
        case .gear:
            if let code = sample.gearCode { return (0...6).contains(code) }
            return sample.gear?.isEmpty == false
        case .batteryPercent: return validBattery(sample.batteryPercent) != nil
        case .turnLeft: return sample.turnLeft != nil
        case .turnRight: return sample.turnRight != nil
        case .hazard: return sample.hazard != nil
        case .beamOn: return sample.beamOn != nil
        case .charging: return sample.charging != nil
        case .voltageV: return sample.voltageV != nil
        case .motorTempC: return sample.motorTempC != nil
        case .odometerKm: return sample.odometerKm != nil
        case .tripKm: return sample.tripKm != nil
        }
    }

    private static func validBattery(_ value: Double?) -> Double? {
        guard let value, value >= 0, value <= 100 else { return nil }
        return value
    }

    private static func validSpeed(_ value: Double?) -> Double? {
        guard let value, value >= 0, value <= 200 else { return nil }
        return value
    }
}
