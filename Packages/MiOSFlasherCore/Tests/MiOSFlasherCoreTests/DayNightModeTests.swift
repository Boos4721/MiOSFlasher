import XCTest
@testable import MiOSFlasherCore

final class DayNightModeTests: XCTestCase {
    private func date(hour: Int, minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: hour, minute: minute))!
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testBoundariesOfNightWindow() {
        // 18:59 day, 19:00 night, 06:59 night, 07:00 day.
        XCTAssertEqual(DayNightMode.defaultFlag(date: date(hour: 18, minute: 59), calendar: utc), 1)
        XCTAssertEqual(DayNightMode.defaultFlag(date: date(hour: 19, minute: 0), calendar: utc), 0)
        XCTAssertEqual(DayNightMode.defaultFlag(date: date(hour: 6, minute: 59), calendar: utc), 0)
        XCTAssertEqual(DayNightMode.defaultFlag(date: date(hour: 7, minute: 0), calendar: utc), 1)
        XCTAssertFalse(DayNightMode.isNight(date: date(hour: 12), calendar: utc))
        XCTAssertTrue(DayNightMode.isNight(date: date(hour: 23), calendar: utc))
    }

    func testSessionAppliesTimeDefaultAndRespectsUserOverride() {
        var session = DayNightSession(date: date(hour: 20), calendar: utc)
        XCTAssertEqual(session.flag, 0)
        XCTAssertFalse(session.userOverrode)

        // Time passes into morning: not overridden yet, follows time.
        session.refreshForTime(date: date(hour: 8), calendar: utc)
        XCTAssertEqual(session.flag, 1)

        // User toggles to night -> override sticks even at midday.
        session.setUserFlag(0)
        XCTAssertTrue(session.userOverrode)
        XCTAssertEqual(session.flag, 0)
        session.refreshForTime(date: date(hour: 12), calendar: utc)
        XCTAssertEqual(session.flag, 0, "manual override must stick")

        // Reopening simulator = new session, follows time again.
        let reopened = DayNightSession(date: date(hour: 12), calendar: utc)
        XCTAssertEqual(reopened.flag, 1)
        XCTAssertFalse(reopened.userOverrode)
    }

    func testSetUserFlagNormalizesAndAppliesToState() {
        var session = DayNightSession(date: date(hour: 12), calendar: utc)
        session.setUserFlag(5)
        XCTAssertEqual(session.flag, 1)
        session.setUserFlag(-3)
        XCTAssertEqual(session.flag, 1, "any non-zero flag normalizes to daytime (1)")

        var state = ThemeSimulatorState.cockpitDefault
        state.weatherFlag = 1
        let applied = DayNightSession.applyDefault(to: &state, date: date(hour: 22), calendar: utc)
        XCTAssertEqual(applied.flag, 0)
        XCTAssertEqual(state.weatherFlag, 0)
        XCTAssertFalse(applied.userOverrode)
    }

    func testPaletteLabelMatchesFlag() {
        XCTAssertEqual(DayNightMode.paletteLabel(flag: 0), "当前：夜间配色")
        XCTAssertEqual(DayNightMode.paletteLabel(flag: 1), "当前：白天配色")
    }
}
