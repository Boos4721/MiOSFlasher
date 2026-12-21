import XCTest
import CoreMedia
@testable import MiOSFlasherCore

final class RoadTestCompositeTests: XCTestCase {
    // MARK: - Layout

    func testLayoutRectsWithinCanvas() {
        let layout = RoadTestCompositeLayout()
        XCTAssertEqual(layout.canvas, CGRect(x: 0, y: 0, width: 1280, height: 720))
        XCTAssertEqual(layout.mapPanel, CGRect(x: 0, y: 0, width: 426, height: 720))
        XCTAssertEqual(layout.rightColumn, CGRect(x: 426, y: 0, width: 854, height: 720))
        XCTAssertEqual(layout.dashboardRect, CGRect(x: 426, y: 120, width: 854, height: 480))
        XCTAssertEqual(layout.overlayStrip, CGRect(x: 426, y: 600, width: 854, height: 120))
        XCTAssertEqual(layout.topLetterbox, CGRect(x: 426, y: 0, width: 854, height: 120))

        for rect in [layout.mapPanel, layout.rightColumn, layout.dashboardRect, layout.overlayStrip, layout.topLetterbox] {
            XCTAssertTrue(layout.canvas.contains(rect), "\(rect) 必须在画布内")
        }
        XCTAssertFalse(layout.mapPanel.intersects(layout.rightColumn))
        XCTAssertFalse(layout.dashboardRect.intersects(layout.overlayStrip))
        XCTAssertFalse(layout.dashboardRect.intersects(layout.topLetterbox))
        // 仪表垂直居中
        XCTAssertEqual(layout.dashboardRect.midY, layout.canvas.midY, accuracy: 0.001)
        // 右侧三块无缝拼接
        XCTAssertEqual(layout.topLetterbox.maxY, layout.dashboardRect.minY)
        XCTAssertEqual(layout.dashboardRect.maxY, layout.overlayStrip.minY)
        XCTAssertEqual(layout.overlayStrip.maxY, layout.canvas.maxY)
        XCTAssertEqual(layout.mapPanel.maxX, layout.rightColumn.minX)
        XCTAssertEqual(layout.mapPanel.maxY, layout.rightColumn.maxY)
    }

    // MARK: - Frame timing / fps counts

    func testFPSFrameCountsMatchDurationTimesFPS() {
        let recording = SyntheticTelemetryRecording.make()
        for fps in TourVideoFPS.allCases {
            let plan = try! RoadTestVideoPlan(recording: recording, fps: fps.rawValue)
            XCTAssertEqual(plan.fps, fps.rawValue)
            XCTAssertEqual(plan.frameCount, Int((recording.durationSeconds * Double(fps.rawValue)).rounded()))
            XCTAssertEqual(plan.frameCount, 24 * fps.rawValue, "24s @ \(fps.rawValue)fps")
            XCTAssertEqual(plan.frameInterval, 1.0 / Double(fps.rawValue), accuracy: 1e-9)
            XCTAssertEqual(Double(plan.frameCount) / Double(plan.fps), recording.durationSeconds, accuracy: 0.0001)
        }
        let p30 = try! RoadTestVideoPlan(recording: recording, fps: 30)
        XCTAssertEqual(p30.frameCount, 720)
        let p60 = try! RoadTestVideoPlan(recording: recording, fps: 60)
        XCTAssertEqual(p60.frameCount, 1440)
        XCTAssertEqual(RoadTestVideoPlan.fps, 60, "默认 60 fps（与演示导出共用）")
    }

    func testFrameTimesStrictlyMonotonicAndUseChosenFPS() {
        let plan = try! RoadTestVideoPlan(duration: 2.0, fps: 60)
        XCTAssertEqual(plan.frameCount, 120)
        var previous = -1.0
        for frame in 0..<plan.frameCount {
            let t = plan.time(forFrame: frame)
            XCTAssertGreaterThan(t, previous, "frame \(frame) 时间必须严格递增")
            XCTAssertEqual(t, Double(frame) / 60.0, accuracy: 1e-9)
            previous = t
        }
        XCTAssertEqual(plan.time(forFrame: 0), 0)
        XCTAssertEqual(plan.time(forFrame: 60), 1.0, accuracy: 1e-9)
        XCTAssertLessThan(plan.time(forFrame: plan.frameCount - 1), plan.duration)
        XCTAssertEqual(plan.presentationTime(forFrame: 60), CMTime(value: 60, timescale: 60))
        XCTAssertEqual(plan.progress(forFrame: 60), 0.5, accuracy: 0.0001)

        let plan30 = try! RoadTestVideoPlan(duration: 2.0, fps: 30)
        XCTAssertEqual(plan30.frameCount, 60)
        XCTAssertEqual(plan30.time(forFrame: 30), 1.0, accuracy: 1e-9)
        XCTAssertEqual(plan30.presentationTime(forFrame: 30).timescale, 30)
    }

    func testNoGPSRecordingIsRejected() {
        var recording = SyntheticTelemetryRecording.make()
        recording.gpsTrack = nil
        XCTAssertFalse(recording.hasGPS)
        XCTAssertThrowsError(try RoadTestVideoPlan(recording: recording, fps: 60)) { error in
            XCTAssertEqual(error as? RoadTestVideoError, .noGPSTrack)
        }
        recording.gpsTrack = TelemetryGPSTrack(points: [])
        XCTAssertThrowsError(try RoadTestVideoPlan(recording: recording)) { error in
            XCTAssertEqual(error as? RoadTestVideoError, .noGPSTrack)
        }
        XCTAssertThrowsError(try RoadTestVideoPlan(duration: 0, fps: 60)) { error in
            XCTAssertEqual(error as? RoadTestVideoError, .invalidDuration)
        }
        XCTAssertThrowsError(try RoadTestVideoPlan(duration: .nan, fps: 60)) { error in
            XCTAssertEqual(error as? RoadTestVideoError, .invalidDuration)
        }
    }

    func testSampleAndGPSPositionFollowRecordingTimeline() {
        let recording = SyntheticTelemetryRecording.make()
        let plan = try! RoadTestVideoPlan(recording: recording, fps: 60)
        let s0 = plan.sample(in: recording, forFrame: 0)
        XCTAssertEqual(s0?.speedKmh ?? -1, 0, accuracy: 0.001)
        let sAt4 = plan.sample(in: recording, forFrame: 4 * 60)
        XCTAssertEqual(sAt4?.speedKmh ?? -1, 21, accuracy: 0.01, "4s 处于加速中段 42×0.5")
        let sAt10 = plan.sample(in: recording, forFrame: 10 * 60)
        XCTAssertEqual(sAt10?.speedKmh ?? -1, 42, accuracy: 0.01)

        let gps0 = plan.gpsPosition(in: recording, forFrame: 0)
        XCTAssertNotNil(gps0)
        let gps10 = plan.gpsPosition(in: recording, forFrame: 10 * 60)
        XCTAssertNotNil(gps10)
        XCTAssertGreaterThan(gps10!.longitude, gps0!.longitude, "10s 时沿轨迹向东移动")
        XCTAssertEqual(gps10!.longitude - gps0!.longitude, 10 * 0.000018, accuracy: 0.000002)
    }

    // MARK: - Map camera / recenter

    private let testCamera = RoadTestMapCamera(centerLatitude: 22.5431,
                                               centerLongitude: 114.0579,
                                               latitudeDelta: 0.002,
                                               longitudeDelta: 0.002)

    func testRecenterTriggersOnlyNearEdge() {
        // 中心与 25% 安全区内部：不重定位
        XCTAssertFalse(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                        latitude: 22.5431,
                                                        longitude: 114.0579))
        XCTAssertFalse(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                        latitude: 22.5435, longitude: 114.0583))
        // 安全区边界：半幅 0.001 × (1 - 0.5) = 0.0005；0.00049 在内、0.00051 在外
        XCTAssertFalse(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                        latitude: 22.5431 + 0.00049,
                                                        longitude: 114.0579))
        XCTAssertFalse(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                        latitude: 22.5431 - 0.00049,
                                                        longitude: 114.0579))
        // 越过安全区（接近边缘）：重定位
        XCTAssertTrue(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                       latitude: 22.5431 + 0.00051,
                                                       longitude: 114.0579))
        XCTAssertTrue(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                       latitude: 22.5431,
                                                       longitude: 114.0579 + 0.0006))
        XCTAssertTrue(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                       latitude: 22.5431 - 0.0008,
                                                       longitude: 114.0579))
        // 负方向同样触发
        XCTAssertTrue(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                       latitude: 22.5431,
                                                       longitude: 114.0579 - 0.0006))
    }

    func testUpdatedCameraRecentersToMarkerAndKeepsFixedSpan() {
        let inside = RoadTestMapFollow.updatedCamera(current: testCamera,
                                                     latitude: 22.5433,
                                                     longitude: 114.0580)
        XCTAssertEqual(inside, testCamera, "安全区内保持相机不动")
        let moved = RoadTestMapFollow.updatedCamera(current: testCamera,
                                                    latitude: 22.5431 + 0.002,
                                                    longitude: 114.0579)
        XCTAssertEqual(moved.centerLatitude, 22.5431 + 0.002, accuracy: 1e-9)
        XCTAssertEqual(moved.centerLongitude, 114.0579, accuracy: 1e-9)
        XCTAssertEqual(moved.latitudeDelta, testCamera.latitudeDelta, "重定位保持固定跨度")
        XCTAssertEqual(moved.longitudeDelta, testCamera.longitudeDelta)
        // 自定义边距
        XCTAssertFalse(RoadTestMapFollow.shouldRecenter(camera: testCamera,
                                                        latitude: 22.5431 + 0.0007,
                                                        longitude: 114.0579,
                                                        marginFraction: 0.02))
    }

    func testFixedSpanCoversTrackAtMapPanelAspect() {
        let recording = SyntheticTelemetryRecording.make()
        let track = recording.gpsTrack!
        let span = try! XCTUnwrap(RoadTestMapFollow.fixedSpan(for: track))
        let points = track.routePolyline
        let latRange = points.map(\.latitude).max()! - points.map(\.latitude).min()!
        let lonRange = points.map(\.longitude).max()! - points.map(\.longitude).min()!
        XCTAssertGreaterThanOrEqual(span.latitudeDelta, latRange)
        XCTAssertGreaterThanOrEqual(span.longitudeDelta, lonRange)
        // 面板纵横比 426/720
        let centerLat = points.map(\.latitude).reduce(0, +) / Double(points.count)
        let lonScale = cos(centerLat * .pi / 180)
        let aspect = Double(RoadTestCompositeLayout.mapWidth / RoadTestCompositeLayout.canvasHeight)
        XCTAssertEqual(span.longitudeDelta * lonScale / span.latitudeDelta, aspect, accuracy: 0.05)

        let camera = try! XCTUnwrap(RoadTestMapFollow.initialCamera(for: track))
        XCTAssertEqual(camera.centerLatitude, points.first!.latitude, accuracy: 1e-9)
        XCTAssertEqual(camera.centerLongitude, points.first!.longitude, accuracy: 1e-9)
        XCTAssertEqual(camera.latitudeDelta, span.latitudeDelta)
        XCTAssertNil(RoadTestMapFollow.fixedSpan(for: TelemetryGPSTrack(points: [])))
        XCTAssertNil(RoadTestMapFollow.initialCamera(for: TelemetryGPSTrack(points: [])))
        // 极短轨迹仍保持最小跨度
        let tiny = TelemetryGPSTrack(points: [.init(t: 0, latitude: 22.5, longitude: 114.0),
                                              .init(t: 1, latitude: 22.5, longitude: 114.0)])
        let tinySpan = try! XCTUnwrap(RoadTestMapFollow.fixedSpan(for: tiny))
        XCTAssertGreaterThanOrEqual(tinySpan.latitudeDelta, RoadTestMapFollow.minimumLatitudeDelta)
    }

    func testCameraFollowsTrackAndRecentersWhenNeeded() {
        let recording = SyntheticTelemetryRecording.make()
        let track = recording.gpsTrack!
        var camera = try! XCTUnwrap(RoadTestMapFollow.initialCamera(for: track))
        var recenters = 0
        for frame in stride(from: 0, to: 24 * 60, by: 6) {
            let t = Double(frame) / 60.0
            guard let pos = track.position(at: t) else { continue }
            let next = RoadTestMapFollow.updatedCamera(current: camera,
                                                       latitude: pos.latitude,
                                                       longitude: pos.longitude)
            if next != camera {
                recenters += 1
                XCTAssertEqual(next.latitudeDelta, camera.latitudeDelta)
                XCTAssertEqual(next.centerLatitude, pos.latitude, accuracy: 1e-9, "重定位后标记回到中心")
            }
            camera = next
        }
        XCTAssertGreaterThan(recenters, 0, "长轨迹应触发相机重定位")
        // 合成轨迹向东移动 0.000432°，lonDelta 约 0.0015 -> 至少重定位一次
    }

    func testCameraCacheKeyAndPanelProjection() {
        let camera = RoadTestMapCamera(centerLatitude: 22.5, centerLongitude: 114.0,
                                       latitudeDelta: 0.002, longitudeDelta: 0.002)
        XCTAssertEqual(camera.cacheKey, "22.50000,114.00000,0.002000,0.002000")
        let panel = CGSize(width: 426, height: 720)
        let center = RoadTestMapFollow.panelPoint(latitude: 22.5, longitude: 114.0,
                                                  camera: camera, panelSize: panel)
        XCTAssertEqual(center.x, 213, accuracy: 0.001)
        XCTAssertEqual(center.y, 360, accuracy: 0.001)
        // 北（纬度增大）在面板上方（y 更小）；东（经度增大）在右侧
        let north = RoadTestMapFollow.panelPoint(latitude: 22.5005, longitude: 114.0,
                                                 camera: camera, panelSize: panel)
        XCTAssertLessThan(north.y, center.y)
        XCTAssertEqual(north.y, 180, accuracy: 0.001)
        let east = RoadTestMapFollow.panelPoint(latitude: 22.5, longitude: 114.0005,
                                                camera: camera, panelSize: panel)
        XCTAssertGreaterThan(east.x, center.x)
        XCTAssertEqual(east.x, 319.5, accuracy: 0.001)
        // 平移相机后同一坐标反向移动
        let shifted = RoadTestMapCamera(centerLatitude: 22.5, centerLongitude: 114.0005,
                                        latitudeDelta: 0.002, longitudeDelta: 0.002)
        let reprojected = RoadTestMapFollow.panelPoint(latitude: 22.5, longitude: 114.0005,
                                                       camera: shifted, panelSize: panel)
        XCTAssertEqual(reprojected.x, 213, accuracy: 0.001)
    }

    // MARK: - Overlay formatting

    func testOverlayFormatting() {
        let sample = TelemetrySample(t: 3, speedKmh: 42.4, gear: "d", gearCode: 3,
                                     batteryPercent: 85.6, charging: false)
        let overlay = RoadTestOverlayFormatter.format(sample: sample, elapsed: 12.4, duration: 24)
        XCTAssertEqual(overlay.speedText, "42 km/h")
        XCTAssertEqual(overlay.gearText, "D")
        XCTAssertEqual(overlay.elapsedText, "0:12.4")
        XCTAssertEqual(overlay.batteryText, "86%")
        XCTAssertEqual(overlay.progressText, "12.4 / 24.0 s")

        // 档位回退：无字符串标签时用 gearCode
        let codeOnly = TelemetrySample(t: 1, gearCode: 5)
        XCTAssertEqual(RoadTestOverlayFormatter.gearText(sample: codeOnly), "X1")
        // 字符串标签优先且大写
        let labeled = TelemetrySample(t: 1, gear: "x2", gearCode: 3)
        XCTAssertEqual(RoadTestOverlayFormatter.gearText(sample: labeled), "X2")
        // 缺失值
        XCTAssertEqual(RoadTestOverlayFormatter.speedText(nil), "-- km/h")
        XCTAssertEqual(RoadTestOverlayFormatter.speedText(.nan), "-- km/h")
        XCTAssertEqual(RoadTestOverlayFormatter.gearText(sample: nil), "-")
        XCTAssertEqual(RoadTestOverlayFormatter.gearText(sample: TelemetrySample(t: 0)), "-")
        XCTAssertEqual(RoadTestOverlayFormatter.batteryText(nil), "--")
        XCTAssertEqual(RoadTestOverlayFormatter.batteryText(120), "100%")
        XCTAssertEqual(RoadTestOverlayFormatter.batteryText(-5), "0%")
        XCTAssertEqual(RoadTestOverlayFormatter.elapsedText(0), "0:00.0")
        XCTAssertEqual(RoadTestOverlayFormatter.elapsedText(65), "1:05.0")
        XCTAssertEqual(RoadTestOverlayFormatter.elapsedText(-3), "0:00.0")
        XCTAssertEqual(RoadTestOverlayFormatter.elapsedText(.nan), "0:00.0")

        // 合成录制中段采样（t=9s：巡航段 f=1/6，电量 85.6 - 0.05 = 85.55 → 86%）
        let recording = SyntheticTelemetryRecording.make()
        let plan = try! RoadTestVideoPlan(recording: recording, fps: 60)
        let midSample = plan.sample(in: recording, forFrame: 9 * 60)
        let mid = RoadTestOverlayFormatter.format(sample: midSample, elapsed: 9, duration: recording.durationSeconds)
        XCTAssertEqual(mid.speedText, "42 km/h")
        XCTAssertEqual(mid.gearText, "D")
        XCTAssertEqual(mid.elapsedText, "0:09.0")
        XCTAssertEqual(mid.batteryText, "86%")
        XCTAssertEqual(mid.progressText, "9.0 / 24.0 s")
    }

    // MARK: - Data page plan (build47)

    func testDataPagePlanAppendsStaticTailFrames() {
        let plan = try! RoadTestVideoPlan(duration: 2.0, fps: 60, includeDataPage: true)
        XCTAssertTrue(plan.includeDataPage)
        XCTAssertEqual(plan.recordingDuration, 2.0, accuracy: 0.001)
        XCTAssertEqual(plan.recordingFrameCount, 120)
        XCTAssertEqual(plan.dataPageFrameCount, 240, "默认数据页 4 秒 × 60fps")
        XCTAssertEqual(plan.frameCount, 360)
        XCTAssertEqual(plan.duration, 6.0, accuracy: 0.001)
        XCTAssertEqual(plan.dataPageDuration, 4.0, accuracy: 0.001)
        XCTAssertFalse(plan.isDataPageFrame(119))
        XCTAssertTrue(plan.isDataPageFrame(120))
        XCTAssertTrue(plan.isDataPageFrame(359))
        XCTAssertFalse(plan.isDataPageFrame(360))
        // 录制时间在数据页钳制到录制末尾，总时间轴继续前进。
        XCTAssertEqual(plan.time(forFrame: 300), 119.0 / 60.0, accuracy: 0.001)
        XCTAssertEqual(plan.totalTime(forFrame: 300), 5.0, accuracy: 0.001)
        XCTAssertEqual(plan.presentationTime(forFrame: 120), CMTime(value: 120, timescale: 60))
        XCTAssertEqual(plan.progress(forFrame: 180), 0.5, accuracy: 0.0001)

        // 未启用时行为与旧版一致。
        let plain = try! RoadTestVideoPlan(duration: 2.0, fps: 60)
        XCTAssertFalse(plain.includeDataPage)
        XCTAssertEqual(plain.dataPageFrameCount, 0)
        XCTAssertEqual(plain.frameCount, plain.recordingFrameCount)
        XCTAssertEqual(plain.duration, plain.recordingDuration)
        XCTAssertFalse(plain.isDataPageFrame(0))
    }

    func testDataPagePlanFromRecordingAndProgressPhase() {
        let recording = SyntheticTelemetryRecording.make()
        let plan = try! RoadTestVideoPlan(recording: recording, fps: 30, includeDataPage: true,
                                          dataPageDuration: 2)
        XCTAssertEqual(plan.recordingFrameCount, 720)
        XCTAssertEqual(plan.dataPageFrameCount, 60)
        XCTAssertEqual(plan.frameCount, 780)
        XCTAssertEqual(plan.duration, 26, accuracy: 0.001)
        // 数据页帧采样停留在录制最后一帧。
        let tailSample = plan.sample(in: recording, forFrame: 750)
        XCTAssertEqual(tailSample?.t ?? -1, 719.0 / 30.0, accuracy: 0.001, "钳制到最后一帧录制时间")
        XCTAssertEqual(tailSample?.gear, "P")

        var progress = RoadTestExportProgress(plan: plan)
        for _ in 0..<720 { progress.advanceFrame() }
        XCTAssertTrue(progress.isDataPagePhase)
        XCTAssertEqual(progress.dataPageCompletedFrames, 0)
        XCTAssertEqual(progress.currentTime, 719.0 / 30.0, accuracy: 0.001)
        for _ in 0..<30 { progress.advanceFrame() }
        XCTAssertEqual(progress.dataPageCompletedFrames, 30)
        XCTAssertEqual(progress.fraction, 750.0 / 780.0, accuracy: 0.0001)
        for _ in 0..<30 { progress.advanceFrame() }
        XCTAssertTrue(progress.isFinished)
        XCTAssertFalse(progress.isDataPagePhase)
    }

    // MARK: - Export progress state machine

    func testExportProgressStateMachine() {
        let plan = try! RoadTestVideoPlan(duration: 2.0, fps: 10)
        XCTAssertEqual(plan.frameCount, 20)
        var progress = RoadTestExportProgress(plan: plan)
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertEqual(progress.currentTime, 0)
        for _ in 0..<10 { progress.advanceFrame() }
        XCTAssertEqual(progress.completedFrames, 10)
        XCTAssertEqual(progress.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(progress.currentTime, 1.0, accuracy: 0.0001)
        XCTAssertFalse(progress.isFinished)
        progress.cancel()
        progress.advanceFrame()
        XCTAssertEqual(progress.completedFrames, 10)
        XCTAssertTrue(progress.isCancelled)
        XCTAssertFalse(progress.isFinished)

        var finish = RoadTestExportProgress(plan: plan)
        for _ in 0..<30 { finish.advanceFrame() }
        XCTAssertEqual(finish.completedFrames, 20)
        XCTAssertTrue(finish.isFinished)
        XCTAssertEqual(finish.fraction, 1, accuracy: 0.0001)
        XCTAssertEqual(finish.currentTime, plan.time(forFrame: 19), accuracy: 0.0001)
        finish.advanceFrame()
        XCTAssertEqual(finish.completedFrames, 20)
    }
}
