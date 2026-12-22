import XCTest
import AVFoundation
import CoreVideo
@testable import MiOSFlasherCore

final class TourVideoExportTests: XCTestCase {
    func testFrameCountAndDurationMath() {
        // 23 scenes: boot 3.4 + reverse 4 + 9×2.5 + 12×3 = 65.4 s.
        // Default is 60 fps => 65.4 × 60 = 3924 frames.
        let plan = TourVideoPlan()
        XCTAssertEqual(plan.sceneCount, PreviewTourScene.allCases.count)
        XCTAssertEqual(plan.sceneCount, 23)
        XCTAssertEqual(plan.sceneDurations.first ?? 0, 3.4, accuracy: 0.0001)
        XCTAssertEqual(plan.sceneDurations[PreviewTourScene.reverse.rawValue], 4.0, accuracy: 0.0001)
        XCTAssertEqual(plan.sceneDuration, 65.4 / 23.0, accuracy: 0.0001)
        XCTAssertEqual(plan.fps, 60, "默认导出 60 fps")
        XCTAssertEqual(plan.frameCount, 3924)
        XCTAssertEqual(plan.duration, 65.4, accuracy: 0.0001)
        XCTAssertEqual(plan.frameInterval, 1.0 / 60.0, accuracy: 0.000001)
        XCTAssertEqual(plan.duration, Double(plan.frameCount) / Double(plan.fps), accuracy: 0.000001)

        // 30 fps option: same 65.4 s => 1962 frames.
        let plan30 = TourVideoPlan(fps: 30)
        XCTAssertEqual(plan30.fps, 30)
        XCTAssertEqual(plan30.frameCount, 1962)
        XCTAssertEqual(plan30.duration, 65.4, accuracy: 0.0001)
        XCTAssertEqual(plan30.frameInterval, 1.0 / 30.0, accuracy: 0.000001)
        XCTAssertEqual(plan30.time(forFrame: 30), 1.0, accuracy: 0.000001)
        XCTAssertEqual(plan.time(forFrame: 60), 1.0, accuracy: 0.000001,
                       "60 fps 的 dt=1/60：第 60 帧恰好 1 秒")

        // Odd durations round to nearest frame and stay consistent.
        let short = TourVideoPlan(sceneCount: 4, sceneDuration: 2.55, fps: 30)
        XCTAssertEqual(short.frameCount, 306, "4 × 2.55 × 30 = 306")
        XCTAssertEqual(short.duration, 306.0 / 30.0, accuracy: 0.000001)
        let odd = TourVideoPlan(sceneCount: 1, sceneDuration: 1.0, fps: 24)
        XCTAssertEqual(odd.frameCount, 24)
        XCTAssertEqual(odd.duration, 1.0, accuracy: 0.000001)

        // frameCount == round(duration × fps) for both selectable fps values.
        for fps in TourVideoFPS.allCases {
            for duration in [1.0, 4.0, 10.0, 24.0, 52.0] {
                let p = TourVideoPlan(sceneCount: 1, sceneDuration: duration, fps: fps.rawValue)
                XCTAssertEqual(p.frameCount, Int((duration * Double(fps.rawValue)).rounded()),
                               "\(duration)s @ \(fps.rawValue)fps")
                XCTAssertEqual(p.frameCount, Int(p.duration * Double(fps.rawValue)))
            }
        }
    }

    func testFPSOptionsDefaultsAndPersistence() {
        XCTAssertEqual(TourVideoFPS.allCases, [.fps30, .fps60])
        XCTAssertEqual(TourVideoFPS.fps60.rawValue, 60)
        XCTAssertEqual(TourVideoFPS.defaultValue, .fps60, "默认 60 fps")
        XCTAssertEqual(TourVideoPlan.fps, 60)
        XCTAssertEqual(TourVideoPlan.supportedFPS, [30, 60])
        XCTAssertEqual(TourVideoFPS.fps30.shortNote, "文件更小")
        XCTAssertEqual(TourVideoFPS.fps30.title, "30 fps")
        XCTAssertEqual(TourVideoFPS.fps60.title, "60 fps")
        XCTAssertEqual(TourVideoFPS.normalized(60), .fps60)
        XCTAssertEqual(TourVideoFPS.normalized(30), .fps30)
        XCTAssertEqual(TourVideoFPS.normalized(24), .fps60, "非法值回退默认 60")
        XCTAssertEqual(TourVideoFPS.normalized(0), .fps60)

        let suiteName = "TourVideoExportTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let pref = VideoExportFPSPreference(defaults: defaults)
        XCTAssertEqual(pref.fps, .fps60, "未设置时默认 60")
        pref.fps = .fps30
        XCTAssertEqual(pref.fps, .fps30)
        // 重新打开仍保留选择
        let reopened = VideoExportFPSPreference(defaults: defaults)
        XCTAssertEqual(reopened.fps, .fps30)
        reopened.fps = .fps60
        XCTAssertEqual(VideoExportFPSPreference(defaults: defaults).fps, .fps60)
    }

    func testPresentationTimeUsesChosenFPS() {
        for fps in TourVideoFPS.allCases {
            let plan = TourVideoPlan(fps: fps.rawValue)
            XCTAssertEqual(plan.presentationTime(forFrame: 0), CMTime(value: 0, timescale: CMTimeScale(fps.rawValue)))
            XCTAssertEqual(plan.presentationTime(forFrame: 1), CMTime(value: 1, timescale: CMTimeScale(fps.rawValue)))
            let mid = plan.presentationTime(forFrame: fps.rawValue)
            XCTAssertEqual(mid.value, CMTimeValue(fps.rawValue))
            XCTAssertEqual(mid.timescale, CMTimeScale(fps.rawValue))
            XCTAssertEqual(CMTimeGetSeconds(mid), 1.0, accuracy: 0.000001)
            let last = plan.presentationTime(forFrame: plan.frameCount - 1)
            XCTAssertLessThan(CMTimeGetSeconds(last), plan.duration)
            XCTAssertGreaterThanOrEqual(CMTimeGetSeconds(last),
                                        plan.duration - plan.frameInterval - 0.000001)
        }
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

        let plan60 = TourVideoPlan(sceneCount: 15, sceneDuration: 3.0, fps: 60, includeCaptions: true)
        XCTAssertEqual(plan60.sceneIndex(forFrame: 179), 0)
        XCTAssertEqual(plan60.sceneIndex(forFrame: 180), 1, "60 fps: frame 180 at 3.0s starts scene 1")
        XCTAssertEqual(plan60.caption(forFrame: 180), "驾驶舱巡航")
    }

    func testCaptionsFollowSceneTitleAndToggle() {
        let plan = TourVideoPlan(includeCaptions: true)
        XCTAssertEqual(plan.caption(forFrame: 0), "开机动画")
        // 60fps 帧界：boot 3.4s=204f，其后 3s 幕 180f、倒车 4s=240f、2.5s 幕 150f。
        XCTAssertEqual(plan.caption(forFrame: 204), "驾驶舱巡航")
        XCTAssertEqual(plan.caption(forFrame: 384), "全屏加速")
        XCTAssertEqual(plan.caption(forFrame: 564), "换挡")
        XCTAssertEqual(plan.caption(forFrame: 744), "倒车")
        XCTAssertEqual(plan.caption(forFrame: 983), "倒车")
        XCTAssertEqual(plan.caption(forFrame: 984), "充电")
        XCTAssertEqual(plan.caption(forFrame: 3594), "夜间模式")
        XCTAssertEqual(plan.caption(forFrame: 3923), "回到驾驶舱")
        XCTAssertEqual(plan.sceneIndex(forFrame: 744), PreviewTourScene.reverse.rawValue)
        XCTAssertEqual(plan.sceneIndex(forFrame: 984), PreviewTourScene.charging.rawValue)
        let withCaptions = TourVideoPlan(sceneCount: 16, sceneDuration: 3.0, fps: 30, includeCaptions: true)
        XCTAssertEqual(withCaptions.caption(forFrame: 0), "开机动画")
        XCTAssertEqual(withCaptions.caption(forFrame: 90), "驾驶舱巡航")
        XCTAssertEqual(withCaptions.caption(forFrame: 270), "换挡")
        XCTAssertEqual(withCaptions.caption(forFrame: 360), "倒车")
        // 默认不烧录字幕（Pure 定：字幕不要默认开启）。
        XCTAssertFalse(TourVideoPlan().includeCaptions)
        XCTAssertNil(TourVideoPlan().caption(forFrame: 0))
        let noCaptions = TourVideoPlan(includeCaptions: false)
        XCTAssertNil(noCaptions.caption(forFrame: 0))
        XCTAssertNil(noCaptions.caption(forFrame: 90))
        XCTAssertNil(noCaptions.caption(forFrame: 180))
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
        XCTAssertEqual(TourVideoPlan.fps, 60)
    }

    // MARK: - Exported file read-back (AVAssetWriter -> AVAsset track)

    /// Writes a short synthetic clip at the chosen fps using plan timestamps,
    /// then reads it back with TourVideoFileProbe: nominalFrameRate ≈ chosen fps
    /// and decoded frame count == duration × fps.
    func testExportedFileReadBackMatchesChosenFPS() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("TourVideoReadBack-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        for fpsOption in TourVideoFPS.allCases {
            let fps = fpsOption.rawValue
            let seconds = 1.0
            let plan = TourVideoPlan(sceneCount: 1, sceneDuration: seconds, fps: fps)
            XCTAssertEqual(plan.frameCount, Int(seconds * Double(fps)))
            let url = dir.appendingPathComponent("readback-\(fps).mp4")
            let written = try writeSyntheticClip(url: url, plan: plan)
            XCTAssertEqual(written, plan.frameCount, "writer appended frameCount frames @ \(fps)fps")

            let info = try TourVideoFileProbe.inspect(url: url)
            XCTAssertEqual(Double(info.nominalFrameRate), Double(fps), accuracy: 1.0,
                           "read-back nominalFrameRate ≈ \(fps) (actual \(info.nominalFrameRate))")
            XCTAssertEqual(info.frameCount, plan.frameCount,
                           "read-back frame count == duration × fps @ \(fps)fps")
            XCTAssertEqual(info.frameCount, Int((plan.duration * Double(fps)).rounded()))
            XCTAssertEqual(info.durationSeconds, plan.duration, accuracy: 0.05)
            XCTAssertEqual(Int(info.naturalWidth), TourVideoPlan.width)
            XCTAssertEqual(Int(info.naturalHeight), TourVideoPlan.height)
            print("[READBACK] \(fps)fps file: nominalFrameRate=\(info.nominalFrameRate) frames=\(info.frameCount) duration=\(info.durationSeconds)s timescale=\(info.timescale)")
        }
    }

    private func writeSyntheticClip(url: URL, plan: TourVideoPlan) throws -> Int {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: TourVideoPlan.width,
            AVVideoHeightKey: TourVideoPlan.height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: TourVideoPlan.width,
            kCVPixelBufferHeightKey as String: TourVideoPlan.height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                                                            sourcePixelBufferAttributes: attributes)
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var appended = 0
        for frame in 0..<plan.frameCount {
            while !input.isReadyForMoreMediaData {
                usleep(1000)
            }
            guard let buffer = makeBuffer(frame: frame, fps: plan.fps) else {
                XCTFail("pixel buffer alloc failed")
                break
            }
            let time = plan.presentationTime(forFrame: frame)
            XCTAssertEqual(time.timescale, CMTimeScale(plan.fps))
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: time))
            appended += 1
        }
        input.markAsFinished()
        let done = XCTestExpectation(description: "finishWriting")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(writer.status, .completed, "writer error: \(String(describing: writer.error))")
        return appended
    }

    private func makeBuffer(frame: Int, fps: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let status = CVPixelBufferCreate(kCFAllocatorDefault,
                                         TourVideoPlan.width,
                                         TourVideoPlan.height,
                                         kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary,
                                         &buffer)
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            let shade = UInt8((frame * 4) % 255)
            for y in stride(from: 0, to: height, by: 8) {
                let row = ptr + y * bytesPerRow
                for x in stride(from: 0, to: TourVideoPlan.width, by: 4) {
                    row[x * 4] = shade
                    row[x * 4 + 1] = UInt8(x % 255)
                    row[x * 4 + 2] = UInt8(y % 255)
                }
            }
        }
        return pixelBuffer
    }
}
