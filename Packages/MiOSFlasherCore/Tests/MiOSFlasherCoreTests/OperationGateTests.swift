import XCTest
@testable import MiOSFlasherCore

final class OperationGateTests: XCTestCase {
    func testMutualExclusionAndScopedEnd() {
        var gate = OperationGate()
        XCTAssertTrue(gate.begin(.flashing))
        XCTAssertEqual(gate.current, .flashing)
        XCTAssertFalse(gate.canBegin(.theme))
        XCTAssertFalse(gate.canBegin(.wifi))
        XCTAssertFalse(gate.begin(.connecting))
        // Ending a different operation must not release the active one.
        gate.end(.wifi)
        XCTAssertEqual(gate.current, .flashing)
        gate.end(.flashing)
        XCTAssertEqual(gate.current, .idle)
        XCTAssertTrue(gate.begin(.theme))
        XCTAssertFalse(gate.begin(.flashing))
    }

    func testCooldownBlocksFlashAndThemeOnly() {
        var gate = OperationGate()
        let now = Date(timeIntervalSince1970: 1_000)
        gate.startCooldown(seconds: 45, now: now)
        XCTAssertEqual(gate.cooldownRemaining(now: now), 45, accuracy: 0.001)
        XCTAssertTrue(gate.inCooldown(now: now.addingTimeInterval(44)))
        XCTAssertFalse(gate.inCooldown(now: now.addingTimeInterval(46)))

        XCTAssertFalse(gate.begin(.flashing, now: now.addingTimeInterval(10)))
        XCTAssertFalse(gate.begin(.theme, now: now.addingTimeInterval(10)))
        XCTAssertTrue(gate.begin(.connecting, now: now.addingTimeInterval(10)))
        gate.end(.connecting)
        XCTAssertTrue(gate.begin(.wifi, now: now.addingTimeInterval(10)))
        gate.end(.wifi)

        XCTAssertTrue(gate.begin(.flashing, now: now.addingTimeInterval(45)))
    }

    func testCooldownDoesNotReleaseActiveOperation() {
        var gate = OperationGate()
        let now = Date(timeIntervalSince1970: 2_000)
        XCTAssertTrue(gate.begin(.flashing, now: now))
        gate.startCooldown(seconds: 30, now: now)
        XCTAssertEqual(gate.current, .flashing)
        gate.end(.flashing)
        XCTAssertEqual(gate.current, .idle)
        XCTAssertTrue(gate.inCooldown(now: now.addingTimeInterval(1)))
        gate.clearCooldown()
        XCTAssertTrue(gate.begin(.theme, now: now.addingTimeInterval(1)))
    }
}
