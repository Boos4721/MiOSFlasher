import XCTest
@testable import MiOSFlasherCore

final class SimulatorBootTests: XCTestCase {
    func testBootRunsFullTwoPointEightSecondTimingThenHandsOff() {
        var boot = SimulatorBootState(supportsBoot: true)
        XCTAssertFalse(boot.isBooting)
        XCTAssertEqual(boot.phase, .cockpit)
        let token = boot.replay()
        XCTAssertEqual(token, 1)
        XCTAssertTrue(boot.isBooting)
        XCTAssertEqual(boot.progress, 0, accuracy: 0.0001)

        boot.tick(dt: 1.4)
        XCTAssertTrue(boot.isBooting, "still in PROG_BOOT at 1.4s")
        XCTAssertEqual(boot.progress, 0.5, accuracy: 0.0001)

        // Crosses the 2.80s firmware boot window → automatic handoff to cockpit.
        boot.tick(dt: 1.4)
        XCTAssertFalse(boot.isBooting)
        XCTAssertEqual(boot.phase, .cockpit)
        XCTAssertEqual(boot.progress, 1, accuracy: 0.0001)
        XCTAssertEqual(boot.elapsed, SimulatorBootState.maxDuration, accuracy: 0.0001)

        boot.tick(dt: 5)
        XCTAssertEqual(boot.elapsed, SimulatorBootState.maxDuration, accuracy: 0.0001)

        // Replay increments the request token and restarts timing.
        let second = boot.replay()
        XCTAssertEqual(second, 2)
        XCTAssertTrue(boot.isBooting)
        XCTAssertEqual(boot.elapsed, 0, accuracy: 0.0001)
    }

    func testSkipJumpsStraightToCockpitAndIncrementsSkipToken() {
        var boot = SimulatorBootState(supportsBoot: true)
        boot.replay()
        boot.tick(dt: 0.8)
        XCTAssertTrue(boot.isBooting)
        let skipToken = boot.skip()
        XCTAssertEqual(skipToken, 1)
        XCTAssertFalse(boot.isBooting)
        XCTAssertTrue(boot.wasSkipped)
        XCTAssertEqual(boot.progress, 1, accuracy: 0.0001)
        // Skipping while already in cockpit is a no-op.
        XCTAssertEqual(boot.skip(), 1)
        // Replay after skip starts clean.
        boot.replay()
        XCTAssertTrue(boot.isBooting)
        XCTAssertFalse(boot.wasSkipped)
        XCTAssertEqual(boot.progress, 0, accuracy: 0.0001)
    }

    func testThemeWithoutBootFlagStaysInCockpit() {
        var boot = SimulatorBootState(supportsBoot: false)
        let token = boot.replay()
        XCTAssertEqual(token, 1)
        XCTAssertFalse(boot.isBooting, "no FLAG_HAS_BOOT/PROG_BOOT theme must not stay in boot")
        XCTAssertEqual(boot.phase, .cockpit)
        XCTAssertEqual(boot.skip(), 0, "nothing to skip")
        boot.tick(dt: 1.0)
        XCTAssertFalse(boot.isBooting)
    }

    func testMarkCompletedFromVMSignal() {
        var boot = SimulatorBootState(supportsBoot: true)
        boot.replay()
        boot.tick(dt: 0.5)
        boot.markCompleted()
        XCTAssertFalse(boot.isBooting)
        XCTAssertEqual(boot.progress, 1, accuracy: 0.0001)
        // A stale VM completion after a replay must not finish the new boot.
        boot.replay()
        boot.markCompleted()
        XCTAssertFalse(boot.isBooting)
    }

    func testTokensApplyToSimulatorStateAndOptions() {
        var boot = SimulatorBootState(supportsBoot: true)
        boot.replay()
        boot.skip()
        boot.replay()
        var state = ThemeSimulatorState.cockpitDefault
        boot.apply(to: &state)
        XCTAssertEqual(state.bootRequest, 2)
        XCTAssertEqual(state.bootSkip, 1)
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.bootRequest, 2)
        XCTAssertEqual(options.bootSkip, 1)
        let encoded = ThemeSimulatorBridge.encodeOptions(options)
        XCTAssertTrue(encoded.contains("\"bootRequest\":2"))
        XCTAssertTrue(encoded.contains("\"bootSkip\":1"))
        XCTAssertEqual(options.powerOn, true)
    }

    func testSetEditPulseTokenIncrementsMonotonically() {
        var state = ThemeSimulatorState.cockpitDefault
        XCTAssertEqual(state.settingsEditPulse, 0)
        state.sendSettingsEditPulse()
        state.sendSettingsEditPulse()
        XCTAssertEqual(state.settingsEditPulse, 2)
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.setEditPulse, 2)
        XCTAssertEqual(options.setEdit, 0)
        let decoded = (try? JSONSerialization.jsonObject(with: Data(ThemeSimulatorBridge.encodeOptions(options).utf8))) as? [String: Any]
        XCTAssertEqual(decoded?["setEditPulse"] as? Int, 2)
    }
}
