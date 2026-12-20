import Foundation

/// Bottom-dock pages of the dashboard simulator.
///
/// `navigation`/`music`/`settings`/`battery`/`phone` keep the legacy Pure
/// mapping (`dockIndex` / `modalProgram`) for health-matrix vectors and
/// legacy states. Live simulator dock pages are probed from the loaded
/// theme package (`ThemeSimulatorDockProbe`) and carried in
/// `ThemeSimulatorState.dockEntries`.
public enum ThemeSimulatorDockPage: String, CaseIterable, Equatable, Sendable, Codable {
    case home
    case navigation
    case music
    case settings
    case battery
    case phone
    case messages
    case trip
    case custom

    public var title: String {
        switch self {
        case .home: return "仪表"
        case .navigation: return "导航"
        case .music: return "音乐"
        case .settings: return "设置"
        case .battery: return "电量"
        case .phone: return "电话"
        case .messages: return "消息"
        case .trip: return "行程"
        case .custom: return "页面"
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
        case .messages: return 0
        case .trip: return 4
        case .custom: return 0
        }
    }

    /// Modal program launched by `opts.modal`; nil for cockpit and the
    /// call-popup based phone page. Unknown/custom programs resolve their
    /// modal ID through the probed dock entry instead.
    public var modalProgram: Int? {
        switch self {
        case .home, .phone, .custom: return nil
        case .navigation: return ThemeSimulatorBridge.naviModalProgram
        case .music: return ThemeSimulatorBridge.musicModalProgram
        case .settings: return ThemeSimulatorBridge.settingsModalProgram
        case .battery: return ThemeSimulatorBridge.batteryModalProgram
        case .messages: return ThemeSimulatorBridge.msgModalProgram
        case .trip: return ThemeDockProgram.modalTrip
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
    /// 固件行语义提示（来自共享 settings_defs.json，供设置页底部提示使用，不硬编码主题名）。
    public let semantic: String

    public var optionCount: Int { Swift.max(1, options.count) }

    public init(index: Int,
                kind: ThemeSimulatorSettingKind,
                title: String,
                detail: String,
                options: [String],
                defaultValue: Int,
                semantic: String = "") {
        self.index = index
        self.kind = kind
        self.title = title
        self.detail = detail
        self.options = options
        self.defaultValue = defaultValue
        self.semantic = semantic
    }
}

public struct ThemeSimulatorSettingCategory: Equatable, Sendable {
    public let index: Int
    public let title: String
    public let firstRow: Int
    public let rowCount: Int

    public init(index: Int, title: String, firstRow: Int, rowCount: Int) {
        self.index = index
        self.title = title
        self.firstRow = firstRow
        self.rowCount = rowCount
    }
}

/// 共享 `App/Resources/Simulator/settings_defs.json` 的解码结果。
public struct ThemeSimulatorSettingsCatalogData: Equatable, Sendable {
    public let categories: [ThemeSimulatorSettingCategory]
    public let definitions: [ThemeSimulatorSettingDefinition]
}

/// Host-side mirror of the VM `SET_DEFS` settings table, loaded from the
/// shared `settings_defs.json` resource (single source of truth for the
/// simulator settings panel and the health matrix).
public enum ThemeSimulatorSettingsCatalog {
    public static let resourceName = "settings_defs"

    private struct JSONCatalog: Decodable {
        struct Category: Decodable {
            let index: Int
            let title: String
            let firstRow: Int
            let rowCount: Int
        }
        struct Row: Decodable {
            let index: Int
            let kind: Int
            let title: String
            let detail: String
            let options: [String]
            let defaultValue: Int
            let semantic: String?
        }
        let schema: Int
        let categories: [Category]
        let rows: [Row]
    }

    public static func resourceURL() -> URL? {
        var candidates: [URL] = []
        candidates.append(contentsOf: [
            Bundle.main.url(forResource: resourceName, withExtension: "json", subdirectory: "Simulator"),
            Bundle.main.url(forResource: resourceName, withExtension: "json"),
        ].compactMap { $0 })
        // Repo checkout fallback for `swift test` / previews where Bundle.main is the test runner.
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(sourceRoot
            .appendingPathComponent("App/Resources/Simulator/\(resourceName).json"))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public static func rawJSONData() -> Data? {
        guard let url = resourceURL() else { return nil }
        return try? Data(contentsOf: url)
    }

    public static func rawJSONString() -> String? {
        rawJSONData().map { String(decoding: $0, as: UTF8.self) }
    }

    public static func decode(_ data: Data) throws -> ThemeSimulatorSettingsCatalogData {
        let json = try JSONDecoder().decode(JSONCatalog.self, from: data)
        let categories = json.categories
            .sorted { $0.index < $1.index }
            .map { ThemeSimulatorSettingCategory(index: $0.index,
                                                 title: $0.title,
                                                 firstRow: $0.firstRow,
                                                 rowCount: $0.rowCount) }
        let definitions = json.rows
            .sorted { $0.index < $1.index }
            .map { row in
                ThemeSimulatorSettingDefinition(index: row.index,
                                                kind: ThemeSimulatorSettingKind(rawValue: row.kind) ?? .toggle,
                                                title: row.title,
                                                detail: row.detail,
                                                options: row.options,
                                                defaultValue: row.defaultValue,
                                                semantic: row.semantic ?? "")
            }
        return ThemeSimulatorSettingsCatalogData(categories: categories, definitions: definitions)
    }

    private static let loaded: ThemeSimulatorSettingsCatalogData = {
        if let data = rawJSONData(), let decoded = try? decode(data) {
            return decoded
        }
        return ThemeSimulatorSettingsCatalogData(categories: [], definitions: [])
    }()

    public static var categories: [ThemeSimulatorSettingCategory] { loaded.categories }
    public static var definitions: [ThemeSimulatorSettingDefinition] { loaded.definitions }
    public static var defaultValues: [Int] { definitions.map(\.defaultValue) }

    public static func category(_ index: Int) -> ThemeSimulatorSettingCategory {
        guard !categories.isEmpty else {
            return ThemeSimulatorSettingCategory(index: index, title: "", firstRow: 0, rowCount: 0)
        }
        return categories[Swift.min(Swift.max(0, index), categories.count - 1)]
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

    public static func semantic(row: Int) -> String {
        definition(row: row)?.semantic ?? ""
    }

    public static func clampCategory(_ index: Int) -> Int {
        guard !categories.isEmpty else { return 0 }
        return Swift.min(Swift.max(0, index), categories.count - 1)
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
