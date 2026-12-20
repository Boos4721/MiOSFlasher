import XCTest
@testable import MiOSFlasherCore

final class PreviewTourTests: XCTestCase {
    private let base = ThemeSimulatorState.cockpitDefault

    func testSceneOrderAndDurationsMatchScript() {
        let scenes = PreviewTourScene.allCases
        XCTAssertEqual(scenes.map(\.title), [
            "驾驶舱巡航", "全屏加速", "换挡", "倒车", "充电",
            "来电响铃", "通话中", "音量 HUD", "转向/双闪", "导航投屏", "回到驾驶舱"
        ])
        XCTAssertEqual(scenes.map(\.rawValue), Array(0..<11))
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
        secondLoop.tick(dt: 33.0)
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
        for _ in 0..<10 {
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
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertEqual(tour.completedLoops, 1)
        XCTAssertEqual(tour.sceneElapsed, 0.5, accuracy: 0.0001)
        XCTAssertEqual(state.speedKmh, 14, accuracy: 0.001)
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
}
