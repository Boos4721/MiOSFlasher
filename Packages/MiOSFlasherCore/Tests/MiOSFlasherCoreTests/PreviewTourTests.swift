import XCTest
@testable import MiOSFlasherCore

final class PreviewTourTests: XCTestCase {
    private let base = ThemeSimulatorState.cockpitDefault

    func testSceneOrderAndDurationsMatchScript() {
        let scenes = PreviewTourScene.allCases
        XCTAssertEqual(scenes.map(\.title), [
            "驾驶舱巡航", "全屏加速", "换挡", "倒车", "充电",
            "来电响铃", "通话中", "音量 HUD", "转向/双闪", "导航投屏",
            "设置页", "音乐页", "电量页", "电话页", "夜间模式", "回到驾驶舱"
        ])
        XCTAssertEqual(scenes.map(\.rawValue), Array(0..<16))
        for scene in scenes {
            XCTAssertGreaterThanOrEqual(scene.duration, 2.5, "\(scene) duration too short")
            XCTAssertLessThanOrEqual(scene.duration, 3.0, "\(scene) duration too long")
        }
    }

    func testCruiseSpeedRampIsMonotonicThrough42To88() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        XCTAssertEqual(tour.status, .playing)
        XCTAssertEqual(tour.currentScene, .cruise)
        var previous = 0.0
        var speeds: [Double] = [tour.currentState?.speedKmh ?? -1]
        for step in 1...29 {
            let state = tour.tick(dt: 0.1)!
            XCTAssertEqual(state.gear, .d)
            XCTAssertGreaterThanOrEqual(state.speedKmh, previous, "speed must not drop at step \(step)")
            previous = state.speedKmh
            speeds.append(state.speedKmh)
            XCTAssertEqual(tour.currentScene, .cruise)
        }
        XCTAssertEqual(speeds.first ?? -1, 0, accuracy: 0.0001)
        let mid = tour.currentState
        XCTAssertNotNil(mid)
        // Scene-local time 1.5 s passes through 42 km/h; sample via a fresh tour.
        var midTour = PreviewTour(baseState: base)
        midTour.start()
        let at42 = midTour.tick(dt: 1.5)!
        XCTAssertEqual(at42.speedKmh, 42, accuracy: 0.001)
        let near88 = midTour.tick(dt: 1.4)!
        XCTAssertGreaterThan(near88.speedKmh, 84)
        XCTAssertGreaterThan(speeds.last ?? 0, 84)
    }

    func testBoostSceneExceeds60Sustained() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        tour.tick(dt: 3.0)
        XCTAssertEqual(tour.currentScene, .boost)
        for _ in 0..<29 {
            let state = tour.tick(dt: 0.1)!
            XCTAssertEqual(state.gear, .d)
            XCTAssertGreaterThan(state.speedKmh, 60)
            let telemetry = ThemeSimulatorBridge.telemetry(for: state)
            XCTAssertGreaterThan(telemetry.speed, 60)
            XCTAssertEqual(tour.currentScene, .boost)
        }
    }

    func testShiftSceneSwitchesX1ToX2AtSpeed() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .shift)
        let start = tour.currentState!
        XCTAssertEqual(start.gear, .x1)
        XCTAssertGreaterThan(start.speedKmh, 60)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: start).gearId, 5)

        let early = tour.tick(dt: 1.4)!
        XCTAssertEqual(early.gear, .x1)
        let late = tour.tick(dt: 0.2)!
        XCTAssertEqual(late.gear, .x2)
        XCTAssertGreaterThan(late.speedKmh, early.speedKmh)
        let telemetry = ThemeSimulatorBridge.telemetry(for: late)
        XCTAssertEqual(telemetry.gearId, 6)
        XCTAssertEqual(telemetry.nitroAct, 1)
    }

    func testReverseSceneSetsExt198ReverseState() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .reverse)
        let state = tour.currentState!
        XCTAssertEqual(state.gear, .r)
        let telemetry = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(telemetry.reverseState, 1)
        XCTAssertEqual(telemetry.gearId, 3)
        XCTAssertEqual(telemetry.ready, 1)
        let later = tour.tick(dt: 2.0)!
        XCTAssertEqual(later.gear, .r)
        XCTAssertLessThanOrEqual(later.speedKmh, 8)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: later).reverseState, 1)
    }

    func testChargingSceneRaisesBatterySlowly() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .charging)
        let start = tour.currentState!
        XCTAssertEqual(start.gear, .p)
        XCTAssertTrue(start.charging)
        XCTAssertEqual(start.speedKmh, 0)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: start).charging, 1)

        let mid = tour.tick(dt: 1.5)!
        XCTAssertGreaterThan(mid.batteryPercent, start.batteryPercent)
        XCTAssertLessThan(mid.batteryPercent - start.batteryPercent, 1.5, "battery should rise slowly")
        let end = tour.tick(dt: 1.4)!
        XCTAssertGreaterThan(end.batteryPercent, mid.batteryPercent)
        XCTAssertTrue(end.charging)
    }

    func testCallScenesSetExt285And286() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .incomingCall)
        let ringing = tour.currentState!
        XCTAssertEqual(ringing.callState, 1)
        XCTAssertEqual(ringing.callElapsedSeconds, 0)
        XCTAssertTrue(ringing.incomingCall)
        XCTAssertFalse(ringing.callContact.isEmpty)
        let ringingTelemetry = ThemeSimulatorBridge.telemetry(for: ringing)
        XCTAssertEqual(ringingTelemetry.callState, 1)
        XCTAssertEqual(ringingTelemetry.callElapsedS, 0)
        XCTAssertEqual(ringingTelemetry.popupActive, 1)

        let stillRinging = tour.tick(dt: 1.0)!
        XCTAssertEqual(stillRinging.callState, 1)
        XCTAssertEqual(tour.currentScene, .incomingCall)

        tour.tick(dt: 2.0) // wraps into in-call
        XCTAssertEqual(tour.currentScene, .inCall)
        var previousElapsed = 0.0
        for _ in 0..<10 {
            let state = tour.tick(dt: 0.1)!
            XCTAssertEqual(tour.currentScene, .inCall)
            XCTAssertEqual(state.callState, 2)
            XCTAssertTrue(state.incomingCall)
            XCTAssertGreaterThan(state.callElapsedSeconds, previousElapsed)
            previousElapsed = state.callElapsedSeconds
            let telemetry = ThemeSimulatorBridge.telemetry(for: state)
            XCTAssertEqual(telemetry.callState, 2)
            XCTAssertEqual(telemetry.callElapsedS, state.callElapsedSeconds, accuracy: 0.0001)
        }
        XCTAssertGreaterThan(previousElapsed, 0.5)

        let after = tour.tick(dt: 2.5)!
        XCTAssertEqual(tour.currentScene, .volumeHUD)
        XCTAssertEqual(after.callState, 0)
        XCTAssertFalse(after.incomingCall)
        XCTAssertEqual(after.callElapsedSeconds, 0)
    }

    func testVolumeSceneFiresTriggerAndAutoHideWindow() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .volumeHUD)
        let start = tour.currentState!
        XCTAssertEqual(start.volumeTrigger, base.volumeTrigger + 1)
        XCTAssertEqual(start.volumeDirection, 1)
        XCTAssertEqual(start.volumePercent, base.volumePercent, accuracy: 0.001)

        let mid = tour.tick(dt: 0.5)!
        XCTAssertGreaterThan(mid.volumePercent, start.volumePercent)
        XCTAssertEqual(mid.volumeTrigger, start.volumeTrigger, "trigger fires once per scene entry")
        XCTAssertEqual(tour.currentScene, .volumeHUD)

        // Second loop entry increments the trigger again so the theme re-shows the HUD.
        var secondLoop = PreviewTour(baseState: base)
        secondLoop.start(at: .volumeHUD)
        let firstTrigger = secondLoop.currentState!.volumeTrigger
        secondLoop.tick(dt: Double(PreviewTourScene.allCases.count) * 3.0)
        XCTAssertEqual(secondLoop.currentScene, .volumeHUD)
        XCTAssertEqual(secondLoop.currentState!.volumeTrigger, firstTrigger + 1)
    }

    func testSignalsScenePhasesLeftRightHazard() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .signals)
        let left = tour.currentState!
        XCTAssertTrue(left.turnLeft); XCTAssertFalse(left.turnRight); XCTAssertFalse(left.hazard)

        let right = tour.tick(dt: 1.0)!
        XCTAssertFalse(right.turnLeft); XCTAssertTrue(right.turnRight); XCTAssertFalse(right.hazard)

        let hazard = tour.tick(dt: 1.0)!
        XCTAssertFalse(hazard.turnLeft); XCTAssertFalse(hazard.turnRight); XCTAssertTrue(hazard.hazard)
        let telemetry = ThemeSimulatorBridge.telemetry(for: hazard)
        XCTAssertEqual(telemetry.hazard, 1)
        XCTAssertEqual(telemetry.turnL, 0)
        XCTAssertEqual(telemetry.turnR, 0)
    }

    func testNavigationSceneSetsNaviModal() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .navigation)
        let state = tour.currentState!
        XCTAssertTrue(state.naviMode)
        XCTAssertEqual(state.gear, .d)
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.modal, ThemeSimulatorBridge.naviModalProgram)
    }

    func testReturnCruiseDeceleratesThenWrapsToFirstScene() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .returnCruise)
        let start = tour.currentState!
        XCTAssertEqual(start.gear, .d)
        XCTAssertEqual(start.speedKmh, 42, accuracy: 0.001)

        let cruiseHold = tour.tick(dt: 1.0)!
        XCTAssertEqual(cruiseHold.speedKmh, 42, accuracy: 0.001)
        let slowing = tour.tick(dt: 1.5)!
        XCTAssertEqual(tour.currentScene, .returnCruise)
        XCTAssertEqual(slowing.speedKmh, 21, accuracy: 0.001)
        XCTAssertEqual(slowing.gear, .d)

        let wrapped = tour.tick(dt: 0.6)!
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertEqual(tour.completedLoops, 1)
        XCTAssertEqual(tour.sceneIndex, 0)
        XCTAssertEqual(tour.sceneElapsed, 0.1, accuracy: 0.0001)
        XCTAssertEqual(wrapped.gear, .d)
        XCTAssertEqual(wrapped.speedKmh, 2.8, accuracy: 0.001)
    }

    func testLoopWrapWalksAllScenesInOrderAndWraps() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        var visited: [PreviewTourScene] = [tour.currentScene!]
        for _ in 0..<(PreviewTourScene.allCases.count - 1) {
            tour.tick(dt: 3.0)
            visited.append(tour.currentScene!)
        }
        XCTAssertEqual(visited, PreviewTourScene.allCases)
        XCTAssertEqual(tour.completedLoops, 0)

        tour.tick(dt: 3.0)
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertEqual(tour.completedLoops, 1)
        XCTAssertEqual(tour.sceneElapsed, 0, accuracy: 0.0001)
    }

    func testLargeTickWrapsMultipleScenes() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        let state = tour.tick(dt: 33.5)!
        XCTAssertEqual(tour.currentScene, .musicPage)
        XCTAssertEqual(tour.completedLoops, 0)
        XCTAssertEqual(tour.sceneElapsed, 0.5, accuracy: 0.0001)
        XCTAssertEqual(state.dockPage, .music)
        XCTAssertEqual(state.speedKmh, 42, accuracy: 0.001)
        XCTAssertEqual(state.musicProgressSeconds, base.musicProgressSeconds + 4, accuracy: 0.001)
    }

    func testPauseOnInteractionFreezesAndResumeContinuesCurrentScene() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        let before = tour.tick(dt: 0.5)!
        XCTAssertEqual(tour.sceneElapsed, 0.5, accuracy: 0.0001)
        XCTAssertEqual(before.speedKmh, 14, accuracy: 0.001)

        tour.pauseForInteraction()
        XCTAssertEqual(tour.status, .pausedByInteraction)
        XCTAssertTrue(tour.status.isPaused)
        XCTAssertFalse(tour.status.isPlaying)
        XCTAssertNil(tour.tick(dt: 1.0), "paused-by-interaction tour must not advance")
        XCTAssertEqual(tour.sceneIndex, 0)
        XCTAssertEqual(tour.sceneElapsed, 0.5, accuracy: 0.0001)
        XCTAssertEqual(tour.currentState, before)
        // Repeated interactions keep the tour paused at the same point.
        tour.pauseForInteraction()
        XCTAssertEqual(tour.status, .pausedByInteraction)

        tour.resume()
        XCTAssertEqual(tour.status, .playing)
        let resumed = tour.tick(dt: 0.1)!
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertEqual(tour.sceneElapsed, 0.6, accuracy: 0.0001)
        XCTAssertEqual(resumed.speedKmh, 16.8, accuracy: 0.001)
    }

    func testExplicitPausePlayAndStopResetsToManual() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        tour.tick(dt: 0.4)
        tour.pause()
        XCTAssertEqual(tour.status, .paused)
        XCTAssertNil(tour.tick(dt: 0.5))
        XCTAssertEqual(tour.sceneElapsed, 0.4, accuracy: 0.0001)
        tour.resume()
        XCTAssertEqual(tour.status, .playing)
        XCTAssertNotNil(tour.tick(dt: 0.1))

        tour.stop()
        XCTAssertEqual(tour.status, .inactive)
        XCTAssertNil(tour.currentScene)
        XCTAssertNil(tour.currentState)
        XCTAssertNil(tour.tick(dt: 1.0))
        XCTAssertEqual(tour.sceneIndex, 0)
        XCTAssertEqual(tour.sceneElapsed, 0)
        XCTAssertEqual(tour.completedLoops, 0)

        tour.start()
        XCTAssertEqual(tour.status, .playing)
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertEqual(tour.currentState?.speedKmh ?? -1, 0, accuracy: 0.001)
    }

    func testTickWithoutPositiveDeltaDoesNotAdvance() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        let first = tour.tick(dt: 0)!
        XCTAssertEqual(tour.sceneElapsed, 0)
        XCTAssertEqual(first.speedKmh, 0, accuracy: 0.001)
        XCTAssertEqual(tour.tick(dt: -1)?.speedKmh ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(tour.sceneElapsed, 0)
        XCTAssertEqual(tour.tick(dt: .nan)?.speedKmh ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(tour.sceneElapsed, 0)
    }

    func testDockScenesAreSequencedAfterNavigation() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .navigation)
        XCTAssertEqual(tour.currentScene, .navigation)
        XCTAssertEqual(tour.currentState?.dockPage, .navigation)
        let expected: [PreviewTourScene] = [.settingsPage, .musicPage, .batteryPage, .phonePage, .nightMode, .returnCruise]
        for scene in expected {
            tour.tick(dt: 3.0)
            XCTAssertEqual(tour.currentScene, scene)
        }
        tour.tick(dt: 3.0)
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertEqual(tour.completedLoops, 1)
    }

    func testSettingsSceneEntersMovesRowAndFlipsValue() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .settingsPage)

        let start = tour.currentState!
        XCTAssertEqual(start.dockPage, .settings)
        XCTAssertEqual(start.settings.category, 0)
        XCTAssertEqual(start.settings.rowInCategory, 0)
        XCTAssertFalse(start.settings.editing)
        XCTAssertEqual(start.menuPopT, 0, accuracy: 0.0001)

        let popped = tour.tick(dt: 0.25)!
        XCTAssertEqual(popped.menuPopT, 1, accuracy: 0.0001)
        XCTAssertEqual(popped.settings.rowInCategory, 0)
        XCTAssertEqual(popped.settings.value(forRow: 1), 1)

        let moved = tour.tick(dt: 0.85)! // scene time 1.10
        XCTAssertEqual(tour.currentScene, .settingsPage)
        XCTAssertEqual(moved.settings.rowInCategory, 1)
        XCTAssertFalse(moved.settings.editing)
        XCTAssertEqual(moved.settings.value(forRow: 1), 1)
        let options = ThemeSimulatorBridge.renderOptions(for: moved)
        XCTAssertEqual(options.modal, ThemeSimulatorBridge.settingsModalProgram)
        XCTAssertEqual(options.dock, 2)
        XCTAssertEqual(options.setCat, 0)
        XCTAssertEqual(options.setRow, 1)
        XCTAssertEqual(options.setEdit, 0)
        XCTAssertNil(options.setVals?[1])

        let flipped = tour.tick(dt: 0.8)! // scene time 1.90
        XCTAssertTrue(flipped.settings.editing)
        XCTAssertEqual(flipped.settings.value(forRow: 1), 2)
        let flippedOptions = ThemeSimulatorBridge.renderOptions(for: flipped)
        XCTAssertEqual(flippedOptions.setEdit, 1)
        XCTAssertEqual(flippedOptions.setVals?[1], 2)

        let confirmed = tour.tick(dt: 0.7)! // scene time 2.60
        XCTAssertFalse(confirmed.settings.editing)
        XCTAssertEqual(confirmed.settings.value(forRow: 1), 2)
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: confirmed).setEdit, 0)
    }

    func testMusicBatteryPhoneDockScenes() {
        var music = PreviewTour(baseState: base)
        music.start(at: .musicPage)
        let musicStart = music.currentState!
        XCTAssertEqual(musicStart.dockPage, .music)
        XCTAssertEqual(musicStart.menuPopT, 0, accuracy: 0.0001)
        let musicOptions = ThemeSimulatorBridge.renderOptions(for: musicStart)
        XCTAssertEqual(musicOptions.modal, ThemeSimulatorBridge.musicModalProgram)
        XCTAssertEqual(musicOptions.dock, 1)
        let musicLater = music.tick(dt: 1.5)!
        XCTAssertEqual(musicLater.menuPopT, 1, accuracy: 0.0001)
        XCTAssertGreaterThan(musicLater.musicProgressSeconds, musicStart.musicProgressSeconds)
        XCTAssertTrue(musicLater.musicPlaying)
        let musicTelemetry = ThemeSimulatorBridge.telemetry(for: musicLater)
        XCTAssertEqual(musicTelemetry.musicProg, musicLater.musicProgressSeconds, accuracy: 0.0001)
        XCTAssertEqual(musicTelemetry.musicDur, ThemeSimulatorBridge.musicDurationSeconds)

        var battery = PreviewTour(baseState: base)
        battery.start(at: .batteryPage)
        let batteryStart = battery.currentState!
        XCTAssertEqual(batteryStart.dockPage, .battery)
        XCTAssertFalse(batteryStart.charging)
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: batteryStart).modal,
                       ThemeSimulatorBridge.batteryModalProgram)
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: batteryStart).dock, 3)
        let batteryLater = battery.tick(dt: 1.6)!
        XCTAssertTrue(batteryLater.charging)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: batteryLater).charging, 1)
        XCTAssertGreaterThan(batteryLater.batteryPercent, batteryStart.batteryPercent)

        var phone = PreviewTour(baseState: base)
        phone.start(at: .phonePage)
        let ringing = phone.currentState!
        XCTAssertEqual(ringing.dockPage, .phone)
        XCTAssertEqual(ringing.callState, 1)
        XCTAssertTrue(ringing.incomingCall)
        let phoneOptions = ThemeSimulatorBridge.renderOptions(for: ringing)
        XCTAssertNil(phoneOptions.modal)
        XCTAssertEqual(phoneOptions.dock, 4)
        let ringingTelemetry = ThemeSimulatorBridge.telemetry(for: ringing)
        XCTAssertEqual(ringingTelemetry.popupActive, 1)
        XCTAssertEqual(ringingTelemetry.popupSrc, 6)
        XCTAssertEqual(ringingTelemetry.callState, 1)
        XCTAssertFalse(ringingTelemetry.callContact.isEmpty)

        let inCall = phone.tick(dt: 1.7)!
        XCTAssertEqual(inCall.callState, 2)
        XCTAssertGreaterThan(inCall.callElapsedSeconds, 0)
        let inCallTelemetry = ThemeSimulatorBridge.telemetry(for: inCall)
        XCTAssertEqual(inCallTelemetry.callState, 2)
        XCTAssertEqual(inCallTelemetry.callElapsedS, inCall.callElapsedSeconds, accuracy: 0.0001)
        XCTAssertEqual(inCallTelemetry.popupActive, 1)
    }

    func testDockScenePauseOnInteractionFreezesAndResumeContinues() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .settingsPage)
        let before = tour.tick(dt: 1.1)!
        XCTAssertEqual(before.settings.rowInCategory, 1)
        XCTAssertEqual(tour.sceneElapsed, 1.1, accuracy: 0.0001)

        tour.pauseForInteraction()
        XCTAssertEqual(tour.status, .pausedByInteraction)
        XCTAssertNil(tour.tick(dt: 0.5))
        XCTAssertEqual(tour.sceneElapsed, 1.1, accuracy: 0.0001)
        XCTAssertEqual(tour.currentState, before)

        tour.resume()
        let resumed = tour.tick(dt: 0.8)!
        XCTAssertEqual(tour.status, .playing)
        XCTAssertEqual(tour.sceneElapsed, 1.9, accuracy: 0.0001)
        XCTAssertTrue(resumed.settings.editing)
        XCTAssertEqual(resumed.settings.value(forRow: 1), 2)
    }

    func testNightModeSceneFlipsExt281DayNightAndBack() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .nightMode)
        let first = tour.currentState!
        XCTAssertEqual(first.weatherFlag, 1, "scene starts in daytime")
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: first).weatherFlag, 1)
        XCTAssertEqual(first.gear, .d)
        let night = tour.tick(dt: 1.2)!
        XCTAssertEqual(night.weatherFlag, 0, "middle of scene flips EXT281 to night")
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: night).weatherFlag, 0)
        let back = tour.tick(dt: 1.2)!
        XCTAssertEqual(back.weatherFlag, 1, "scene returns to daytime before the next scene")
        XCTAssertEqual(tour.currentScene, .nightMode)
        tour.tick(dt: 1.0)
        XCTAssertEqual(tour.currentScene, .returnCruise)
    }
}
