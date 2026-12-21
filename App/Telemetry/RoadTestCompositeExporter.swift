import Foundation
import AVFoundation
import MapKit
import UIKit
import MiOSFlasherCore

/// 路测合成视频导出（build36）：地图轨迹 + 仪表主题帧合成 1280×720 MP4。
///
/// 布局（RoadTestCompositeLayout）：左 426×720 地图面板（轨迹折线 + 起终点 +
/// 移动标记，相机固定跨度跟随、靠边重定位），右 854×480 原生仪表帧（垂直居中），
/// 底部 854×120 叠加条（速度/档位/电量/已用时间/进度），顶部留边为标题条。
/// 地图底图用 MKMapSnapshotter 按相机分段缓存；离线/失败时回退离线网格面板，
/// 轨迹与标记照常绘制。VM 固定步长 dt = 1/fps（30/60，默认 60），
/// AVAssetWriter H.264，支持进度与取消。
@MainActor
final class RoadTestCompositeExporter: ObservableObject {
    @Published private(set) var progress: RoadTestExportProgress?
    @Published private(set) var isExporting = false
    @Published private(set) var outputURL: URL?
    @Published private(set) var errorMessage: String?
    /// 最近一帧合成预览（导出中实时刷新，完成后保留末帧）。
    @Published private(set) var previewImage: UIImage?
    /// 导出文件读回信息（分辨率/帧率/帧数），完成后填充。
    @Published private(set) var outputInfo: TourVideoFileInfo?

    private var engine: ThemeSimulatorEngine?
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var cancelled = false
    private var tempURL: URL?
    private var mapCache: [String: UIImage] = [:]
    private var snapshotter: MKMapSnapshotter?

    #if DEBUG
    /// 仅 DEBUG 截图演示：直接展示导出完成状态（不实际编码视频）。
    func applyDemoOutput(url: URL, preview: UIImage?) {
        outputURL = url
        previewImage = preview
        isExporting = false
        errorMessage = nil
    }
    #endif

    func cancel() {
        cancelled = true
        progress?.cancel()
        snapshotter?.cancel()
    }

    /// 导出合成视频。`maxFrames` 仅用于 DEBUG 读回验证（导出短片段）。
    func export(recording: TelemetryRecording,
                themeData: Data,
                themeTitle: String,
                fps: Int = TourVideoFPS.defaultValue.rawValue,
                maxFrames: Int? = nil) {
        guard !isExporting else { return }
        let plan: RoadTestVideoPlan
        do {
            plan = try RoadTestVideoPlan(recording: recording, fps: fps)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return
        }
        isExporting = true
        cancelled = false
        outputURL = nil
        outputInfo = nil
        errorMessage = nil
        previewImage = nil
        mapCache = [:]
        progress = RoadTestExportProgress(plan: plan)
        let engine = ThemeSimulatorEngine()
        self.engine = engine
        engine.loadTheme(data: themeData, title: themeTitle) { [weak self] ok in
            Task { @MainActor in
                guard let self else { return }
                guard ok else {
                    self.fail(engine.errorMessage ?? "主题加载失败，无法导出合成视频")
                    return
                }
                let layout = engine.themeInfo?.dockLayout
                    ?? ThemeSimulatorDockProbe.probe(programs: [], flags: 0)
                var base = ThemeSimulatorState.cockpitDefault
                base.applyDockLayout(layout)
                await self.prepareMapSnapshots(recording: recording, plan: plan)
                guard !self.cancelled else {
                    self.finishCancelled()
                    return
                }
                self.beginWriting(plan: plan,
                                  recording: recording,
                                  baseState: base,
                                  themeTitle: themeTitle,
                                  maxFrames: maxFrames,
                                  engine: engine)
            }
        }
    }

    // MARK: - Map snapshots

    /// 按相机跟随序列预取分段地图快照（同一相机只取一次）。
    private func prepareMapSnapshots(recording: TelemetryRecording, plan: RoadTestVideoPlan) async {
        guard let track = recording.gpsTrack,
              var camera = RoadTestMapFollow.initialCamera(for: track) else { return }
        var cameras: [RoadTestMapCamera] = [camera]
        for frame in 0..<plan.frameCount {
            guard let pos = plan.gpsPosition(in: recording, forFrame: frame) else { continue }
            let updated = RoadTestMapFollow.updatedCamera(current: camera,
                                                         latitude: pos.latitude,
                                                         longitude: pos.longitude)
            if updated != camera {
                camera = updated
                cameras.append(camera)
            }
        }
        for cam in cameras {
            if cancelled { return }
            if mapCache[cam.cacheKey] != nil { continue }
            if let image = await snapshot(camera: cam) {
                mapCache[cam.cacheKey] = image
            }
        }
    }

    private func snapshot(camera: RoadTestMapCamera) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: camera.centerLatitude,
                                           longitude: camera.centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: camera.latitudeDelta,
                                   longitudeDelta: camera.longitudeDelta))
        options.size = CGSize(width: RoadTestCompositeLayout.mapWidth,
                              height: RoadTestCompositeLayout.canvasHeight)
        options.scale = 2
        options.mapType = .standard
        options.showsBuildings = false
        options.pointOfInterestFilter = .excludingAll
        let snapshotter = MKMapSnapshotter(options: options)
        self.snapshotter = snapshotter
        return await withCheckedContinuation { continuation in
            snapshotter.start(with: .global(qos: .userInitiated)) { snapshot, _ in
                continuation.resume(returning: snapshot?.image)
            }
        }
    }

    // MARK: - Writing

    private func beginWriting(plan: RoadTestVideoPlan,
                              recording: TelemetryRecording,
                              baseState: ThemeSimulatorState,
                              themeTitle: String,
                              maxFrames: Int?,
                              engine: ThemeSimulatorEngine) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiOSFlasher-RoadTest-\(Int(Date().timeIntervalSince1970)).mp4")
        tempURL = url
        try? FileManager.default.removeItem(at: url)
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(RoadTestCompositeLayout.canvasWidth),
                AVVideoHeightKey: Int(RoadTestCompositeLayout.canvasHeight),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 4_500_000,
                    AVVideoMaxKeyFrameIntervalKey: plan.fps * 2,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(RoadTestCompositeLayout.canvasWidth),
                kCVPixelBufferHeightKey as String: Int(RoadTestCompositeLayout.canvasHeight)
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                                                               sourcePixelBufferAttributes: attributes)
            guard writer.canAdd(input) else {
                fail("无法添加视频轨道")
                return
            }
            writer.add(input)
            guard writer.startWriting() else {
                fail(writer.error?.localizedDescription ?? "无法开始写入视频")
                return
            }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.writerInput = input
            self.adaptor = adaptor
            let camera = recording.gpsTrack.flatMap { RoadTestMapFollow.initialCamera(for: $0) }
            engine.resetCaptureSession { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.cancelled else { return }
                    self.frameLoop(plan: plan,
                                   recording: recording,
                                   baseState: baseState,
                                   themeTitle: themeTitle,
                                   camera: camera,
                                   engine: engine,
                                   frame: 0,
                                   maxFrames: maxFrames)
                }
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func frameLoop(plan: RoadTestVideoPlan,
                           recording: TelemetryRecording,
                           baseState: ThemeSimulatorState,
                           themeTitle: String,
                           camera: RoadTestMapCamera?,
                           engine: ThemeSimulatorEngine,
                           frame: Int,
                           maxFrames: Int?) {
        guard !cancelled else {
            finishCancelled()
            return
        }
        let lastFrame = maxFrames.map { min(plan.frameCount, max(1, $0)) } ?? plan.frameCount
        guard frame < lastFrame else {
            finishWriting()
            return
        }
        guard let writerInput, let adaptor else {
            fail("视频写入器未就绪")
            return
        }
        if !writerInput.isReadyForMoreMediaData {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { [weak self] in
                self?.frameLoop(plan: plan, recording: recording, baseState: baseState,
                                themeTitle: themeTitle, camera: camera, engine: engine,
                                frame: frame, maxFrames: maxFrames)
            }
            return
        }
        let sample = plan.sample(in: recording, forFrame: frame)
        let state = sample.map { TelemetryReplayInterpolator.state(from: $0, base: baseState) } ?? baseState
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(state)
        var nextCamera = camera
        if let pos = plan.gpsPosition(in: recording, forFrame: frame), let cam = camera {
            nextCamera = RoadTestMapFollow.updatedCamera(current: cam,
                                                         latitude: pos.latitude,
                                                         longitude: pos.longitude)
        }
        engine.captureSessionStep(telemetryJSON: telemetryJSON,
                                  optionsJSON: optionsJSON,
                                  frames: 1,
                                  dt: plan.frameInterval) { [weak self] dataURL in
            Task { @MainActor in
                guard let self else { return }
                guard !self.cancelled else {
                    self.finishCancelled()
                    return
                }
                guard let dataURL,
                      let pngData = ThemeHealthChecker.decodeDataURL(dataURL),
                      let dashboard = UIImage(data: pngData) else {
                    self.fail("第 \(frame) 帧仪表渲染失败")
                    return
                }
                let composed = self.composeFrame(plan: plan,
                                                 recording: recording,
                                                 themeTitle: themeTitle,
                                                 frame: frame,
                                                 sample: sample,
                                                 camera: nextCamera,
                                                 dashboard: dashboard)
                guard let buffer = self.makePixelBuffer(from: composed) else {
                    self.fail("第 \(frame) 帧合成失败")
                    return
                }
                if frame % max(1, plan.fps / 2) == 0 || frame == lastFrame - 1 {
                    self.previewImage = composed
                }
                if !adaptor.append(buffer, withPresentationTime: plan.presentationTime(forFrame: frame)) {
                    self.fail(self.writer?.error?.localizedDescription ?? "写入帧失败")
                    return
                }
                self.progress?.advanceFrame()
                self.frameLoop(plan: plan, recording: recording, baseState: baseState,
                               themeTitle: themeTitle, camera: nextCamera, engine: engine,
                               frame: frame + 1, maxFrames: maxFrames)
            }
        }
    }

    // MARK: - Composition

    private func composeFrame(plan: RoadTestVideoPlan,
                              recording: TelemetryRecording,
                              themeTitle: String,
                              frame: Int,
                              sample: TelemetrySample?,
                              camera: RoadTestMapCamera?,
                              dashboard: UIImage) -> UIImage {
        let layout = RoadTestCompositeLayout()
        let renderer = UIGraphicsImageRenderer(size: layout.canvas.size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Canvas background (letterbox).
            UIColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1).setFill()
            cg.fill(layout.canvas)
            drawMapPanel(in: cg, layout: layout, recording: recording, camera: camera,
                         position: plan.gpsPosition(in: recording, forFrame: frame))
            // Dashboard native frame.
            dashboard.draw(in: layout.dashboardRect)
            drawTitleStrip(layout: layout, themeTitle: themeTitle, recording: recording)
            drawOverlayStrip(layout: layout, plan: plan, frame: frame, sample: sample)
        }
    }

    private func drawMapPanel(in cg: CGContext,
                              layout: RoadTestCompositeLayout,
                              recording: TelemetryRecording,
                              camera: RoadTestMapCamera?,
                              position: (latitude: Double, longitude: Double)?) {
        let panel = layout.mapPanel
        cg.saveGState()
        cg.clip(to: panel)
        if let camera, let map = mapCache[camera.cacheKey] {
            map.draw(in: panel)
        } else {
            // 离线回退：深色网格面板，轨迹照常绘制。
            UIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1).setFill()
            cg.fill(panel)
            UIColor.white.withAlphaComponent(0.07).setStroke()
            cg.setLineWidth(1)
            var x = panel.minX
            while x <= panel.maxX {
                cg.move(to: CGPoint(x: x, y: panel.minY))
                cg.addLine(to: CGPoint(x: x, y: panel.maxY))
                x += 36
            }
            var y = panel.minY
            while y <= panel.maxY {
                cg.move(to: CGPoint(x: panel.minX, y: y))
                cg.addLine(to: CGPoint(x: panel.maxX, y: y))
                y += 36
            }
            cg.strokePath()
            drawText("地图不可用（离线）", at: CGPoint(x: panel.minX + 14, y: panel.maxY - 34),
                     font: .systemFont(ofSize: 15, weight: .medium),
                     color: UIColor.white.withAlphaComponent(0.55))
        }
        if let camera, let track = recording.gpsTrack {
            let size = panel.size
            let points = track.routePolyline.map {
                RoadTestMapFollow.panelPoint(latitude: $0.latitude, longitude: $0.longitude,
                                             camera: camera, panelSize: size)
            }
            if points.count >= 2 {
                UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 0.95).setStroke()
                cg.setLineWidth(4)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.move(to: points[0])
                for p in points.dropFirst() { cg.addLine(to: p) }
                cg.strokePath()
            }
            if let start = points.first {
                drawPin(at: start, color: UIColor(red: 0.18, green: 0.75, blue: 0.44, alpha: 1), in: cg)
            }
            if let end = points.last, points.count > 1 {
                drawPin(at: end, color: UIColor(red: 1.0, green: 0.30, blue: 0.30, alpha: 1), in: cg)
            }
            if let position {
                let marker = RoadTestMapFollow.panelPoint(latitude: position.latitude,
                                                          longitude: position.longitude,
                                                          camera: camera, panelSize: size)
                UIColor.white.setFill()
                cg.fillEllipse(in: CGRect(x: marker.x - 10, y: marker.y - 10, width: 20, height: 20))
                UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1).setFill()
                cg.fillEllipse(in: CGRect(x: marker.x - 6.5, y: marker.y - 6.5, width: 13, height: 13))
            }
        }
        cg.restoreGState()
        // Panel separator.
        UIColor.white.withAlphaComponent(0.14).setFill()
        cg.fill(CGRect(x: panel.maxX - 1, y: 0, width: 1, height: panel.height))
    }

    private func drawPin(at point: CGPoint, color: UIColor, in cg: CGContext) {
        UIColor.white.setFill()
        cg.fillEllipse(in: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14))
        color.setFill()
        cg.fillEllipse(in: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9))
    }

    private func drawTitleStrip(layout: RoadTestCompositeLayout,
                                themeTitle: String,
                                recording: TelemetryRecording) {
        let strip = layout.topLetterbox
        let dateText = DateFormatter.localizedString(from: recording.createdAt,
                                                     dateStyle: .medium, timeStyle: .short)
        drawText("路测合成 · \(themeTitle)", at: CGPoint(x: strip.minX + 22, y: strip.midY - 30),
                 font: .systemFont(ofSize: 26, weight: .bold), color: .white)
        drawText("\(recording.name) · \(dateText)",
                 at: CGPoint(x: strip.minX + 22, y: strip.midY + 4),
                 font: .systemFont(ofSize: 17, weight: .regular),
                 color: UIColor.white.withAlphaComponent(0.6))
    }

    private func drawOverlayStrip(layout: RoadTestCompositeLayout,
                                  plan: RoadTestVideoPlan,
                                  frame: Int,
                                  sample: TelemetrySample?) {
        let strip = layout.overlayStrip
        UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 1).setFill()
        UIBezierPath(rect: strip).fill()
        let overlay = RoadTestOverlayFormatter.format(sample: sample,
                                                      elapsed: plan.time(forFrame: frame),
                                                      duration: plan.duration)
        let y = strip.minY + 18
        drawText(overlay.speedText, at: CGPoint(x: strip.minX + 22, y: y),
                 font: .systemFont(ofSize: 44, weight: .bold), color: .white)
        drawText("档位 \(overlay.gearText)", at: CGPoint(x: strip.minX + 250, y: y + 8),
                 font: .systemFont(ofSize: 30, weight: .semibold),
                 color: UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1))
        drawText("电量 \(overlay.batteryText)", at: CGPoint(x: strip.minX + 420, y: y + 8),
                 font: .systemFont(ofSize: 30, weight: .semibold), color: .white)
        drawText(overlay.elapsedText, at: CGPoint(x: strip.maxX - 190, y: y + 8),
                 font: .monospacedDigitSystemFont(ofSize: 30, weight: .semibold), color: .white)
        // Progress bar.
        let barRect = CGRect(x: strip.minX + 22, y: strip.maxY - 22,
                             width: strip.width - 44, height: 6)
        UIColor.white.withAlphaComponent(0.15).setFill()
        UIBezierPath(roundedRect: barRect, cornerRadius: 3).fill()
        var fill = barRect
        fill.size.width = barRect.width * CGFloat(plan.progress(forFrame: frame))
        UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1).setFill()
        UIBezierPath(roundedRect: fill, cornerRadius: 3).fill()
        drawText(overlay.progressText, at: CGPoint(x: strip.maxX - 190, y: strip.maxY - 52),
                 font: .systemFont(ofSize: 15, weight: .regular),
                 color: UIColor.white.withAlphaComponent(0.55))
    }

    private func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor) {
        (text as NSString).draw(at: point, withAttributes: [
            .font: font,
            .foregroundColor: color
        ])
    }

    private func makePixelBuffer(from image: UIImage) -> CVPixelBuffer? {
        let width = Int(RoadTestCompositeLayout.canvasWidth)
        let height = Int(RoadTestCompositeLayout.canvasHeight)
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                         kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer),
                                      width: width, height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        context.setFillColor(UIColor.black.cgColor)
        context.fill(rect)
        if let cgImage = image.cgImage {
            context.draw(cgImage, in: rect)
        }
        return pixelBuffer
    }

    // MARK: - Finish

    private func finishWriting() {
        guard let writer, let input = writerInput else { return }
        input.markAsFinished()
        let url = writer.outputURL
        writer.finishWriting { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if writer.status == .completed {
                    self.outputURL = url
                    self.isExporting = false
                    self.writer = nil
                    self.writerInput = nil
                    self.adaptor = nil
                    self.outputInfo = try? TourVideoFileProbe.inspect(url: url)
                } else {
                    self.fail(writer.error?.localizedDescription ?? "导出失败")
                }
            }
        }
    }

    private func finishCancelled() {
        writer?.cancelWriting()
        cleanupTempFile()
        writer = nil
        writerInput = nil
        adaptor = nil
        isExporting = false
        errorMessage = nil
    }

    private func fail(_ message: String) {
        writer?.cancelWriting()
        cleanupTempFile()
        writer = nil
        writerInput = nil
        adaptor = nil
        isExporting = false
        errorMessage = message
    }

    func cleanupTempFile() {
        if let tempURL {
            try? FileManager.default.removeItem(at: tempURL)
        }
        tempURL = nil
    }
}

#if DEBUG
/// DEBUG 读回验证：环境变量 `MIOS_ROADTEST_PROBE=60` 时，用合成示例录制 +
/// 内置简约主题真实导出合成视频短片，读回帧率/帧数/分辨率写入
/// Documents/roadtest_probe.json，并抽一帧 PNG 供视觉核查。
@MainActor
enum RoadTestCompositeProbe {
    private static var running = false
    private static var retained: RoadTestCompositeExporter?

    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let spec = env["MIOS_ROADTEST_PROBE"], !spec.isEmpty, !running else { return }
        running = true
        let fps = Int(spec) ?? TourVideoFPS.defaultValue.rawValue
        Task { @MainActor in
            await runOne(fps: fps)
            running = false
        }
    }

    private static func runOne(fps: Int) async {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        guard let themeURL = AppModel.effectiveBuiltinThemeURL(for: .minimal),
              let themeData = try? Data(contentsOf: themeURL) else {
            writeResult(["fps": fps, "passed": false, "error": "内置主题不可用"], docs: docs)
            return
        }
        let recording = SyntheticTelemetryRecording.make()
        let frames = fps * 3
        let exporter = RoadTestCompositeExporter()
        retained = exporter
        exporter.export(recording: recording,
                        themeData: themeData,
                        themeTitle: "简约 · pure_minimal",
                        fps: fps,
                        maxFrames: frames)
        let start = Date()
        while exporter.isExporting, Date().timeIntervalSince(start) < 240 {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let exportSeconds = Date().timeIntervalSince(start)
        guard let url = exporter.outputURL else {
            writeResult(["fps": fps, "passed": false, "error": exporter.errorMessage ?? "导出失败"], docs: docs)
            retained = nil
            return
        }
        do {
            let info = try TourVideoFileProbe.inspect(url: url)
            let fpsMatched = abs(Double(info.nominalFrameRate) - Double(fps)) < 1.0
            let countMatched = info.frameCount == frames
            let sizeMatched = Int(info.naturalWidth) == 1280 && Int(info.naturalHeight) == 720
            let result: [String: Any] = [
                "fps": fps,
                "expectedFrames": frames,
                "nominalFrameRate": Double(info.nominalFrameRate),
                "frameCount": info.frameCount,
                "durationSeconds": info.durationSeconds,
                "width": info.naturalWidth,
                "height": info.naturalHeight,
                "fpsMatched": fpsMatched,
                "countMatched": countMatched,
                "sizeMatched": sizeMatched,
                "fileBytes": (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0,
                "exportSeconds": exportSeconds,
                "passed": fpsMatched && countMatched && sizeMatched,
            ]
            writeResult(result, docs: docs)
            let kept = docs.appendingPathComponent("roadtest_probe.mp4")
            try? fm.removeItem(at: kept)
            try? fm.copyItem(at: url, to: kept)
            // Extract a mid frame for visual evidence.
            let asset = AVURLAsset(url: kept)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            let time = CMTime(seconds: 1.5, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: time, actualTime: nil) {
                let png = UIImage(cgImage: cg).pngData()
                try? png?.write(to: docs.appendingPathComponent("roadtest_probe_frame.png"))
            }
        } catch {
            writeResult(["fps": fps, "passed": false, "error": error.localizedDescription], docs: docs)
        }
        exporter.cleanupTempFile()
        retained = nil
    }

    private static func writeResult(_ result: [String: Any], docs: URL) {
        let url = docs.appendingPathComponent("roadtest_probe.json")
        if let data = try? JSONSerialization.data(withJSONObject: result,
                                                  options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
#endif
