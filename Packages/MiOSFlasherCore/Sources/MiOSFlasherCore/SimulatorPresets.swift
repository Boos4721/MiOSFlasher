import Foundation

/// 模拟器场景快照：捕获控制面板可设置的全部遥测/页面/设置状态。
///
/// 主题探测得到的 `dockEntries` / `hasCallPopupPage` 属于当前主题而非场景，
/// 开机/编辑脉冲等单调令牌（`bootRequest` / `bootSkip` / `settingsEditPulse`）
/// 与一次性输入事件（`inputEvent*`）也不写入快照，应用预设时保留当前值，
/// 避免回放开机动画或伪造按键事件。
public struct SimulatorSceneSnapshot: Codable, Equatable, Sendable {
    public static let weatherNames = [
        "关闭", "晴", "多云", "阴", "阵雪", "雾", "扬沙", "霾", "雷阵雨",
        "冰雹", "雨夹雪", "小雨", "中雨", "大雨", "暴雨", "小雪", "大雪", "冻雨"
    ]

    // 行驶
    public var speedKmh: Double
    public var gear: ThemeSimulatorGear
    public var batteryPercent: Double
    public var odoKm: Double
    public var tripKm: Double
    public var batVoltV: Double?
    public var clockHour: Int
    public var clockMinute: Int
    public var readyOverride: Bool?
    // 电源 / 充电
    public var powerState: ThemeSimulatorPowerState
    public var charging: Bool
    /// 动能回收（build64）；可选以兼容旧预设存档，nil = 关 / 默认强度。
    public var regenActive: Bool?
    public var regenLevel: Double?
    // 灯光与信号
    public var turnLeft: Bool
    public var turnRight: Bool
    public var hazard: Bool
    public var beamOn: Bool
    /// 大灯模式；可选以兼容旧预设存档，nil 时按 beamOn 回退（true=远光）。
    public var lightMode: ThemeSimulatorLightMode?
    // 天气与日夜（EXT280 / EXT281）
    public var weatherType: Int
    public var weatherValid: Bool
    public var weatherFlag: Int
    // 来电 / 通话（EXT285 / EXT286）
    public var incomingCall: Bool
    public var callState: Int
    public var callElapsedSeconds: Double
    public var callContact: String
    // 底栏页面
    public var dockPage: ThemeSimulatorDockPage
    public var dockCursor: Int
    public var activeDockEntryID: String?
    public var naviMode: Bool
    public var menuPopT: Double
    // 设置页（类目 / 行 / 编辑态 / 全局行数值）
    public var settingsCategory: Int
    public var settingsRowInCategory: Int
    public var settingsEditing: Bool
    public var settingsValues: [Int: Int]
    // 音乐与音量
    public var musicPlaying: Bool
    public var musicProgressSeconds: Double
    public var volumePercent: Double
    public var volumeTrigger: Int
    public var volumeDirection: Int
    // 动画
    public var animationPlaying: Bool
    // 胎压 / 胎温（NR_F_TP_* / NR_R_TP_*）
    public var frontTirePressureBar: Double
    public var rearTirePressureBar: Double
    public var frontTireTempC: Double
    public var rearTireTempC: Double
    /// 是否有胎压数据（build49）；可选以兼容旧预设存档，nil = 有数据。
    public var tpmsHasData: Bool?

    public init(state: ThemeSimulatorState) {
        speedKmh = state.speedKmh
        gear = state.gear
        batteryPercent = state.batteryPercent
        odoKm = state.odoKm
        tripKm = state.tripKm
        batVoltV = state.batVoltV
        clockHour = state.clockHour
        clockMinute = state.clockMinute
        readyOverride = state.readyOverride
        powerState = state.powerState
        charging = state.charging
        regenActive = state.regenActive
        regenLevel = state.regenLevel
        turnLeft = state.turnLeft
        turnRight = state.turnRight
        hazard = state.hazard
        beamOn = state.beamOn
        lightMode = state.lightMode
        weatherType = state.weatherType
        weatherValid = state.weatherValid
        weatherFlag = state.weatherFlag
        incomingCall = state.incomingCall
        callState = state.callState
        callElapsedSeconds = state.callElapsedSeconds
        callContact = state.callContact
        dockPage = state.dockPage
        dockCursor = state.dockCursor
        activeDockEntryID = state.activeDockEntryID
        naviMode = state.naviMode
        menuPopT = state.menuPopT
        settingsCategory = state.settings.category
        settingsRowInCategory = state.settings.rowInCategory
        settingsEditing = state.settings.editing
        settingsValues = state.settings.values
        musicPlaying = state.musicPlaying
        musicProgressSeconds = state.musicProgressSeconds
        volumePercent = state.volumePercent
        volumeTrigger = state.volumeTrigger
        volumeDirection = state.volumeDirection
        animationPlaying = state.animationPlaying
        frontTirePressureBar = state.frontTirePressureBar
        rearTirePressureBar = state.rearTirePressureBar
        frontTireTempC = state.frontTireTempC
        rearTireTempC = state.rearTireTempC
        tpmsHasData = state.tpmsHasData
    }

    /// 应用到当前状态：只替换快照内的字段，保留当前主题的底栏布局与单调令牌。
    /// 调用方应一次性赋值（`state = preset.applied(to: state)`）以保证单帧原子渲染。
    public func applied(to current: ThemeSimulatorState) -> ThemeSimulatorState {
        var next = current
        next.speedKmh = Swift.max(0, speedKmh)
        next.gear = gear
        next.batteryPercent = Swift.min(100, Swift.max(0, batteryPercent))
        next.odoKm = odoKm
        next.tripKm = tripKm
        next.batVoltV = batVoltV
        next.clockHour = Swift.min(23, Swift.max(0, clockHour))
        next.clockMinute = Swift.min(59, Swift.max(0, clockMinute))
        next.readyOverride = readyOverride
        next.powerState = powerState
        next.charging = charging
        next.regenActive = regenActive ?? false
        next.regenLevel = Swift.min(1, Swift.max(0, regenLevel ?? 0.6))
        next.turnLeft = turnLeft
        next.turnRight = turnRight
        next.hazard = hazard
        next.lightMode = lightMode ?? (beamOn ? .highBeam : .off)
        next.weatherType = Swift.min(17, Swift.max(0, weatherType))
        next.weatherValid = weatherValid
        next.weatherFlag = weatherFlag == 0 ? 0 : 1
        next.incomingCall = incomingCall
        next.callState = Swift.min(2, Swift.max(0, callState))
        next.callElapsedSeconds = Swift.max(0, callElapsedSeconds)
        next.callContact = callContact
        next.dockPage = dockPage
        next.naviMode = naviMode
        next.menuPopT = Swift.min(1, Swift.max(0, menuPopT))
        let entryCount = current.dockEntries.count
        if entryCount > 0 {
            next.dockCursor = ((dockCursor % entryCount) + entryCount) % entryCount
        } else {
            next.dockCursor = Swift.max(0, dockCursor)
        }
        if let id = activeDockEntryID,
           current.dockEntries.contains(where: { $0.id == id }) {
            next.activeDockEntryID = id
        } else {
            next.activeDockEntryID = nil
        }
        next.settings = ThemeSimulatorSettingsState(category: settingsCategory,
                                                    rowInCategory: settingsRowInCategory,
                                                    editing: settingsEditing,
                                                    values: settingsValues)
        next.musicPlaying = musicPlaying
        next.musicProgressSeconds = Swift.min(ThemeSimulatorBridge.musicDurationSeconds,
                                              Swift.max(0, musicProgressSeconds))
        next.volumePercent = Swift.min(100, Swift.max(0, volumePercent))
        next.volumeTrigger = Swift.max(0, volumeTrigger)
        next.volumeDirection = volumeDirection == 0 ? 0 : 1
        next.animationPlaying = animationPlaying
        next.frontTirePressureBar = frontTirePressureBar
        next.rearTirePressureBar = rearTirePressureBar
        next.frontTireTempC = frontTireTempC
        next.rearTireTempC = rearTireTempC
        next.tpmsHasData = tpmsHasData ?? true
        return next
    }

    public var weatherName: String {
        let index = Swift.min(Swift.max(weatherType, 0), Self.weatherNames.count - 1)
        return Self.weatherNames[index]
    }

    public var summary: String {
        var parts: [String] = []
        switch powerState {
        case .off:
            parts.append("关机")
        case .standbyCharge:
            parts.append("待机充电")
        case .on:
            parts.append(gear.title)
            parts.append("\(Int(speedKmh.rounded())) km/h")
            parts.append("电量 \(Int(batteryPercent.rounded()))%")
            if charging { parts.append("充电中") }
            if regenActive == true { parts.append("动能回收") }
        }
        if callState == 1 || incomingCall {
            parts.append("来电响铃")
        } else if callState == 2 {
            parts.append("通话中")
        }
        parts.append(weatherName)
        parts.append(weatherFlag == 0 ? "夜间" : "白天")
        if dockPage != .home {
            parts.append(dockPage.title)
        }
        return parts.joined(separator: " · ")
    }
}

/// 一个命名的模拟器场景预设。
public struct SimulatorPreset: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date
    public var isBuiltIn: Bool
    public var state: SimulatorSceneSnapshot

    public init(id: UUID = UUID(),
                name: String,
                createdAt: Date = Date(),
                isBuiltIn: Bool = false,
                state: SimulatorSceneSnapshot) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.isBuiltIn = isBuiltIn
        self.state = state
    }

    public init(id: UUID = UUID(),
                name: String,
                createdAt: Date = Date(),
                isBuiltIn: Bool = false,
                simulatorState: ThemeSimulatorState) {
        self.init(id: id,
                  name: name,
                  createdAt: createdAt,
                  isBuiltIn: isBuiltIn,
                  state: SimulatorSceneSnapshot(state: simulatorState))
    }

    public static let maxNameLength = 32

    /// Trimmed non-empty preset name within the length limit, else nil.
    public static func normalizedName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxNameLength else { return nil }
        return trimmed
    }

    public func applied(to current: ThemeSimulatorState) -> ThemeSimulatorState {
        state.applied(to: current)
    }

    public func apply(to current: inout ThemeSimulatorState) {
        current = state.applied(to: current)
    }

    public var summary: String { state.summary }
}

public enum SimulatorPresetError: Error, Equatable, LocalizedError, Sendable {
    case invalidName
    case malformedJSON
    case builtInProtected
    case notFound

    public var errorDescription: String? {
        switch self {
        case .invalidName:
            return "预设名称不能为空，且不超过 \(SimulatorPreset.maxNameLength) 个字符。"
        case .malformedJSON:
            return "预设文件格式无效：不是有效的场景预设 JSON。"
        case .builtInProtected:
            return "内置预设不可重命名或删除。"
        case .notFound:
            return "找不到该预设。"
        }
    }
}

/// 新建自定义预设的表单草稿（build65）：演示视频导出面板的「新建自定义预设」入口
/// 用这些字段拼出快照，避免 UI 层直接摆弄 ThemeSimulatorState 的几十个属性。
public struct SimulatorCustomPresetDraft: Equatable, Sendable {
    public var name: String
    public var batteryPercent: Double
    public var weatherType: Int
    public var isDay: Bool
    public var regenActive: Bool
    public var regenLevel: Double
    public var musicPlaying: Bool

    public init(name: String,
                batteryPercent: Double = 70,
                weatherType: Int = 1,
                isDay: Bool = true,
                regenActive: Bool = false,
                regenLevel: Double = 0.6,
                musicPlaying: Bool = true) {
        self.name = name
        self.batteryPercent = batteryPercent
        self.weatherType = weatherType
        self.isDay = isDay
        self.regenActive = regenActive
        self.regenLevel = regenLevel
        self.musicPlaying = musicPlaying
    }

    /// 以驾驶舱默认为基底，套用表单字段得到可保存的场景状态。
    public func makeState(base: ThemeSimulatorState = .cockpitDefault) -> ThemeSimulatorState {
        var state = base
        state.powerState = .on
        state.batteryPercent = Swift.min(100, Swift.max(0, batteryPercent))
        state.weatherType = Swift.min(SimulatorSceneSnapshot.weatherNames.count - 1,
                                     Swift.max(0, weatherType))
        state.weatherValid = true
        state.weatherFlag = isDay ? 1 : 0
        state.regenActive = regenActive
        state.regenLevel = Swift.min(1, Swift.max(0, regenLevel))
        state.musicPlaying = musicPlaying
        return state
    }
}

/// 预设 JSON 编解码（导出分享与导入共用）。
public enum SimulatorPresetCodec {
    public static func encode(_ preset: SimulatorPreset) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(preset)
    }

    public static func encodeList(_ presets: [SimulatorPreset]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(presets)
    }

    public static func decode(_ data: Data) throws -> SimulatorPreset {
        do {
            return try JSONDecoder().decode(SimulatorPreset.self, from: data)
        } catch {
            throw SimulatorPresetError.malformedJSON
        }
    }

    /// 接受单个预设对象或预设数组；任何结构错误均视为 malformedJSON。
    public static func decodeList(_ data: Data) throws -> [SimulatorPreset] {
        if let list = try? JSONDecoder().decode([SimulatorPreset].self, from: data) {
            return list
        }
        return [try decode(data)]
    }
}

/// 预设持久化：内置预设始终存在且不可删除/重命名；用户预设保存到
/// Application Support/MiOSFlasher/simulator-presets.json。
public struct SimulatorPresetStore {
    public static let fileName = "simulator-presets.json"

    public static let builtInPresets: [SimulatorPreset] = {
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)

        var night = ThemeSimulatorState.cockpitDefault
        night.gear = .d
        night.speedKmh = 42
        night.batteryPercent = 64
        night.weatherType = 2 // 多云
        night.weatherFlag = 0 // 夜间（EXT281=0）
        night.charging = false
        night.powerState = .on
        night.callState = 0
        night.incomingCall = false
        night.callElapsedSeconds = 0
        night.callContact = ""

        var cruise = ThemeSimulatorState.cockpitDefault
        cruise.gear = .x2
        cruise.speedKmh = 104
        cruise.batteryPercent = 78
        cruise.weatherType = 1 // 晴
        cruise.weatherFlag = 1
        cruise.charging = false
        cruise.powerState = .on
        cruise.callState = 0
        cruise.incomingCall = false
        cruise.callElapsedSeconds = 0
        cruise.callContact = ""

        var charging = ThemeSimulatorState.cockpitDefault
        charging.gear = .p
        charging.speedKmh = 0
        charging.batteryPercent = 45
        charging.charging = true
        charging.powerState = .on
        charging.weatherType = 1
        charging.weatherFlag = 1
        charging.callState = 0
        charging.incomingCall = false
        charging.callElapsedSeconds = 0
        charging.callContact = ""

        var regen = ThemeSimulatorState.cockpitDefault
        regen.gear = .f
        regen.speedKmh = 48
        regen.batteryPercent = 72
        regen.charging = false
        regen.regenActive = true
        regen.regenLevel = 0.8
        regen.powerState = .on
        regen.weatherType = 1
        regen.weatherFlag = 1
        regen.callState = 0
        regen.incomingCall = false
        regen.callElapsedSeconds = 0
        regen.callContact = ""

        var call = ThemeSimulatorState.cockpitDefault
        call.gear = .p
        call.speedKmh = 0
        call.batteryPercent = 76
        call.weatherType = 1
        call.weatherFlag = 1
        call.charging = false
        call.powerState = .on
        call.callState = 1 // EXT285 响铃
        call.incomingCall = true
        call.callElapsedSeconds = 0
        call.callContact = PreviewTour.callContact

        return [
            SimulatorPreset(id: builtInID(1),
                            name: "夜间通勤",
                            createdAt: createdAt,
                            isBuiltIn: true,
                            simulatorState: night),
            SimulatorPreset(id: builtInID(2),
                            name: "高速巡航",
                            createdAt: createdAt,
                            isBuiltIn: true,
                            simulatorState: cruise),
            SimulatorPreset(id: builtInID(3),
                            name: "充电中",
                            createdAt: createdAt,
                            isBuiltIn: true,
                            simulatorState: charging),
            SimulatorPreset(id: builtInID(4),
                            name: "来电响铃",
                            createdAt: createdAt,
                            isBuiltIn: true,
                            simulatorState: call),
            SimulatorPreset(id: builtInID(5),
                            name: "动能回收",
                            createdAt: createdAt,
                            isBuiltIn: true,
                            simulatorState: regen)
        ]
    }()

    public let storageURL: URL
    private let fileManager: FileManager

    public init(storageURL: URL = SimulatorPresetStore.defaultStorageURL(),
                fileManager: FileManager = .default) {
        self.storageURL = storageURL
        self.fileManager = fileManager
    }

    public init(directory: URL,
                fileName: String = SimulatorPresetStore.fileName,
                fileManager: FileManager = .default) {
        self.storageURL = directory.appendingPathComponent(fileName)
        self.fileManager = fileManager
    }

    public static func defaultStorageURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("MiOSFlasher", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    public static var builtIns: [SimulatorPreset] { builtInPresets }

    /// 内置预设（固定顺序）+ 已保存的用户预设；文件损坏/缺失时仍返回内置预设。
    public func load() -> [SimulatorPreset] {
        Self.builtInPresets + loadUserPresets()
    }

    public func preset(id: UUID) -> SimulatorPreset? {
        load().first { $0.id == id }
    }

    @discardableResult
    public func saveCurrent(name: String,
                            from state: ThemeSimulatorState,
                            at date: Date = Date()) throws -> SimulatorPreset {
        guard let normalized = SimulatorPreset.normalizedName(name) else {
            throw SimulatorPresetError.invalidName
        }
        let preset = SimulatorPreset(name: normalized,
                                     createdAt: date,
                                     isBuiltIn: false,
                                     simulatorState: state)
        var users = loadUserPresets()
        users.append(preset)
        try saveUserPresets(users)
        return preset
    }

    /// 新建自定义预设（build65）：名称必填，其余字段来自表单草稿；
    /// 一律存为用户预设（isBuiltIn = false），返回落盘后的预设。
    @discardableResult
    public func addCustom(_ draft: SimulatorCustomPresetDraft,
                          at date: Date = Date()) throws -> SimulatorPreset {
        guard let normalized = SimulatorPreset.normalizedName(draft.name) else {
            throw SimulatorPresetError.invalidName
        }
        return try add(SimulatorPreset(name: normalized,
                                       createdAt: date,
                                       isBuiltIn: false,
                                       simulatorState: draft.makeState()))
    }

    @discardableResult
    public func add(_ preset: SimulatorPreset) throws -> SimulatorPreset {
        guard let normalized = SimulatorPreset.normalizedName(preset.name) else {
            throw SimulatorPresetError.invalidName
        }
        var users = loadUserPresets()
        let builtInIDs = Set(Self.builtInPresets.map(\.id))
        let id = (preset.isBuiltIn || builtInIDs.contains(preset.id)
                  || users.contains(where: { $0.id == preset.id })) ? UUID() : preset.id
        let stored = SimulatorPreset(id: id,
                                     name: normalized,
                                     createdAt: preset.createdAt,
                                     isBuiltIn: false,
                                     state: preset.state)
        users.append(stored)
        try saveUserPresets(users)
        return stored
    }

    @discardableResult
    public func rename(id: UUID, to name: String) throws -> SimulatorPreset {
        if Self.builtInPresets.contains(where: { $0.id == id }) {
            throw SimulatorPresetError.builtInProtected
        }
        guard let normalized = SimulatorPreset.normalizedName(name) else {
            throw SimulatorPresetError.invalidName
        }
        var users = loadUserPresets()
        guard let index = users.firstIndex(where: { $0.id == id }) else {
            throw SimulatorPresetError.notFound
        }
        users[index].name = normalized
        try saveUserPresets(users)
        return users[index]
    }

    @discardableResult
    public func delete(id: UUID) throws -> [SimulatorPreset] {
        if Self.builtInPresets.contains(where: { $0.id == id }) {
            throw SimulatorPresetError.builtInProtected
        }
        var users = loadUserPresets()
        guard let index = users.firstIndex(where: { $0.id == id }) else {
            throw SimulatorPresetError.notFound
        }
        users.remove(at: index)
        try saveUserPresets(users)
        return Self.builtInPresets + users
    }

    public func exportData(for preset: SimulatorPreset) throws -> Data {
        try SimulatorPresetCodec.encode(preset)
    }

    /// 导入预设 JSON（单个对象或数组）；导入项一律作为用户预设保存，
    /// 强制 `isBuiltIn = false` 并在 ID 冲突时重新生成 ID。
    @discardableResult
    public func importData(_ data: Data) throws -> [SimulatorPreset] {
        let decoded = try SimulatorPresetCodec.decodeList(data)
        guard !decoded.isEmpty else { throw SimulatorPresetError.malformedJSON }
        var users = loadUserPresets()
        var seenIDs = Set(Self.builtInPresets.map(\.id)).union(users.map(\.id))
        var imported: [SimulatorPreset] = []
        for item in decoded {
            guard let normalized = SimulatorPreset.normalizedName(item.name) else {
                throw SimulatorPresetError.invalidName
            }
            var id = item.id
            if seenIDs.contains(id) { id = UUID() }
            seenIDs.insert(id)
            imported.append(SimulatorPreset(id: id,
                                            name: normalized,
                                            createdAt: item.createdAt,
                                            isBuiltIn: false,
                                            state: item.state))
        }
        users.append(contentsOf: imported)
        try saveUserPresets(users)
        return imported
    }

    private func loadUserPresets() -> [SimulatorPreset] {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? SimulatorPresetCodec.decodeList(data) else {
            return []
        }
        let builtInIDs = Set(Self.builtInPresets.map(\.id))
        var seen = builtInIDs
        var result: [SimulatorPreset] = []
        for item in decoded where !item.isBuiltIn && !builtInIDs.contains(item.id) {
            guard let normalized = SimulatorPreset.normalizedName(item.name) else { continue }
            guard seen.insert(item.id).inserted else { continue }
            var copy = item
            copy.name = normalized
            copy.isBuiltIn = false
            result.append(copy)
        }
        return result
    }

    private func saveUserPresets(_ presets: [SimulatorPreset]) throws {
        let directory = storageURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try SimulatorPresetCodec.encodeList(presets.filter { !$0.isBuiltIn })
        try data.write(to: storageURL, options: .atomic)
    }

    private static func builtInID(_ index: Int) -> UUID {
        let suffix = String(format: "%012d", index)
        return UUID(uuidString: "B3500000-0000-4000-8000-\(suffix)") ?? UUID()
    }
}
