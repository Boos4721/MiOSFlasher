import Foundation

/// N1 EXT281 日夜默认值：跟随手机本地时间，19:00–07:00 视为夜间 (0)，其余白天 (1)。
/// 用户手动切换后保持用户选择，直到模拟器重新打开（新会话）才会再次跟随时间。
public enum DayNightMode {
    public static let nightStartHour = 19
    public static let dayStartHour = 7

    public static func isNight(date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= nightStartHour || hour < dayStartHour
    }

    /// EXT281 flag: 1 = daytime, 0 = night (matches existing simulator polarity).
    public static func defaultFlag(date: Date, calendar: Calendar = .current) -> Int {
        isNight(date: date, calendar: calendar) ? 0 : 1
    }

    /// Default weather flag for a fresh simulator session.
    public static func defaultWeatherFlag(date: Date = Date(), calendar: Calendar = .current) -> Int {
        defaultFlag(date: date, calendar: calendar)
    }

    /// Human label shown next to the day/night toggle.
    public static func paletteLabel(flag: Int) -> String {
        flag == 0 ? "当前：夜间配色" : "当前：白天配色"
    }
}

/// Tracks whether the user has manually toggled EXT281 during this simulator session.
public struct DayNightSession: Equatable, Sendable {
    public private(set) var flag: Int
    public private(set) var userOverrode: Bool

    public init(date: Date = Date(), calendar: Calendar = .current) {
        self.flag = DayNightMode.defaultFlag(date: date, calendar: calendar)
        self.userOverrode = false
    }

    public init(flag: Int, userOverrode: Bool) {
        self.flag = flag == 0 ? 0 : 1
        self.userOverrode = userOverrode
    }

    /// User manually toggled the day/night control: stick to that choice.
    public mutating func setUserFlag(_ newFlag: Int) {
        flag = newFlag == 0 ? 0 : 1
        userOverrode = true
    }

    /// Re-evaluate the time default only when the user has NOT overridden it.
    public mutating func refreshForTime(date: Date, calendar: Calendar = .current) {
        guard !userOverrode else { return }
        flag = DayNightMode.defaultFlag(date: date, calendar: calendar)
    }

    /// Apply to a fresh simulator state at session start.
    public static func applyDefault(to state: inout ThemeSimulatorState,
                                    date: Date = Date(),
                                    calendar: Calendar = .current) -> DayNightSession {
        var session = DayNightSession(date: date, calendar: calendar)
        state.weatherFlag = session.flag
        session.userOverrode = false
        return session
    }
}
