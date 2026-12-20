import Foundation

/// Bottom-dock pages of the dashboard simulator.
///
/// Dock cursor indices follow the Pure theme dock order
/// 导航(0) / 音乐(1) / 设置(2) / 电量(3) / 电话(4); `home` returns to the
/// cockpit and keeps the legacy default cursor index (2) so cockpit
/// thumbnails and frames stay identical to earlier builds.
public enum ThemeSimulatorDockPage: String, CaseIterable, Equatable, Sendable, Codable {
    case home
    case navigation
    case music
    case settings
    case battery
    case phone

    public var title: String {
        switch self {
        case .home: return "仪表"
        case .navigation: return "导航"
        case .music: return "音乐"
        case .settings: return "设置"
        case .battery: return "电量"
        case .phone: return "电话"
        }
    }

    /// `opts.dock` cursor value fed to `NR_DOCK_CURSOR` / `NR_CUR_DOCK_BTN`.
    public var dockIndex: Int {
        switch self {
        case .home: return 2
        case .navigation: return 0
        case .music: return 1
        case .settings: return 2
        case .battery: return 3
        case .phone: return 4
        }
    }

    /// Modal program launched by `opts.modal`; nil for cockpit and the
    /// call-popup based phone page.
    public var modalProgram: Int? {
        switch self {
        case .home, .phone: return nil
        case .navigation: return ThemeSimulatorBridge.naviModalProgram
        case .music: return ThemeSimulatorBridge.musicModalProgram
        case .settings: return ThemeSimulatorBridge.settingsModalProgram
        case .battery: return ThemeSimulatorBridge.batteryModalProgram
        }
    }

    /// The phone page is rendered by `PROG_POPUP` with `POPUP_SRC=6`
    /// (EXT285 call state) instead of a modal program.
    public var usesCallPopup: Bool { self == .phone }
}

public enum ThemeSimulatorSettingKind: Int, Equatable, Sendable {
    case toggle = 0
    case segmented = 1
    case stepper = 2
    case action = 3
}

public struct ThemeSimulatorSettingDefinition: Equatable, Sendable {
    public let index: Int
    public let kind: ThemeSimulatorSettingKind
    public let title: String
    public let detail: String
    public let options: [String]
    public let defaultValue: Int

    public var optionCount: Int { Swift.max(1, options.count) }
}

public struct ThemeSimulatorSettingCategory: Equatable, Sendable {
    public let index: Int
    public let title: String
    public let firstRow: Int
    public let rowCount: Int
}

/// Host-side mirror of the VM `SET_DEFS` settings table.
public enum ThemeSimulatorSettingsCatalog {
    public static let categories: [ThemeSimulatorSettingCategory] = [
        ThemeSimulatorSettingCategory(index: 0, title: "车辆控制", firstRow: 0, rowCount: 9),
        ThemeSimulatorSettingCategory(index: 1, title: "声光与屏幕", firstRow: 9, rowCount: 5),
        ThemeSimulatorSettingCategory(index: 2, title: "设备信息", firstRow: 0, rowCount: 0),
        ThemeSimulatorSettingCategory(index: 3, title: "仪表设置", firstRow: 14, rowCount: 6)
    ]

    public static let definitions: [ThemeSimulatorSettingDefinition] = [
        ThemeSimulatorSettingDefinition(index: 0, kind: .toggle, title: "新国标 25 码",
                                        detail: "最高显示速度锁定 25 km/h",
                                        options: ["关闭", "开启"], defaultValue: 0),
        ThemeSimulatorSettingDefinition(index: 1, kind: .segmented, title: "能量回收",
                                        detail: "滑行与刹车回收力度",
                                        options: ["关闭", "弱", "标准"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 2, kind: .toggle, title: "边撑感应",
                                        detail: "放下边撑自动切入 P 档",
                                        options: ["关闭", "开启"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 3, kind: .toggle, title: "坐垫感应",
                                        detail: "离座防误拧油门保护",
                                        options: ["关闭", "开启"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 4, kind: .toggle, title: "TCS 牵引力控制",
                                        detail: "仅查看，请在九号出行 App 中调整",
                                        options: ["关闭", "开启"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 5, kind: .stepper, title: "自动关机",
                                        detail: "静止超时自动下电时长",
                                        options: ["关闭", "1分钟", "3分钟", "5分钟", "10分钟", "15分钟"],
                                        defaultValue: 2),
        ThemeSimulatorSettingDefinition(index: 6, kind: .segmented, title: "灯光模式",
                                        detail: "自动感应或手动控制",
                                        options: ["自动", "常开", "常关"], defaultValue: 0),
        ThemeSimulatorSettingDefinition(index: 7, kind: .toggle, title: "ABS 防抱死",
                                        detail: "仅查看，请在九号出行 App 中调整",
                                        options: ["关闭", "开启"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 8, kind: .action, title: "自定义按键",
                                        detail: "点击切换车把自定义功能",
                                        options: ["未设置", "定速巡航", "推车助力", "能量回收", "坐桶开启",
                                                  "大灯切换", "双闪", "倒车", "切换模式", "音乐播放",
                                                  "静音", "一键锁车"],
                                        defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 9, kind: .segmented, title: "屏幕亮度",
                                        detail: "背光等级与自动调光",
                                        options: ["自动", "20%", "50%", "80%", "100%"], defaultValue: 3),
        ThemeSimulatorSettingDefinition(index: 10, kind: .action, title: "音量调节",
                                        detail: "短按发送一次音量脉冲",
                                        options: ["音量 +"], defaultValue: 0),
        ThemeSimulatorSettingDefinition(index: 11, kind: .segmented, title: "提示音风格",
                                        detail: "车辆解锁与转向音效",
                                        options: ["默认", "科技", "运动", "静音"], defaultValue: 0),
        ThemeSimulatorSettingDefinition(index: 12, kind: .toggle, title: "蓝牙媒体",
                                        detail: "手机音频连接状态",
                                        options: ["未连接", "已连接"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 13, kind: .segmented, title: "提示音量",
                                        detail: "仪表系统音效音量",
                                        options: ["低", "中", "高"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 14, kind: .segmented, title: "主题风格",
                                        detail: "内置默认界面风格",
                                        options: ["运动", "极简"], defaultValue: 0),
        ThemeSimulatorSettingDefinition(index: 15, kind: .toggle, title: "氮气加速动画",
                                        detail: "急加速视觉增强开关",
                                        options: ["关闭", "开启"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 16, kind: .segmented, title: "氮气触发延时",
                                        detail: "满足条件后等待时长",
                                        options: ["0.0秒", "0.5秒", "1.0秒", "1.5秒", "2.0秒"], defaultValue: 2),
        ThemeSimulatorSettingDefinition(index: 17, kind: .segmented, title: "背景风格",
                                        detail: "驾驶舱氛围灯带样式",
                                        options: ["呼吸光", "纯黑"], defaultValue: 0),
        ThemeSimulatorSettingDefinition(index: 18, kind: .stepper, title: "外部主题管理",
                                        detail: "切换内置或 /data 外部主题",
                                        options: ["内置 MiOS", "外部主题"], defaultValue: 1),
        ThemeSimulatorSettingDefinition(index: 19, kind: .action, title: "退出设置",
                                        detail: "返回主驾驶舱界面",
                                        options: ["返回"], defaultValue: 0)
    ]

    public static let defaultValues: [Int] = definitions.map(\.defaultValue)

    public static func category(_ index: Int) -> ThemeSimulatorSettingCategory {
        categories[Swift.min(Swift.max(0, index), categories.count - 1)]
    }

    public static func definition(row: Int) -> ThemeSimulatorSettingDefinition? {
        guard row >= 0, row < definitions.count else { return nil }
        return definitions[row]
    }

    public static func optionCount(row: Int) -> Int {
        definition(row: row)?.optionCount ?? 1
    }

    public static func defaultValue(row: Int) -> Int {
        definition(row: row)?.defaultValue ?? 0
    }

    public static func clampCategory(_ index: Int) -> Int {
        Swift.min(Swift.max(0, index), categories.count - 1)
    }

    public static func clampRowInCategory(category: Int, row: Int) -> Int {
        let count = self.category(category).rowCount
        guard count > 0 else { return 0 }
        return Swift.min(Swift.max(0, row), count - 1)
    }

    public static func globalRow(category: Int, rowInCategory: Int) -> Int {
        let cat = self.category(category)
        guard cat.rowCount > 0 else { return cat.firstRow }
        let row = Swift.min(Swift.max(0, rowInCategory), cat.rowCount - 1)
        return cat.firstRow + row
    }

    public static func optionLabel(row: Int, value: Int) -> String {
        guard let def = definition(row: row) else { return "\(value)" }
        guard value >= 0, value < def.options.count else { return "\(value)" }
        return def.options[value]
    }

    /// Cycle a row value modulo its option count (matches the parity host
    /// behaviour: rows with a single option stay put).
    public static func cycledValue(row: Int, current: Int, by delta: Int) -> Int {
        let count = optionCount(row: row)
        guard count > 1 else { return 0 }
        let wrapped = ((current + delta) % count + count) % count
        return wrapped
    }
}

/// Interactive settings state for the `PROG_MODAL_SET` page.
public struct ThemeSimulatorSettingsState: Equatable, Sendable {
    public private(set) var category: Int
    public private(set) var rowInCategory: Int
    public private(set) var editing: Bool
    /// Global-row value overrides on top of `ThemeSimulatorSettingsCatalog.defaultValues`.
    public private(set) var values: [Int: Int]

    public init(category: Int = 0,
                rowInCategory: Int = 0,
                editing: Bool = false,
                values: [Int: Int] = [:]) {
        let safeCategory = ThemeSimulatorSettingsCatalog.clampCategory(category)
        self.category = safeCategory
        self.rowInCategory = ThemeSimulatorSettingsCatalog.clampRowInCategory(category: safeCategory,
                                                                              row: rowInCategory)
        self.editing = editing
        var sanitized: [Int: Int] = [:]
        for (row, value) in values {
            guard ThemeSimulatorSettingsCatalog.definition(row: row) != nil else { continue }
            let count = ThemeSimulatorSettingsCatalog.optionCount(row: row)
            let clamped: Int
            if count > 1 {
                clamped = ((value % count) + count) % count
            } else {
                clamped = 0
            }
            if clamped != ThemeSimulatorSettingsCatalog.defaultValue(row: row) {
                sanitized[row] = clamped
            }
        }
        self.values = sanitized
        if !self.hasRow { self.editing = false }
    }

    public var currentCategory: ThemeSimulatorSettingCategory {
        ThemeSimulatorSettingsCatalog.category(category)
    }

    public var firstRow: Int { currentCategory.firstRow }
    public var rowCount: Int { currentCategory.rowCount }
    public var hasRow: Bool { rowCount > 0 }

    /// Global row index fed to the VM (`EXT_SET_ROW` / `opts.setRow`).
    public var globalRow: Int {
        ThemeSimulatorSettingsCatalog.globalRow(category: category, rowInCategory: rowInCategory)
    }

    public var currentDefinition: ThemeSimulatorSettingDefinition? {
        guard hasRow else { return nil }
        return ThemeSimulatorSettingsCatalog.definition(row: globalRow)
    }

    public var currentValue: Int {
        value(forRow: globalRow)
    }

    public var currentOptionCount: Int {
        guard hasRow else { return 1 }
        return ThemeSimulatorSettingsCatalog.optionCount(row: globalRow)
    }

    public func value(forRow row: Int) -> Int {
        values[row] ?? ThemeSimulatorSettingsCatalog.defaultValue(row: row)
    }

    public func value(at indexInCategory: Int) -> Int {
        let row = firstRow + indexInCategory
        return value(forRow: row)
    }

    public mutating func selectCategory(_ newCategory: Int) {
        let safe = ThemeSimulatorSettingsCatalog.clampCategory(newCategory)
        category = safe
        rowInCategory = 0
        editing = false
    }

    public mutating func selectRow(_ index: Int) {
        guard hasRow else { rowInCategory = 0; editing = false; return }
        let clamped = ThemeSimulatorSettingsCatalog.clampRowInCategory(category: category, row: index)
        if clamped != rowInCategory {
            rowInCategory = clamped
            editing = false
        }
    }

    public mutating func moveRow(by delta: Int) {
        selectRow(rowInCategory + delta)
    }

    public mutating func setEditing(_ on: Bool) {
        editing = hasRow ? on : false
    }

    public mutating func toggleEditing() {
        setEditing(!editing)
    }

    public mutating func setValue(_ newValue: Int, forRow row: Int) {
        guard ThemeSimulatorSettingsCatalog.definition(row: row) != nil else { return }
        let count = ThemeSimulatorSettingsCatalog.optionCount(row: row)
        let clamped: Int
        if count > 1 {
            clamped = ((newValue % count) + count) % count
        } else {
            clamped = 0
        }
        if clamped == ThemeSimulatorSettingsCatalog.defaultValue(row: row) {
            values.removeValue(forKey: row)
        } else {
            values[row] = clamped
        }
    }

    public mutating func setCurrentValue(_ newValue: Int) {
        guard hasRow else { return }
        setValue(newValue, forRow: globalRow)
    }

    public mutating func cycleCurrentValue(by delta: Int) {
        guard hasRow else { return }
        let row = globalRow
        let next = ThemeSimulatorSettingsCatalog.cycledValue(row: row,
                                                              current: value(forRow: row),
                                                              by: delta)
        setValue(next, forRow: row)
    }
}
