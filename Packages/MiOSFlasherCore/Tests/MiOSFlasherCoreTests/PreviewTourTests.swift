import XCTest
@testable import MiOSFlasherCore


/// CI 诊断：把失败用例打成 GitHub Actions annotation，日志拿不到时也能定位。
final class CIFailureAnnotator: NSObject, XCTestObservation {
    static let shared = CIFailureAnnotator()
    private static var registered = false
    static func registerOnce() {
        guard !registered else { return }
        registered = true
        XCTestObservationCenter.shared.addTestObserver(shared)
    }
    func testCase(_ testCase: XCTestCase, didFailWithDescription description: String,
                  inFile filePath: String?, atLine lineNumber: Int) {
        let name = testCase.name.replacingOccurrences(of: "\n", with: " ")
        let desc = description.replacingOccurrences(of: "\n", with: " ")
        print("::error::FAIL \(name) line \(lineNumber): \(desc)")
    }
}

final class PreviewTourTests: XCTestCase {
    override func setUp() { super.setUp(); CIFailureAnnotator.registerOnce() }
    private let base = ThemeSimulatorState.cockpitDefault

    private func sample(_ scene: PreviewTourScene, elapsed: Double) -> ThemeSimulatorState {
        var tour = PreviewTour(baseState: base)
        let safe = min(max(0, elapsed), scene.duration - 0.000_002)
        tour.start(at: scene, elapsed: safe)
        return tour.currentState!
    }

    func testSceneOrderAndDurationsMatchScript() {
        // Demo sequence: every scene once, no standalone phone page.
        let scenes = PreviewTourScene.allCases.filter { $0 != .phonePage }
        XCTAssertEqual(scenes.map(\.title), [
            "开机动画", "驾驶舱巡航", "全屏加速", "换挡", "倒车", "充电",
            "来电响铃", "通话中", "音量 HUD", "转向/双闪", "灯光/自动大灯", "胎压监测", "胎压报警",
            "高温报警", "故障报警", "提醒通知", "导航投屏", "设置页",
            "音乐页", "电量页", "夜间模式", "回到驾驶舱"
        ])
        XCTAssertEqual(scenes.first, .boot)
        for scene in scenes {
            let expected: Double
            switch scene {
            case .boot: expected = 3.4
            case .reverse: expected = 4.0
            case .tireAlert, .overheatAlert, .faultAlert, .noticeAlert,
                 .navigation, .settingsPage, .musicPage, .batteryPage, .phonePage,
                 .returnCruise: expected = 2.5
            default: expected = 3.0
            }
            XCTAssertEqual(scene.duration, expected, accuracy: 0.0001, "\(scene)")
        }
    }

    func testCruiseSpeedRampIsMonotonicThrough42To88() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .cruise)
        XCTAssertEqual(tour.status, .playing)
        XCTAssertEqual(tour.currentScene, .cruise)
        var previous = 0.0
        var speeds: [Double] = [tour.currentState?.speedKmh ?? -1]
        for step in 1...29 {
            let state = tour.tick(dt: 0.1)!
            // build35：巡航前 0.9s 为 READY 点亮等待（P 档），之后挂 D
            XCTAssertEqual(state.gear, step <= 9 ? .p : .d)
            XCTAssertGreaterThanOrEqual(state.speedKmh, previous, "speed must not drop at step \(step)")
            previous = state.speedKmh
            speeds.append(state.speedKmh)
            XCTAssertEqual(tour.currentScene, .cruise)
        }
        XCTAssertEqual(speeds.first ?? -1, 0, accuracy: 0.0001)
        // build35：READY 点亮占前 0.9s，t=2.9 时车速 83.6（终点仍 88）
        XCTAssertGreaterThan(speeds.last ?? 0, 80)

        var midTour = PreviewTour(baseState: base)
        midTour.start(at: .cruise)
        let at42 = midTour.tick(dt: 1.5)!
        // build35：READY 点亮占前 0.9s，t=1.5 时车速曲线在 24（原 42 点后移）
        XCTAssertEqual(at42.speedKmh, 24, accuracy: 0.001)
        XCTAssertTrue(at42.effectiveReady)
        let near88 = midTour.tick(dt: 1.4)!
        XCTAssertGreaterThan(near88.speedKmh, 80)
        let ended = sample(.cruise, elapsed: PreviewTourScene.cruise.duration)
        XCTAssertEqual(ended.speedKmh, 88, accuracy: 0.01)
    }

    func testBoostSceneRaisesSpeedPowerAndHandsOffContinuously() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .boost)
        let start = tour.currentState!
        XCTAssertEqual(start.gear, .d)
        XCTAssertEqual(start.speedKmh, 88, accuracy: 0.001)
        let startTelemetry = ThemeSimulatorBridge.telemetry(for: start)
        XCTAssertEqual(startTelemetry.gearId, 3)
        XCTAssertEqual(startTelemetry.ready, 1)
        XCTAssertEqual(startTelemetry.nitroAct, 0)

        var previousPower = startTelemetry.powerW
        for _ in 0..<25 {
            let state = tour.tick(dt: 0.1)!
            XCTAssertEqual(state.gear, .d)
            XCTAssertGreaterThan(state.speedKmh, 60)
            let telemetry = ThemeSimulatorBridge.telemetry(for: state)
            XCTAssertGreaterThan(telemetry.speed, 60)
            XCTAssertGreaterThanOrEqual(telemetry.powerW, previousPower, "boost power must follow speed")
            previousPower = telemetry.powerW
        }
        let peak = tour.currentState!
        XCTAssertEqual(peak.speedKmh, 94, accuracy: 0.01)
        let peakTelemetry = ThemeSimulatorBridge.telemetry(for: peak)
        XCTAssertGreaterThan(peakTelemetry.powerW, 6500, "boost should reach the peak power zone")
        XCTAssertGreaterThan(peakTelemetry.peakPwrW, 6500)
        XCTAssertGreaterThan(peakTelemetry.powerW, startTelemetry.powerW + 300)

        // Boost end → gear scene start: speed continuous, gear scene starts at A (94 km/h).
        let shiftStart = sample(.shift, elapsed: 0)
        XCTAssertEqual(shiftStart.speedKmh, peak.speedKmh, accuracy: 0.01)
        XCTAssertEqual(shiftStart.gear, .a)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: shiftStart).gearId, 1)
    }

    func testGearSceneShowsAECFDSX1X2ProgressionThenDecelToD() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .shift)
        let a = tour.currentState!
        XCTAssertEqual(a.gear, .a)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: a).gearId, 1)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: a).ready, 1)
        // build35：A 为助力推行，有低速辅助功率（低于 E 档同速功率）
        XCTAssertGreaterThan(ThemeSimulatorBridge.telemetry(for: a).powerW, 0, "A assist has crawl power")

        let e = sample(.shift, elapsed: 0.3)
        XCTAssertEqual(e.gear, .e)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: e).gearId, 2)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: e).ready, 1)

        let c = sample(.shift, elapsed: 0.6)
        XCTAssertEqual(c.gear, .c)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: c).gearId, 3, "C maps to firmware GEAR_ID 3")

        let f = sample(.shift, elapsed: 0.9)
        XCTAssertEqual(f.gear, .f)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: f).gearId, 4, "F maps to firmware GEAR_ID 4")

        let d = sample(.shift, elapsed: 1.1)
        XCTAssertEqual(d.gear, .d)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: d).gearId, 3)

        let s = sample(.shift, elapsed: 1.4)
        XCTAssertEqual(s.gear, .s)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: s).gearId, 4)

        let x1 = sample(.shift, elapsed: 1.6)
        XCTAssertEqual(x1.gear, .x1)
        let x1Telemetry = ThemeSimulatorBridge.telemetry(for: x1)
        XCTAssertEqual(x1Telemetry.gearId, 5)
        XCTAssertEqual(x1Telemetry.nosPct, 100)
        XCTAssertEqual(x1Telemetry.nitroAct, 0, "X1 is nitro-ready, not firing")

        let x2 = sample(.shift, elapsed: 1.9)
        XCTAssertEqual(x2.gear, .x2)
        let x2Telemetry = ThemeSimulatorBridge.telemetry(for: x2)
        XCTAssertEqual(x2Telemetry.gearId, 6)
        XCTAssertEqual(x2Telemetry.nitroAct, 1, "X2 fires nitro_act")
        XCTAssertEqual(x2.speedKmh, 104, accuracy: 0.01)

        // Power semantics: E low, S high, X2 nitro above D at the same speed.
        let eState = sample(.shift, elapsed: 0.3)
        let dState = sample(.shift, elapsed: 1.1)
        let sState = sample(.shift, elapsed: 1.4)
        let ePower = ThemeSimulatorBridge.telemetry(for: eState).powerW
        let dPower = ThemeSimulatorBridge.telemetry(for: dState).powerW
        let sPower = ThemeSimulatorBridge.telemetry(for: sState).powerW
        XCTAssertLessThan(ePower, dPower)
        XCTAssertGreaterThan(sPower, dPower)

        // Deceleration tail: 104 → 0 over ~1s, gear back to D.
        let decelMid = sample(.shift, elapsed: 2.5)
        XCTAssertEqual(decelMid.gear, .d)
        XCTAssertGreaterThan(decelMid.speedKmh, 0)
        XCTAssertLessThan(decelMid.speedKmh, 104)
        let decelEarly = sample(.shift, elapsed: 2.05)
        let decelLate = sample(.shift, elapsed: 2.95)
        XCTAssertLessThan(decelLate.speedKmh, decelEarly.speedKmh)
        let end = sample(.shift, elapsed: PreviewTourScene.shift.duration)
        XCTAssertEqual(end.gear, .d)
        XCTAssertEqual(end.speedKmh, 0, accuracy: 0.01)
    }

    func testReverseSceneStationaryThenShiftThenCreepAndStop() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .reverse)
        let stationary = tour.currentState!
        XCTAssertEqual(stationary.gear, .d, "reverse scene opens stationary in D before shifting")
        XCTAssertEqual(stationary.speedKmh, 0, accuracy: 0.001)
        let telemetry0 = ThemeSimulatorBridge.telemetry(for: stationary)
        XCTAssertEqual(telemetry0.reverseState, 0)
        XCTAssertEqual(telemetry0.gearId, 3)

        let stillStationary = tour.tick(dt: 0.5)!
        XCTAssertEqual(stillStationary.gear, .d)
        XCTAssertEqual(stillStationary.speedKmh, 0, accuracy: 0.001)

        let shifted = tour.tick(dt: 0.2)! // t = 0.7
        XCTAssertEqual(shifted.gear, .r)
        XCTAssertEqual(shifted.speedKmh, 0, accuracy: 0.001)
        let shiftedTelemetry = ThemeSimulatorBridge.telemetry(for: shifted)
        XCTAssertEqual(shiftedTelemetry.reverseState, 1)
        XCTAssertEqual(shiftedTelemetry.gearId, 3)
        XCTAssertEqual(shiftedTelemetry.ready, 1)

        let creeping = tour.tick(dt: 0.5)! // t = 1.2
        XCTAssertEqual(creeping.gear, .r)
        XCTAssertGreaterThan(creeping.speedKmh, 0)
        XCTAssertLessThanOrEqual(creeping.speedKmh, 5)

        let holding = tour.tick(dt: 1.0)! // t = 2.2
        XCTAssertEqual(holding.gear, .r)
        XCTAssertEqual(holding.speedKmh, 5, accuracy: 0.001)
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: holding).reverseState, 1)

        let end = sample(.reverse, elapsed: PreviewTourScene.reverse.duration)
        XCTAssertEqual(end.gear, .d, "reverse scene brakes and returns to D stationary")
        XCTAssertEqual(end.speedKmh, 0, accuracy: 0.01)
        let endTelemetry = ThemeSimulatorBridge.telemetry(for: end)
        XCTAssertEqual(endTelemetry.reverseState, 0)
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
        XCTAssertEqual(ringing.speedKmh, 0, accuracy: 0.001, "call scene starts from standstill")
        XCTAssertFalse(ringing.charging)
        let ringingTelemetry = ThemeSimulatorBridge.telemetry(for: ringing)
        XCTAssertEqual(ringingTelemetry.callState, 1)
        XCTAssertEqual(ringingTelemetry.callElapsedS, 0)
        XCTAssertEqual(ringingTelemetry.popupActive, 1)

        let accelerated = tour.tick(dt: 1.5)!
        XCTAssertEqual(accelerated.callState, 1)
        XCTAssertEqual(accelerated.speedKmh, 42, accuracy: 0.001)
        XCTAssertFalse(accelerated.charging)
        XCTAssertEqual(tour.currentScene, .incomingCall)

        tour.tick(dt: 1.6) // wraps into in-call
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

        let after = tour.tick(dt: 2.0)!
        XCTAssertEqual(tour.currentScene, .volumeHUD)
        XCTAssertEqual(after.callState, 0)
        XCTAssertFalse(after.incomingCall)
        XCTAssertEqual(after.callElapsedSeconds, 0)
    }

    func testVolumeSceneStepsWithTriggerEdgesAndStartsAt40() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .volumeHUD)
        let start = tour.currentState!
        XCTAssertEqual(start.volumePercent, 40, accuracy: 0.001, "volume scene always starts at 40")
        XCTAssertEqual(start.volumeDirection, 1)
        let startTrigger = start.volumeTrigger
        XCTAssertEqual(startTrigger, base.volumeTrigger + 1)

        // 0.3s step: 40 → 50, trigger edge.
        let step1 = tour.tick(dt: 0.35)!
        XCTAssertEqual(step1.volumePercent, 50, accuracy: 0.001)
        XCTAssertEqual(step1.volumeDirection, 1)
        XCTAssertEqual(step1.volumeTrigger, startTrigger + 1)

        // 0.9s step: 50 → 60, trigger edge.
        let step2 = tour.tick(dt: 0.55)!

        XCTAssertEqual(step2.volumePercent, 60, accuracy: 0.001)
        XCTAssertEqual(step2.volumeDirection, 1)
        XCTAssertEqual(step2.volumeTrigger, step1.volumeTrigger + 1)

        // 1.5s step: 60 → 70, trigger edge.
        let step3 = tour.tick(dt: 0.6)!
        XCTAssertEqual(step3.volumePercent, 70, accuracy: 0.001)
        XCTAssertEqual(step3.volumeDirection, 1)
        XCTAssertEqual(step3.volumeTrigger, step2.volumeTrigger + 1)
        XCTAssertEqual(step3.volumeTrigger, startTrigger + 3, "three +10 steps each have a trigger edge")

        // 2.1s step: 70 → 60, direction down, trigger edge.
        let step4 = tour.tick(dt: 0.6)!
        XCTAssertEqual(step4.volumePercent, 60, accuracy: 0.001)
        XCTAssertEqual(step4.volumeDirection, 0)
        XCTAssertEqual(step4.volumeTrigger, step3.volumeTrigger + 1)
        XCTAssertEqual(tour.currentScene, .volumeHUD)

        // Base 100 still starts at 40 and steps up/down within range.
        var highBase = base
        highBase.volumePercent = 100
        var highTour = PreviewTour(baseState: highBase)
        highTour.start(at: .volumeHUD)
        XCTAssertEqual(highTour.currentState!.volumePercent, 40, accuracy: 0.001)
        highTour.tick(dt: 1.6)
        XCTAssertEqual(highTour.currentState!.volumePercent, 70, accuracy: 0.001)

        // Second loop entry increments the trigger again so the theme re-shows the HUD.
        var secondLoop = PreviewTour(baseState: base)
        secondLoop.start(at: .volumeHUD)
        let firstTrigger = secondLoop.currentState!.volumeTrigger
        secondLoop.tick(dt: secondLoop.steps.reduce(0) { $0 + $1.duration })
        XCTAssertEqual(secondLoop.currentScene, .volumeHUD)
        XCTAssertGreaterThan(secondLoop.currentState!.volumeTrigger, firstTrigger + 3)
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

    func testReturnCruiseDeceleratesThenWrapsToBoot() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .returnCruise)
        let start = tour.currentState!
        XCTAssertEqual(start.gear, .d)
        XCTAssertEqual(start.speedKmh, 42, accuracy: 0.001)

        let cruiseHold = tour.tick(dt: 1.0)!
        XCTAssertEqual(cruiseHold.speedKmh, 42, accuracy: 0.001)
        let slowing = tour.tick(dt: 1.0)! // scene time 2.0，减速到 21
        XCTAssertEqual(tour.currentScene, .returnCruise)
        XCTAssertEqual(slowing.speedKmh, 21, accuracy: 0.001)
        XCTAssertEqual(slowing.gear, .d)
        XCTAssertTrue(slowing.regenActive, "回驾驶舱减速段应动能回收")
        XCTAssertLessThan(ThemeSimulatorBridge.telemetry(for: slowing).powerW, -100)
        XCTAssertFalse(start.regenActive, "巡航段不回收")

        let wrapped = tour.tick(dt: 0.6)!
        XCTAssertEqual(tour.currentScene, .boot)
        XCTAssertEqual(tour.completedLoops, 1)
        XCTAssertEqual(tour.sceneIndex, 0)
        XCTAssertEqual(tour.sceneElapsed, 0.1, accuracy: 0.0001)
        XCTAssertEqual(wrapped.gear, .p)
        XCTAssertEqual(wrapped.speedKmh, 0, accuracy: 0.001)
    }

    func testBootSceneStartsStationaryAndIncrementsBootToken() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        XCTAssertEqual(tour.currentScene, .boot, "tour starts with 开机动画 as scene 0")
        let boot = tour.currentState!
        XCTAssertEqual(boot.gear, .p)
        XCTAssertEqual(boot.speedKmh, 0)
        XCTAssertEqual(boot.powerState, .on)
        XCTAssertEqual(boot.bootRequest, base.bootRequest + 1)

        let handoff = tour.tick(dt: 3.4)! // 开机幕 3.4s
        XCTAssertEqual(tour.currentScene, .cruise)
        // build35：开机交接后先停在 P 档等 READY 点亮（巡航前 0.9s）
        XCTAssertEqual(handoff.gear, .p)
        XCTAssertFalse(handoff.effectiveReady)
        XCTAssertEqual(handoff.speedKmh, 0, accuracy: 0.001)
        XCTAssertEqual(handoff.bootRequest, base.bootRequest + 1, "boot token stays stable through the loop")
        let readyLit = tour.tick(dt: 1.0)!
        XCTAssertEqual(readyLit.gear, .d)
        XCTAssertTrue(readyLit.effectiveReady)
    }

    func testLoopWrapWalksAllScenesInOrderAndWraps() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        var visited: [PreviewTourScene] = [tour.currentScene!]
        for _ in 0..<(tour.steps.count - 1) {
            let scene = tour.currentScene!
            tour.tick(dt: scene.duration)
            visited.append(tour.currentScene!)
        }
        XCTAssertEqual(visited, PreviewTourScene.allCases.filter { $0 != .phonePage },
                       "demo walks every scene once; the duplicate phone page is gone")
        XCTAssertEqual(tour.completedLoops, 0)

        let lastScene = tour.currentScene!
        let bootTokenBefore = tour.currentState!.bootRequest
        tour.tick(dt: lastScene.duration)
        XCTAssertEqual(tour.currentScene, .boot)
        XCTAssertEqual(tour.completedLoops, 1)
        XCTAssertEqual(tour.sceneElapsed, 0, accuracy: 0.0001)
        XCTAssertEqual(tour.currentState!.bootRequest, bootTokenBefore + 1)
    }

    func testLargeTickWrapsMultipleScenes() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        // boot 3.4 + cruise/boost/shift 9 + reverse 4 + charging..tireMonitor 8×3
        // + 四报警 4×2.5 + navigation 2.5 = settingsPage starts at 49.9.
        let state = tour.tick(dt: 50.4)!
        XCTAssertEqual(tour.currentScene, .settingsPage)
        XCTAssertEqual(tour.completedLoops, 0)
        XCTAssertEqual(tour.sceneElapsed, 0.5, accuracy: 0.0001)
        XCTAssertEqual(state.dockPage, .settings)
        XCTAssertEqual(state.speedKmh, 42, accuracy: 0.001)
        XCTAssertEqual(state.musicProgressSeconds, base.musicProgressSeconds, accuracy: 0.001)
    }

    func testPauseOnInteractionFreezesAndResumeContinuesCurrentScene() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .cruise)
        // build35：READY 点亮在 0.9s，t=1.4 时车速曲线在 20
        let before = tour.tick(dt: 1.4)!
        XCTAssertEqual(tour.sceneElapsed, 1.4, accuracy: 0.0001)
        XCTAssertEqual(before.speedKmh, 20, accuracy: 0.001)

        tour.pauseForInteraction()
        XCTAssertEqual(tour.status, .pausedByInteraction)
        XCTAssertTrue(tour.status.isPaused)
        XCTAssertFalse(tour.status.isPlaying)
        XCTAssertNil(tour.tick(dt: 1.0), "paused-by-interaction tour must not advance")
        XCTAssertEqual(tour.sceneIndex, PreviewTourScene.cruise.rawValue)
        XCTAssertEqual(tour.sceneElapsed, 1.4, accuracy: 0.0001)
        XCTAssertEqual(tour.currentState, before)
        tour.pauseForInteraction()
        XCTAssertEqual(tour.status, .pausedByInteraction)

        tour.resume()
        XCTAssertEqual(tour.status, .playing)
        let resumed = tour.tick(dt: 0.1)!
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertEqual(tour.sceneElapsed, 1.5, accuracy: 0.0001)
        XCTAssertEqual(resumed.speedKmh, 24, accuracy: 0.001)
    }

    func testExplicitPausePlayAndStopResetsToManual() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .cruise)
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
        XCTAssertEqual(tour.currentScene, .boot)
        XCTAssertEqual(tour.currentState?.speedKmh ?? -1, 0, accuracy: 0.001)
    }

    func testTickWithoutPositiveDeltaDoesNotAdvance() {
        var tour = PreviewTour(baseState: base)
        tour.start(at: .cruise)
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
        let expected: [PreviewTourScene] = [.settingsPage, .musicPage, .batteryPage, .nightMode, .returnCruise]
        for scene in expected {
            tour.tick(dt: 3.0)
            XCTAssertEqual(tour.currentScene, scene)
        }
        tour.tick(dt: 3.0)
        XCTAssertEqual(tour.currentScene, .boot)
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

        let confirmed = tour.tick(dt: 0.5)! // scene time 2.40（设置幕 2.5s）
        XCTAssertFalse(confirmed.settings.editing)
        XCTAssertEqual(confirmed.settings.value(forRow: 1), 2)
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: confirmed).setEdit, 0)
    }

    func testMusicBatteryAndCallDockScenes() {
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
        XCTAssertEqual(batteryStart.speedKmh, 42, accuracy: 0.001)
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: batteryStart).modal,
                       ThemeSimulatorBridge.batteryModalProgram)
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: batteryStart).dock, 3)
        let batteryLater = battery.tick(dt: 1.6)!
        XCTAssertFalse(batteryLater.charging, "battery page only shows battery info, never charging while moving")
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: batteryLater).charging, 0)
        XCTAssertGreaterThan(batteryLater.batteryPercent, batteryStart.batteryPercent)

        // Call coverage now lives in the ringing + in-call scenes; there
        // is no standalone phone page in the demo sequence.
        var ringingTour = PreviewTour(baseState: base)
        ringingTour.start(at: .incomingCall)
        let ringing = ringingTour.currentState!
        XCTAssertEqual(ringing.callState, 1)
        XCTAssertTrue(ringing.incomingCall)
        let ringingTelemetry = ThemeSimulatorBridge.telemetry(for: ringing)
        XCTAssertEqual(ringingTelemetry.popupActive, 1)
        XCTAssertEqual(ringingTelemetry.popupSrc, 6)
        XCTAssertEqual(ringingTelemetry.callState, 1)
        XCTAssertFalse(ringingTelemetry.callContact.isEmpty)

        var inCallTour = PreviewTour(baseState: base)
        inCallTour.start(at: .inCall)
        let inCall = inCallTour.tick(dt: 1.7)!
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

    // MARK: Continuity & invariants

    func testAdjacentSceneBoundariesKeepSpeedContinuous() {
        let scenes = PreviewTourScene.allCases
        for (index, scene) in scenes.enumerated() {
            let next = scenes[(index + 1) % scenes.count]
            let endState = sample(scene, elapsed: scene.duration)
            let startState = sample(next, elapsed: 0)
            XCTAssertLessThanOrEqual(abs(endState.speedKmh - startState.speedKmh), 0.5,
                                     "\(scene) → \(next) speed jump: \(endState.speedKmh) → \(startState.speedKmh)")
            // Gear changes while moving are only allowed inside the gear showcase scene
            // (boost D → gear A at 94 km/h) and inside `shift` itself.
            if scene != .boost && endState.speedKmh > 1 {
                XCTAssertEqual(endState.gear, startState.gear,
                               "\(scene) → \(next) instant gear jump while moving")
            }
        }
        // Stationary frame exists before reverse and before charging.
        let shiftEnd = sample(.shift, elapsed: PreviewTourScene.shift.duration)
        let reverseStart = sample(.reverse, elapsed: 0)
        XCTAssertEqual(shiftEnd.speedKmh, 0, accuracy: 0.01)
        XCTAssertEqual(reverseStart.speedKmh, 0, accuracy: 0.01)
        XCTAssertEqual(reverseStart.gear, .d)
        let reverseEnd = sample(.reverse, elapsed: PreviewTourScene.reverse.duration)
        let chargingStart = sample(.charging, elapsed: 0)
        XCTAssertEqual(reverseEnd.speedKmh, 0, accuracy: 0.01)
        XCTAssertEqual(chargingStart.speedKmh, 0, accuracy: 0.01)
        XCTAssertEqual(chargingStart.gear, .p)
        XCTAssertTrue(chargingStart.charging)
    }

    func testFullLoopChargingIsFalseWheneverSpeedIsPositive() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        var stationaryBeforeReverseSeen = false
        var volumeTriggerIncrements = 0
        var lastVolumeTrigger = tour.currentState!.volumeTrigger
        var sawVolumeScene = false
        let step = 0.05
        var steps = 0
        while tour.completedLoops == 0, steps < 2000 {
            steps += 1
            let state = tour.tick(dt: step)!
            if state.speedKmh > 0.01 {
                XCTAssertFalse(state.charging,
                               "charging must be false whenever speed > 0 (\(tour.currentScene?.title ?? "?"))")
                let telemetry = ThemeSimulatorBridge.telemetry(for: state)
                if telemetry.charging >= 0.5 {
                    XCTFail("telemetry charging while moving at scene \(String(describing: tour.currentScene))")
                }
            }
            if tour.currentScene == .reverse, state.speedKmh < 0.01, state.gear == .d {
                stationaryBeforeReverseSeen = true
            }
            if tour.currentScene == .volumeHUD {
                if !sawVolumeScene {
                    sawVolumeScene = true
                    lastVolumeTrigger = state.volumeTrigger
                }
                if state.volumeTrigger > lastVolumeTrigger {
                    volumeTriggerIncrements += 1
                    lastVolumeTrigger = state.volumeTrigger
                }
            }
        }
        XCTAssertEqual(tour.completedLoops, 1)
        XCTAssertTrue(stationaryBeforeReverseSeen, "reverse scene must have a stationary D frame")
        XCTAssertGreaterThanOrEqual(volumeTriggerIncrements, 3, "volume scene must pulse at least 3 times")
    }
    func testDemoStepsHaveNoPhonePageAndNoDuplicateDockPages() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockEntries = [
            ThemeSimulatorDockEntry(id: "home", kind: .home, title: "仪表", program: nil, slot: 2),
            ThemeSimulatorDockEntry(id: "program:6", kind: .messages, title: "消息", program: 6, slot: 0),
            ThemeSimulatorDockEntry(id: "program:7", kind: .navigation, title: "导航", program: 7, slot: 1),
            ThemeSimulatorDockEntry(id: "program:4", kind: .music, title: "音乐", program: 4, slot: 2),
            ThemeSimulatorDockEntry(id: "program:9", kind: .settings, title: "设置", program: 9, slot: 3),
            ThemeSimulatorDockEntry(id: "program:3", kind: .battery, title: "电量", program: 3, slot: 4),
        ]
        state.hasCallPopupPage = true
        let steps = PreviewTour.buildSteps(baseState: state)
        XCTAssertFalse(steps.contains { $0.scene == .phonePage }, "standalone phone page must be gone (call scenes cover it)")
        XCTAssertEqual(steps.filter { $0.scene == .incomingCall }.count, 1)
        XCTAssertEqual(steps.filter { $0.scene == .inCall }.count, 1)
        let dockPrograms = steps.compactMap { $0.dockEntry?.program }
        XCTAssertEqual(Set(dockPrograms).count, dockPrograms.count, "each dock page appears exactly once")
        XCTAssertEqual(Set(dockPrograms), [6, 7, 4, 9, 3])
        let fixedScenes = steps.compactMap { step -> PreviewTourScene? in
            if case .fixed(let scene) = step.kind { return scene }
            return nil
        }
        XCTAssertEqual(Set(fixedScenes).count, fixedScenes.count, "no duplicate fixed scenes")
        XCTAssertEqual(steps.first?.scene, .boot)
        XCTAssertEqual(steps.last?.scene, .returnCruise)
        let total = steps.reduce(0) { $0 + $1.duration }
        XCTAssertGreaterThan(total, 30)
        XCTAssertLessThan(total, 75, "demo total duration stays reasonable")
    }

    func testLegacyStepsExcludePhonePage() {
        let steps = PreviewTour.buildSteps(baseState: .cockpitDefault)
        XCTAssertFalse(steps.contains { $0.scene == .phonePage })
    }

    func testShiftProgressionIncludesCF() {
        var tour = PreviewTour(baseState: .cockpitDefault)
        tour.start(at: .shift)
        var gears: [ThemeSimulatorGear] = []
        for _ in 0..<30 {
            if let state = tour.tick(dt: 0.1) { gears.append(state.gear) }
        }
        XCTAssertTrue(gears.contains(.c), "shift progression includes C")
        XCTAssertTrue(gears.contains(.f), "shift progression includes F")
        XCTAssertEqual(gears.last, .d, "shift ends decelerating in D")
    }

    func testNoLegacyTourWordingInSources() throws {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let roots = [
            sourceRoot.appendingPathComponent("App"),
            sourceRoot.appendingPathComponent("Packages/MiOSFlasherCore/Sources"),
        ]
        var offenders: [String] = []
        for root in roots {
            let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                if text.contains("巡览") || text.contains("巡演") {
                    offenders.append(url.lastPathComponent)
                }
            }
        }
        XCTAssertTrue(offenders.isEmpty, "legacy tour wording remains in: \(offenders)")
    }


    /// build35：演示视频开机后 READY 点亮——开机幕 READY 熄灭，
    /// 巡航幕前段 P 档 READY 熄灭，随后 READY 点亮挂 D 起步，终点车速 88。
    func testBootThenReadyLightsBeforeCruise() {
        var tour = PreviewTour(baseState: base)
        tour.start()
        // 开机幕中段：READY 熄灭、P 档
        var state = tour.tick(dt: 1.5)!
        XCTAssertEqual(tour.currentScene, .boot)
        XCTAssertFalse(state.effectiveReady)
        XCTAssertEqual(state.gear, .p)
        // 巡航幕前段：仍 P 档 READY 熄灭、车速 0
        state = tour.tick(dt: 2.0)! // 开机幕 3.4s，巡航幕 t=0.1
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertFalse(state.effectiveReady)
        XCTAssertEqual(state.gear, .p)
        XCTAssertEqual(state.speedKmh, 0, accuracy: 0.001)
        // READY 点亮后挂 D 起步
        state = tour.tick(dt: 1.0)!
        XCTAssertTrue(state.effectiveReady)
        XCTAssertEqual(state.gear, .d)
        XCTAssertGreaterThan(state.speedKmh, 0)
        // 巡航末段车速接近 88，与全屏幕连续
        state = tour.tick(dt: 1.8)!
        XCTAssertEqual(tour.currentScene, .cruise)
        XCTAssertGreaterThan(state.speedKmh, 80)
        state = tour.tick(dt: 0.2)!
        XCTAssertEqual(tour.currentScene, .boost)
        XCTAssertGreaterThanOrEqual(state.speedKmh, 88)
    }
}

extension PreviewTourTests {
    func testHeadlightSceneCyclesLowHighAuto() {
        XCTAssertEqual(sample(.headlight, elapsed: 0.5).lightMode, .lowBeam)
        XCTAssertEqual(sample(.headlight, elapsed: 1.5).lightMode, .highBeam)
        XCTAssertEqual(sample(.headlight, elapsed: 2.5).lightMode, .auto)
    }
    func testTireMonitorSceneShowsDataThenNoData() {
        XCTAssertTrue(sample(.tireMonitor, elapsed: 0.5).tpmsHasData)
        XCTAssertFalse(sample(.tireMonitor, elapsed: 2.0).tpmsHasData)
        XCTAssertTrue(sample(.tireAlert, elapsed: 0.5).tpmsHasData)
    }
    func testNightModeEnablesAutoHeadlight() {
        XCTAssertEqual(sample(.nightMode, elapsed: 1.5).lightMode, .auto)
        XCTAssertEqual(sample(.nightMode, elapsed: 0.5).lightMode, .off)
    }

    func testCustomPresetBaseCarriesIntoTourAndRegen() {
        // build64：自定义预设演示视频的基底与回收强度。
        // 自定义预设作演示基底：电量/天气日夜保留，回收预设强度带入减速段。
        let preset = SimulatorPresetStore.builtInPresets.first { $0.name == "动能回收" }!
        let baseState = preset.applied(to: .cockpitDefault)
        XCTAssertTrue(baseState.regenActive)
        var tour = PreviewTour(baseState: baseState)
        tour.start(at: .cruise, elapsed: 2.0)
        let cruise = tour.currentState!
        XCTAssertEqual(cruise.batteryPercent, 72, accuracy: 0.001)
        XCTAssertFalse(cruise.regenActive, "巡航段不回收")
        tour.start(at: .returnCruise, elapsed: 2.0)
        let slowing = tour.currentState!
        XCTAssertTrue(slowing.regenActive)
        XCTAssertEqual(slowing.regenLevel, 0.8, accuracy: 0.001, "预设回收强度 80% 带入演示")
        XCTAssertLessThan(ThemeSimulatorBridge.telemetry(for: slowing).powerW, -100)
    }
}
