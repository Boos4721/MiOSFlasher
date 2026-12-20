import XCTest
@testable import MiOSFlasherCore

final class SimulatorInputInjectionTests: XCTestCase {
    func testEventCodesAndTitles() {
        XCTAssertEqual(SimulatorInputEvent.allCases.map(\.rawValue), ["wheel_up", "wheel_down", "confirm", "back"])
        XCTAssertEqual(SimulatorInputEvent.wheelUp.code, 1)
        XCTAssertEqual(SimulatorInputEvent.wheelDown.code, 2)
        XCTAssertEqual(SimulatorInputEvent.confirm.code, 3)
        XCTAssertEqual(SimulatorInputEvent.back.code, 4)
        XCTAssertEqual(SimulatorInputEvent.confirm.title, "确认")
    }

    func testSettingsWheelMovesRowAndConfirmTogglesEdit() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .settings
        XCTAssertEqual(state.settings.globalRow, 0)
        let down = SimulatorInputInjector.inject(.wheelDown, into: state)
        XCTAssertTrue(down.handled)
        XCTAssertEqual(down.state.settings.globalRow, 1)
        let up = SimulatorInputInjector.inject(.wheelUp, into: down.state)
        XCTAssertEqual(up.state.settings.globalRow, 0)
        // Wheel up at the first row clamps.
        let clamped = SimulatorInputInjector.inject(.wheelUp, into: up.state)
        XCTAssertEqual(clamped.state.settings.globalRow, 0)

        let edit = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertTrue(edit.state.settings.editing)
        XCTAssertTrue(edit.actionSummary.contains("进入编辑"))
        let exit = SimulatorInputInjector.inject(.confirm, into: edit.state)
        XCTAssertFalse(exit.state.settings.editing)
        XCTAssertTrue(exit.actionSummary.contains("退出编辑"))

        let back = SimulatorInputInjector.inject(.back, into: state)
        XCTAssertEqual(back.state.dockPage, .home)
        let backFromEdit = SimulatorInputInjector.inject(.back, into: edit.state)
        XCTAssertFalse(backFromEdit.state.settings.editing)
        XCTAssertEqual(backFromEdit.state.dockPage, .settings, "back in edit only exits edit first")
    }

    func testSettingsValueChangeUsesExistingStateMutators() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .settings
        state.settings.moveRow(by: 1) // 能量回收
        state.settings.setEditing(true)
        let before = state.settings.value(forRow: 1)
        // Host panel uses cycleCurrentValue; injector confirm while editing exits edit.
        var next = state
        next.settings.cycleCurrentValue(by: 1)
        XCTAssertNotEqual(next.settings.value(forRow: 1), before)
        let outcome = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertFalse(outcome.state.settings.editing)
        XCTAssertEqual(outcome.state.settings.value(forRow: 1), before)
    }

    func testRingingWheelDownAnswersWheelUpRejects() {
        var state = ThemeSimulatorState.cockpitDefault
        state.callState = 1
        state.incomingCall = true
        state.callContact = "驾驶员 (138****8888)"
        let answer = SimulatorInputInjector.inject(.wheelDown, into: state)
        XCTAssertEqual(answer.state.callState, 2)
        XCTAssertEqual(answer.state.callElapsedSeconds, 0)
        XCTAssertTrue(answer.actionSummary.contains("接听"))
        let reject = SimulatorInputInjector.inject(.wheelUp, into: state)
        XCTAssertEqual(reject.state.callState, 0)
        XCTAssertFalse(reject.state.incomingCall)
        XCTAssertEqual(reject.state.callContact, "")
        XCTAssertTrue(reject.actionSummary.contains("拒接"))
        // Confirm while ringing has no mapping here -> falls through to page behavior.
        let confirm = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertEqual(confirm.state.callState, 1)
    }

    func testInCallConfirmHangsUpAndWheelChangesVolume() {
        var state = ThemeSimulatorState.cockpitDefault
        state.callState = 2
        state.incomingCall = true
        state.callContact = "驾驶员"
        let volumeBefore = state.volumePercent
        let up = SimulatorInputInjector.inject(.wheelUp, into: state)
        XCTAssertEqual(up.state.callState, 2)
        XCTAssertEqual(up.state.volumeTrigger, state.volumeTrigger + 1)
        XCTAssertEqual(up.state.volumeDirection, 1)
        XCTAssertEqual(up.state.volumePercent, volumeBefore + 5, accuracy: 0.001)
        let down = SimulatorInputInjector.inject(.wheelDown, into: state)
        XCTAssertEqual(down.state.volumeDirection, 0)
        XCTAssertEqual(down.state.volumePercent, volumeBefore - 5, accuracy: 0.001)
        let hangup = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertEqual(hangup.state.callState, 0)
        XCTAssertFalse(hangup.state.incomingCall)
        XCTAssertTrue(hangup.actionSummary.contains("挂断"))
    }

    func testMusicConfirmTogglesPlaybackAndWheelIsVolumeHUD() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .music
        state.musicPlaying = true
        let pause = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertFalse(pause.state.musicPlaying)
        let play = SimulatorInputInjector.inject(.confirm, into: pause.state)
        XCTAssertTrue(play.state.musicPlaying)
        let up = SimulatorInputInjector.inject(.wheelUp, into: state)
        XCTAssertEqual(up.state.volumeDirection, 1)
        XCTAssertEqual(up.state.volumeTrigger, state.volumeTrigger + 1)
        let back = SimulatorInputInjector.inject(.back, into: state)
        XCTAssertEqual(back.state.dockPage, .home)
    }

    func testGenericPagesAndVolumeClamp() {
        var state = ThemeSimulatorState.cockpitDefault
        state.volumePercent = 98
        let up = SimulatorInputInjector.inject(.wheelUp, into: state)
        XCTAssertEqual(up.state.volumePercent, 100, accuracy: 0.001)
        let irable = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertEqual(irable.state.dockPage, .settings, "confirm on cockpit opens settings page")
        let backOnHome = SimulatorInputInjector.inject(.back, into: state)
        XCTAssertFalse(backOnHome.handled)
        var navi = state
        navi.dockPage = .navigation
        navi.naviMode = true
        let back = SimulatorInputInjector.inject(.back, into: navi)
        XCTAssertEqual(back.state.dockPage, .home)
        XCTAssertFalse(back.state.naviMode)
    }

    func testSettingsConfirmEnterFiresEditPulseAndWheelCyclesValueInEdit() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .settings
        state.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 3) // 背景风格
        XCTAssertEqual(state.settingsEditPulse, 0)
        let edit = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertTrue(edit.state.settings.editing)
        XCTAssertEqual(edit.state.settingsEditPulse, 1, "confirm entering edit must fire the EXT_SET_EDIT pulse themes piggyback on")
        let before = edit.state.settings.currentValue
        let cycled = SimulatorInputInjector.inject(.wheelDown, into: edit.state)
        XCTAssertEqual(cycled.state.settings.globalRow, 17, "wheel in edit must not move the row")
        XCTAssertNotEqual(cycled.state.settings.currentValue, before, "wheel in edit cycles the value")
        XCTAssertEqual(cycled.state.settingsEditPulse, 2, "value change in edit also pulses")
        let exit = SimulatorInputInjector.inject(.confirm, into: cycled.state)
        XCTAssertFalse(exit.state.settings.editing)
        XCTAssertEqual(exit.state.settingsEditPulse, 2, "exiting edit does not pulse again")
    }

    func testSettingsValueHelpersPulseForAccentPiggybackRows() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .settings
        state.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 3) // 背景风格 -> 主色调
        state.setCurrentSettingsValue(1)
        XCTAssertEqual(state.settings.currentValue, 1)
        XCTAssertEqual(state.settingsEditPulse, 1, "chip value change must pulse so accent steps")
        state.cycleCurrentSettingsValue(by: 1)
        XCTAssertEqual(state.settingsEditPulse, 2)
        let encoded = ThemeSimulatorBridge.encodeState(state)
        XCTAssertTrue(encoded.optionsJSON.contains("\"setEditPulse\":2"))
    }

    func testGearCFMapToFirmwareIDsThreeAndFour() {
        XCTAssertEqual(ThemeSimulatorGear.c.gearId, 3)
        XCTAssertEqual(ThemeSimulatorGear.f.gearId, 4)
        XCTAssertEqual(ThemeSimulatorGear.pickerOrder, [.p, .r, .h, .a, .e, .c, .f, .d, .s, .x1, .x2])
        var state = ThemeSimulatorState.cockpitDefault
        state.gear = .c
        let cTelem = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(cTelem.gearId, 3)
        XCTAssertEqual(cTelem.ready, 1)
        state.gear = .f
        let fTelem = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(fTelem.gearId, 4)
        XCTAssertEqual(fTelem.ready, 1)
        XCTAssertGreaterThan(fTelem.powerW, cTelem.powerW, "F （激烈） out-powers C （滑行） at same speed")
    }

    func testStateRoundTripsThroughCoreStateEquality() {
        // Ensure injected outcomes remain valid ThemeSimulatorState values that
        // the bridge can encode for the VM (no hidden state).
        let outcome = SimulatorInputInjector.inject(.confirm, into: .cockpitDefault)
        let encoded = ThemeSimulatorBridge.encodeState(outcome.state)
        XCTAssertFalse(encoded.telemetryJSON.isEmpty)
        XCTAssertTrue(encoded.optionsJSON.contains("setCat"))
    }
}
