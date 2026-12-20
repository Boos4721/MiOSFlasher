import XCTest
@testable import MiOSFlasherCore

final class TourVideoExportTests: XCTestCase {
    func testFrameCountAndDurationMath() {
        // 16 scenes (incl. N1 night mode) × 3 s = 48 s; 30 fps => 1440 frames.
        let plan = TourVideoPlan()
        XCTAssertEqual(plan.sceneCount, PreviewTourScene.allCases.count)
        XCTAssertEqual(plan.sceneCount, 17)
        XCTAssertEqual(plan.sceneDurations.first ?? 0, 3.0, accuracy: 0.0001)
        XCTAssertEqual(plan.sceneDurations[PreviewTourScene.reverse.rawValue], 4.0, accuracy: 0.0001)
        XCTAssertEqual(plan.sceneDuration, 52.0 / 17.0, accuracy: 0.0001)
        XCTAssertEqual(plan.frameCount, 1560)
        XCTAssertEqual(plan.duration, 52.0, accuracy: 0.0001)
        XCTAssertEqual(plan.fps, 30)
        XCTAssertEqual(plan.frameInterval, 1.0 / 30.0, accuracy: 0.000001)
        XCTAssertEqual(plan.duration, Double(plan.frameCount) / Double(plan.fps), accuracy: 0.000001)

        // Odd durations round to nearest frame and stay consistent.
        let short = TourVideoPlan(sceneCount: 4, sceneDuration: 2.55, fps: 30)
        XCTAssertEqual(short.frameCount, 306, "4 × 2.55 × 30 = 306")
        XCTAssertEqual(short.duration, 306.0 / 30.0, accuracy: 0.000001)
        let odd = TourVideoPlan(sceneCount: 1, sceneDuration: 1.0, fps: 24)
        XCTAssertEqual(odd.frameCount, 24)
        XCTAssertEqual(odd.duration, 1.0, accuracy: 0.000001)
    }

    func testSceneIndexAtFrameBoundaries() {
        let plan = TourVideoPlan(sceneCount: 15, sceneDuration: 3.0, fps: 30)
        XCTAssertEqual(plan.sceneIndex(forFrame: 0), 0)
        XCTAssertEqual(plan.sceneIndex(forFrame: 89), 0, "frame 89 at 2.9667s still scene 0")
        XCTAssertEqual(plan.sceneIndex(forFrame: 90), 1, "frame 90 at 3.0s starts scene 1")
        XCTAssertEqual(plan.sceneIndex(forFrame: 1349), 14)
        XCTAssertEqual(plan.sceneIndex(forFrame: 99999), 14, "clamps past the end")
        XCTAssertEqual(plan.sceneIndex(forFrame: -5), 0)
        XCTAssertEqual(plan.time(forFrame: 90), 3.0, accuracy: 0.000001)
    }

    func testCaptionsFollowSceneTitleAndToggle() {
        let plan = TourVideoPlan(includeCaptions: true)
        XCTAssertEqual(plan.caption(forFrame: 0), "开机动画")
        XCTAssertEqual(plan.caption(forFrame: 90), "驾驶舱巡航")
        XCTAssertEqual(plan.caption(forFrame: 180), "全屏加速")
        XCTAssertEqual(plan.caption(forFrame: 270), "换挡")
        XCTAssertEqual(plan.caption(forFrame: 360), "倒车")
        XCTAssertEqual(plan.caption(forFrame: 479), "倒车")
        XCTAssertEqual(plan.caption(forFrame: 480), "充电")
        XCTAssertEqual(plan.caption(forFrame: 1380), "夜间模式")
        XCTAssertEqual(plan.caption(forFrame: 1559), "回到驾驶舱")
        XCTAssertEqual(plan.sceneIndex(forFrame: 360), PreviewTourScene.reverse.rawValue)
        XCTAssertEqual(plan.sceneIndex(forFrame: 480), PreviewTourScene.charging.rawValue)
        let withCaptions = TourVideoPlan(sceneCount: 16, sceneDuration: 3.0, fps: 30, includeCaptions: true)
        XCTAssertEqual(withCaptions.caption(forFrame: 0), "开机动画")
        XCTAssertEqual(withCaptions.caption(forFrame: 90), "驾驶舱巡航")
        XCTAssertEqual(withCaptions.caption(forFrame: 270), "换挡")
        XCTAssertEqual(withCaptions.caption(forFrame: 360), "倒车")
        let noCaptions = TourVideoPlan(includeCaptions: false)
        XCTAssertNil(noCaptions.caption(forFrame: 0))
        XCTAssertNil(noCaptions.caption(forFrame: 90))
    }

    func testProgressFractionAndClamping() {
        let plan = TourVideoPlan(sceneCount: 2, sceneDuration: 1.0, fps: 10)
        XCTAssertEqual(plan.frameCount, 20)
        XCTAssertEqual(plan.progress(forFrame: 0), 0)
        XCTAssertEqual(plan.progress(forFrame: 10), 0.5, accuracy: 0.0001)
        XCTAssertEqual(plan.progress(forFrame: 20), 1, accuracy: 0.0001)
        XCTAssertEqual(plan.progress(forFrame: -3), 0)
        XCTAssertEqual(plan.progress(forFrame: 100), 1)
        XCTAssertEqual(plan.estimatedOutputFrames(after: 5), 15)
        XCTAssertEqual(plan.estimatedOutputFrames(after: 30), 0)
    }

    func testExportProgressStateMachineCancelAndFinish() {
        let plan = TourVideoPlan(sceneCount: 2, sceneDuration: 1.0, fps: 10)
        var progress = TourExportProgress(plan: plan)
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertEqual(progress.currentSceneTitle, "开机动画")
        for _ in 0..<10 { progress.advanceFrame() }
        XCTAssertEqual(progress.completedFrames, 10)
        XCTAssertEqual(progress.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(progress.currentSceneTitle, "驾驶舱巡航")
        XCTAssertFalse(progress.isFinished)

        // Cancel freezes further progress.
        progress.cancel()
        progress.advanceFrame()
        XCTAssertEqual(progress.completedFrames, 10)
        XCTAssertTrue(progress.isCancelled)
        XCTAssertFalse(progress.isFinished)

        var finish = TourExportProgress(plan: plan)
        for _ in 0..<25 { finish.advanceFrame() }
        XCTAssertEqual(finish.completedFrames, 20)
        XCTAssertTrue(finish.isFinished)
        XCTAssertEqual(finish.fraction, 1, accuracy: 0.0001)
        finish.advanceFrame()
        XCTAssertEqual(finish.completedFrames, 20, "stays finished")
    }

    func testConstantsMatchCaptureCanvas() {
        XCTAssertEqual(TourVideoPlan.width, 854)
        XCTAssertEqual(TourVideoPlan.height, 480)
        XCTAssertEqual(TourVideoPlan.fps, 30)
    }
}
