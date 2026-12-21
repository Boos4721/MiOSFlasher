import Foundation
import AVFoundation
import MapKit
import UIKit
import ImageIO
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
    private var cancelFlag: CompositeCancelFlag?
    private var composer: CompositeFrameComposer?
    private var mapCache: [String: UIImage] = [:]
    private var snapshotter: MKMapSnapshotter?
    // 分段计时（秒累计）：JS 往返 / PNG 解码 / 合成 / 像素缓冲 / 编码等待。
    private(set) var stageSeconds: [String: Double] = [:]
    private func addStage(_ key: String, _ seconds: Double) {
        stageSeconds[key, default: 0] += seconds
    }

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
        cancelFlag?.set()
        progress?.cancel()
        snapshotter?.cancel()
    }

    /// 导出合成视频。`maxFrames` 仅用于 DEBUG 读回验证（导出短片段）。
    /// `includeDataPage` 为 true 时在片尾追加静态数据图表页（build47 路测看板）。
    func export(recording: TelemetryRecording,
                themeData: Data,
                themeTitle: String,
                fps: Int = TourVideoFPS.defaultValue.rawValue,
                includeDataPage: Bool = false,
                maxFrames: Int? = nil) {
        guard !isExporting else { return }
        let plan: RoadTestVideoPlan
        do {
            plan = try RoadTestVideoPlan(recording: recording, fps: fps,
                                         includeDataPage: includeDataPage)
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
                let _ms0 = CFAbsoluteTimeGetCurrent()
                await self.prepareMapSnapshots(recording: recording, plan: plan)
                self.addStage("mapSnapshots", CFAbsoluteTimeGetCurrent() - _ms0)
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
        for frame in 0..<plan.recordingFrameCount {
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
                    AVVideoExpectedSourceFrameRateKey: plan.fps,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(RoadTestCompositeLayout.canvasWidth),
                kCVPixelBufferHeightKey as String: Int(RoadTestCompositeLayout.canvasHeight),
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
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
            let cancelFlag = CompositeCancelFlag()
            self.cancelFlag = cancelFlag
            let composer = CompositeFrameComposer(input: input, adaptor: adaptor, cancelFlag: cancelFlag)
            self.composer = composer
            engine.resetCaptureSession { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.cancelled else { return }
                    await self.runPipeline(plan: plan,
                                           recording: recording,
                                           baseState: baseState,
                                           themeTitle: themeTitle,
                                           maxFrames: maxFrames,
                                           engine: engine,
                                           composer: composer)
                }
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    // MARK: - Fast pipeline (build41)
    //
    // 旧流水线逐帧串行：JS 往返 + PNG 编码（约 14.5ms/帧）+ 全帧重绘合成
    // （约 24.5ms/帧）+ 每帧新建像素缓冲再整图拷贝（约 17.3ms/帧），
    // 180 帧约 13 秒。新流水线：
    // - JS 批量渲染（10 帧/往返），返回原始 RGBA 像素，像素未变帧只回标记；
    // - 静态层（背景/地图面板/轨迹/标题条/叠加条底）按相机分段预渲染一次；
    // - 合成直接写入 adaptor 像素缓冲池，文字渲染按字符串缓存；
    // - JS 渲染（主线程）与合成/编码（后台队列）以一批为单位重叠流水。

    struct FrameJob {
        let index: Int
        let telemetryJSON: String
        let optionsJSON: String
        let staticLayer: CGImage
        let position: (latitude: Double, longitude: Double)?
        let camera: RoadTestMapCamera?
        let overlay: RoadTestOverlay
        let progressFraction: Double
        let presentationTime: CMTime
        let isPreviewFrame: Bool
    }

    private func runPipeline(plan: RoadTestVideoPlan,
                             recording: TelemetryRecording,
                             baseState: ThemeSimulatorState,
                             themeTitle: String,
                             maxFrames: Int?,
                             engine: ThemeSimulatorEngine,
                             composer: CompositeFrameComposer) async {
        // maxFrames 只截断录制段（DEBUG 短片验证）；数据页帧在录制段之后单独追加。
        let recordingFrames = maxFrames.map { min(plan.recordingFrameCount, max(1, $0)) } ?? plan.recordingFrameCount
        let totalFrames = recordingFrames
        let batchSize = 10
        var camera = recording.gpsTrack.flatMap { RoadTestMapFollow.initialCamera(for: $0) }
        var staticCache: [String: CGImage] = [:]

        func staticLayer(for camera: RoadTestMapCamera?) -> CGImage {
            let key = camera?.cacheKey ?? "no-camera"
            if let cached = staticCache[key] { return cached }
            let layer = buildStaticLayer(recording: recording, camera: camera, themeTitle: themeTitle)
            staticCache[key] = layer
            return layer
        }

        func makeJobs(from start: Int) -> [FrameJob] {
            let end = min(start + batchSize, totalFrames)
            var jobs: [FrameJob] = []
            jobs.reserveCapacity(max(0, end - start))
            for frame in start..<end {
                let sample = plan.sample(in: recording, forFrame: frame)
                let state = sample.map { TelemetryReplayInterpolator.state(from: $0, base: baseState) } ?? baseState
                let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(state)
                if let pos = plan.gpsPosition(in: recording, forFrame: frame), let cam = camera {
                    camera = RoadTestMapFollow.updatedCamera(current: cam,
                                                             latitude: pos.latitude,
                                                             longitude: pos.longitude)
                }
                jobs.append(FrameJob(
                    index: frame,
                    telemetryJSON: telemetryJSON,
                    optionsJSON: optionsJSON,
                    staticLayer: staticLayer(for: camera),
                    position: plan.gpsPosition(in: recording, forFrame: frame),
                    camera: camera,
                    overlay: RoadTestOverlayFormatter.format(sample: sample,
                                                             elapsed: plan.time(forFrame: frame),
                                                             duration: plan.recordingDuration),
                    progressFraction: recordingFrames > 0
                        ? Double(frame) / Double(recordingFrames) : 0,
                    presentationTime: plan.presentationTime(forFrame: frame),
                    isPreviewFrame: frame % max(1, plan.fps / 2) == 0 || frame == totalFrames - 1))
            }
            return jobs
        }

        func fetchBatch(from start: Int) async -> (jobs: [FrameJob], payloads: [String?]?) {
            let jobs = makeJobs(from: start)
            let js0 = CFAbsoluteTimeGetCurrent()
            let payloads: [String?]? = await withCheckedContinuation { continuation in
                engine.captureSessionBatch(telemetryJSONs: jobs.map(\.telemetryJSON),
                                           optionsJSONs: jobs.map(\.optionsJSON),
                                           dt: plan.frameInterval) { result in
                    continuation.resume(returning: result)
                }
            }
            addStage("jsBatch", CFAbsoluteTimeGetCurrent() - js0)
            return (jobs, payloads)
        }

        var start = 0
        var pendingFetch: Task<(jobs: [FrameJob], payloads: [String?]?), Never>?
        while start < totalFrames {
            if cancelled {
                finishCancelled()
                return
            }
            let fetchTask = pendingFetch ?? Task { await fetchBatch(from: start) }
            pendingFetch = nil
            let batch = await fetchTask.value
            guard let payloads = batch.payloads else {
                fail("第 \(start) 帧起仪表批量渲染失败")
                return
            }
            let nextStart = start + batch.jobs.count
            if nextStart < totalFrames, !cancelled {
                pendingFetch = Task { await fetchBatch(from: nextStart) }
            }
            let outcome = await composer.compose(jobs: batch.jobs, payloads: payloads)
            addStage("compose", outcome.composeSeconds)
            addStage("pixelDecode", outcome.decodeSeconds)
            addStage("appendWait", outcome.appendWaitSeconds)
            switch outcome.status {
            case .success:
                for _ in batch.jobs { progress?.advanceFrame() }
                if let preview = outcome.preview {
                    previewImage = preview
                }
            case .cancelled:
                finishCancelled()
                return
            case .failure(let message):
                fail(message)
                return
            }
            start = nextStart
        }
        if plan.includeDataPage {
            if cancelled {
                finishCancelled()
                return
            }
            let summary = RoadTestAnalytics.summary(for: recording)
            let dataPage = RoadTestDataPageRenderer.render(summary: summary, themeTitle: themeTitle)
            guard let dataPageImage = dataPage.cgImage else {
                fail("数据图表页渲染失败")
                return
            }
            let outcome = await composer.appendStatic(image: dataPageImage,
                                                      frameCount: plan.dataPageFrameCount,
                                                      startFrame: recordingFrames,
                                                      fps: plan.fps)
            addStage("dataPage", outcome.composeSeconds)
            addStage("appendWait", outcome.appendWaitSeconds)
            switch outcome.status {
            case .success:
                for _ in 0..<plan.dataPageFrameCount { progress?.advanceFrame() }
                previewImage = dataPage
            case .cancelled:
                finishCancelled()
                return
            case .failure(let message):
                fail(message)
                return
            }
        }
        finishWriting()
    }

    /// 静态层：背景 + 地图面板（底图/网格/轨迹/起终点/分隔线）+ 标题条 +
    /// 叠加条底与进度轨。按相机分段缓存，逐帧只叠加仪表、标记与动态文字。
    private func buildStaticLayer(recording: TelemetryRecording,
                                  camera: RoadTestMapCamera?,
                                  themeTitle: String) -> CGImage {
        let layout = RoadTestCompositeLayout()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: layout.canvas.size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            UIColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1).setFill()
            cg.fill(layout.canvas)
            drawMapPanelStatic(in: cg, layout: layout, recording: recording, camera: camera)
            drawTitleStrip(layout: layout, themeTitle: themeTitle, recording: recording)
            // Overlay strip background + progress track.
            let strip = layout.overlayStrip
            UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 1).setFill()
            UIBezierPath(rect: strip).fill()
            let barRect = CGRect(x: strip.minX + 22, y: strip.maxY - 22,
                                 width: strip.width - 44, height: 6)
            UIColor.white.withAlphaComponent(0.15).setFill()
            UIBezierPath(roundedRect: barRect, cornerRadius: 3).fill()
        }
        return image.cgImage!
    }

    private func drawMapPanelStatic(in cg: CGContext,
                                    layout: RoadTestCompositeLayout,
                                    recording: TelemetryRecording,
                                    camera: RoadTestMapCamera?) {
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

    private func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor) {
        (text as NSString).draw(at: point, withAttributes: [
            .font: font,
            .foregroundColor: color
        ])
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
                    self.composer = nil
                    self.cancelFlag = nil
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
        composer = nil
        cancelFlag = nil
        isExporting = false
        errorMessage = nil
    }

    private func fail(_ message: String) {
        cancelFlag?.set()
        writer?.cancelWriting()
        cleanupTempFile()
        writer = nil
        writerInput = nil
        adaptor = nil
        composer = nil
        cancelFlag = nil
        isExporting = false
        errorMessage = message
    }

    func fetchJSTimings() async -> String? {
        guard let engine else { return nil }
        return await withCheckedContinuation { continuation in
            engine.captureTimings { continuation.resume(returning: $0) }
        }
    }

    func cleanupTempFile() {
        if let tempURL {
            try? FileManager.default.removeItem(at: tempURL)
        }
        tempURL = nil
    }
}


// MARK: - Frame composer (build41)

/// 跨线程取消标志（主线程置位、合成队列读取）。
final class CompositeCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }
    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// 后台合成器：在独立串行队列上把仪表帧 + 静态层 + 动态叠加直接绘制进
/// adaptor 的像素缓冲池并追加到写入器，与主线程 JS 批量渲染重叠流水。
final class CompositeFrameComposer: @unchecked Sendable {
    struct Outcome {
        enum Status {
            case success
            case cancelled
            case failure(String)
        }
        let status: Status
        let preview: UIImage?
        let composeSeconds: Double
        let decodeSeconds: Double
        let appendWaitSeconds: Double
    }

    private let queue = DispatchQueue(label: "com.mios.flasher.composite-compose", qos: .userInitiated)
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let cancelFlag: CompositeCancelFlag
    private let layout = RoadTestCompositeLayout()
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let ciContext = CIContext()
    private var lastDashboard: CGImage?
    private var dashboardContext: CGContext?
    private var dashboardStorage: Data?
    private var textCache: [String: CGImage] = [:]

    init(input: AVAssetWriterInput,
         adaptor: AVAssetWriterInputPixelBufferAdaptor,
         cancelFlag: CompositeCancelFlag) {
        self.input = input
        self.adaptor = adaptor
        self.cancelFlag = cancelFlag
    }

    func compose(jobs: [RoadTestCompositeExporter.FrameJob],
                 payloads: [String?]) async -> Outcome {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.composeBatch(jobs: jobs, payloads: payloads))
            }
        }
    }

    /// 追加静态帧段（片尾数据图表页）：同一张图按 fps 重复写入，
    /// 呈现时间从 `startFrame` 起严格递增。
    func appendStatic(image: CGImage, frameCount: Int, startFrame: Int, fps: Int) async -> Outcome {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.appendStaticFrames(image: image,
                                                                       frameCount: frameCount,
                                                                       startFrame: startFrame,
                                                                       fps: fps))
            }
        }
    }

    private func appendStaticFrames(image: CGImage, frameCount: Int,
                                    startFrame: Int, fps: Int) -> Outcome {
        let started = CFAbsoluteTimeGetCurrent()
        var appendWaitSeconds = 0.0
        let preview = UIImage(cgImage: image)
        for offset in 0..<frameCount {
            if cancelFlag.isSet {
                return Outcome(status: .cancelled, preview: preview,
                               composeSeconds: CFAbsoluteTimeGetCurrent() - started,
                               decodeSeconds: 0, appendWaitSeconds: appendWaitSeconds)
            }
            guard let buffer = makeBuffer() else {
                return Outcome(status: .failure("数据图表页第 \(offset) 帧像素缓冲创建失败"),
                               preview: preview,
                               composeSeconds: CFAbsoluteTimeGetCurrent() - started,
                               decodeSeconds: 0, appendWaitSeconds: appendWaitSeconds)
            }
            drawStatic(image: image, into: buffer)
            let w0 = CFAbsoluteTimeGetCurrent()
            while !input.isReadyForMoreMediaData {
                if cancelFlag.isSet {
                    return Outcome(status: .cancelled, preview: preview,
                                   composeSeconds: CFAbsoluteTimeGetCurrent() - started,
                                   decodeSeconds: 0,
                                   appendWaitSeconds: appendWaitSeconds + CFAbsoluteTimeGetCurrent() - w0)
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            appendWaitSeconds += CFAbsoluteTimeGetCurrent() - w0
            let presentationTime = CMTime(value: CMTimeValue(startFrame + offset),
                                          timescale: CMTimeScale(max(1, fps)))
            if !adaptor.append(buffer, withPresentationTime: presentationTime) {
                return Outcome(status: .failure("数据图表页第 \(offset) 帧写入失败"),
                               preview: preview,
                               composeSeconds: CFAbsoluteTimeGetCurrent() - started,
                               decodeSeconds: 0, appendWaitSeconds: appendWaitSeconds)
            }
        }
        return Outcome(status: .success, preview: preview,
                       composeSeconds: CFAbsoluteTimeGetCurrent() - started,
                       decodeSeconds: 0, appendWaitSeconds: appendWaitSeconds)
    }

    private func drawStatic(image: CGImage, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = Int(RoadTestCompositeLayout.canvasWidth)
        let height = Int(RoadTestCompositeLayout.canvasHeight)
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                      width: width, height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        context.interpolationQuality = .none
        context.draw(image, in: layout.canvas)
    }

    private func composeBatch(jobs: [RoadTestCompositeExporter.FrameJob],
                              payloads: [String?]) -> Outcome {
        var composeSeconds = 0.0
        var decodeSeconds = 0.0
        var appendWaitSeconds = 0.0
        var preview: UIImage?
        for (job, payload) in zip(jobs, payloads) {
            if cancelFlag.isSet {
                return Outcome(status: .cancelled, preview: preview,
                               composeSeconds: composeSeconds, decodeSeconds: decodeSeconds,
                               appendWaitSeconds: appendWaitSeconds)
            }
            let d0 = CFAbsoluteTimeGetCurrent()
            let dashboard: CGImage?
            if let payload {
                dashboard = applyDashboardDiff(payload)
            } else {
                dashboard = lastDashboard
            }
            decodeSeconds += CFAbsoluteTimeGetCurrent() - d0
            guard let dashboard else {
                return Outcome(status: .failure("第 \(job.index) 帧仪表像素解码失败"), preview: preview,
                               composeSeconds: composeSeconds, decodeSeconds: decodeSeconds,
                               appendWaitSeconds: appendWaitSeconds)
            }
            let c0 = CFAbsoluteTimeGetCurrent()
            guard let buffer = makeBuffer() else {
                return Outcome(status: .failure("第 \(job.index) 帧像素缓冲创建失败"), preview: preview,
                               composeSeconds: composeSeconds, decodeSeconds: decodeSeconds,
                               appendWaitSeconds: appendWaitSeconds)
            }
            drawFrame(job: job, dashboard: dashboard, into: buffer)
            composeSeconds += CFAbsoluteTimeGetCurrent() - c0
            if job.isPreviewFrame {
                preview = previewImage(from: buffer)
            }
            let w0 = CFAbsoluteTimeGetCurrent()
            while !input.isReadyForMoreMediaData {
                if cancelFlag.isSet {
                    return Outcome(status: .cancelled, preview: preview,
                                   composeSeconds: composeSeconds, decodeSeconds: decodeSeconds,
                                   appendWaitSeconds: appendWaitSeconds + CFAbsoluteTimeGetCurrent() - w0)
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            appendWaitSeconds += CFAbsoluteTimeGetCurrent() - w0
            if !adaptor.append(buffer, withPresentationTime: job.presentationTime) {
                return Outcome(status: .failure("第 \(job.index) 帧写入失败"), preview: preview,
                               composeSeconds: composeSeconds, decodeSeconds: decodeSeconds,
                               appendWaitSeconds: appendWaitSeconds)
            }
        }
        return Outcome(status: .success, preview: preview,
                       composeSeconds: composeSeconds, decodeSeconds: decodeSeconds,
                       appendWaitSeconds: appendWaitSeconds)
    }

    private func makeBuffer() -> CVPixelBuffer? {
        if let pool = adaptor.pixelBufferPool {
            var buffer: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
               let buffer {
                return buffer
            }
        }
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(kCFAllocatorDefault,
                                         Int(RoadTestCompositeLayout.canvasWidth),
                                         Int(RoadTestCompositeLayout.canvasHeight),
                                         kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary, &buffer)
        return status == kCVReturnSuccess ? buffer : nil
    }

    /// CGContext 坐标（左下原点）下把左上原点的矩形翻转。
    private func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX,
               y: layout.canvas.height - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    private func drawFrame(job: RoadTestCompositeExporter.FrameJob,
                           dashboard: CGImage,
                           into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = Int(RoadTestCompositeLayout.canvasWidth)
        let height = Int(RoadTestCompositeLayout.canvasHeight)
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                      width: width, height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        context.interpolationQuality = .none
        context.draw(job.staticLayer, in: layout.canvas)
        context.draw(dashboard, in: flipped(layout.dashboardRect))
        drawMarker(job: job, in: context)
        drawOverlay(job: job, in: context)
    }

    private func drawMarker(job: RoadTestCompositeExporter.FrameJob, in context: CGContext) {
        guard let position = job.position, let camera = job.camera else { return }
        let marker = RoadTestMapFollow.panelPoint(latitude: position.latitude,
                                                  longitude: position.longitude,
                                                  camera: camera,
                                                  panelSize: layout.mapPanel.size)
        context.saveGState()
        context.clip(to: flipped(layout.mapPanel))
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: flipped(CGRect(x: marker.x - 10, y: marker.y - 10, width: 20, height: 20)))
        context.setFillColor(UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1).cgColor)
        context.fillEllipse(in: flipped(CGRect(x: marker.x - 6.5, y: marker.y - 6.5, width: 13, height: 13)))
        context.restoreGState()
    }

    private func drawOverlay(job: RoadTestCompositeExporter.FrameJob, in context: CGContext) {
        let strip = layout.overlayStrip
        let overlay = job.overlay
        let y = strip.minY + 18
        drawCachedText(overlay.speedText, at: CGPoint(x: strip.minX + 22, y: y),
                       font: .systemFont(ofSize: 44, weight: .bold), color: .white, in: context)
        drawCachedText("档位 \(overlay.gearText)", at: CGPoint(x: strip.minX + 250, y: y + 8),
                       font: .systemFont(ofSize: 30, weight: .semibold),
                       color: UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1), in: context)
        drawCachedText("电量 \(overlay.batteryText)", at: CGPoint(x: strip.minX + 420, y: y + 8),
                       font: .systemFont(ofSize: 30, weight: .semibold), color: .white, in: context)
        drawCachedText(overlay.elapsedText, at: CGPoint(x: strip.maxX - 190, y: y + 8),
                       font: .monospacedDigitSystemFont(ofSize: 30, weight: .semibold), color: .white, in: context)
        // Progress fill (track is in the static layer).
        let barRect = CGRect(x: strip.minX + 22, y: strip.maxY - 22,
                             width: strip.width - 44, height: 6)
        var fill = barRect
        fill.size.width = barRect.width * CGFloat(job.progressFraction)
        if fill.width > 0 {
            context.setFillColor(UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1).cgColor)
            context.addPath(CGPath(roundedRect: flipped(fill), cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.fillPath()
        }
        drawCachedText(overlay.progressText, at: CGPoint(x: strip.maxX - 190, y: strip.maxY - 52),
                       font: .systemFont(ofSize: 15, weight: .regular),
                       color: UIColor.white.withAlphaComponent(0.55), in: context)
    }

    private func drawCachedText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor, in context: CGContext) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(text)|\(font.fontName)|\(font.pointSize)|\(r),\(g),\(b),\(a)"
        let image: CGImage
        if let cached = textCache[key] {
            image = cached
        } else {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = (text as NSString).size(withAttributes: attributes)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: ceil(size.width), height: ceil(size.height)), format: format)
            let rendered = renderer.image { _ in
                (text as NSString).draw(at: .zero, withAttributes: attributes)
            }
            guard let cg = rendered.cgImage else { return }
            if textCache.count > 512 { textCache.removeAll() }
            textCache[key] = cg
            image = cg
        }
        let rect = CGRect(x: point.x, y: point.y,
                          width: CGFloat(image.width), height: CGFloat(image.height))
        context.draw(image, in: flipped(rect))
    }

    private func previewImage(from buffer: CVPixelBuffer) -> UIImage? {
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let cg = ciContext.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 应用 JS 差分区域（"x,y,w,h,base64png"）到持久仪表缓冲，返回整帧快照。
    private func applyDashboardDiff(_ payload: String) -> CGImage? {
        let parts = payload.split(separator: ",", maxSplits: 4, omittingEmptySubsequences: false)
        guard parts.count == 5,
              let x = Int(parts[0]), let y = Int(parts[1]),
              let w = Int(parts[2]), let h = Int(parts[3]),
              w > 0, h > 0,
              let pngData = Data(base64Encoded: String(parts[4])),
              let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let region = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if dashboardContext == nil {
            var storage = Data(count: 854 * 480 * 4)
            let context = storage.withUnsafeMutableBytes { raw -> CGContext? in
                CGContext(data: raw.baseAddress,
                          width: 854, height: 480,
                          bitsPerComponent: 8,
                          bytesPerRow: 854 * 4,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            }
            guard let context else { return nil }
            context.interpolationQuality = .none
            dashboardStorage = storage
            dashboardContext = context
        }
        guard let context = dashboardContext else { return nil }
        let rect = CGRect(x: x, y: 480 - y - h, width: w, height: h)
        context.draw(region, in: rect)
        lastDashboard = context.makeImage()
        return lastDashboard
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
        // build44 起不再内置主题：探针优先用内置（若有），否则用测试注入到
        // Documents 的 roadtest_probe_theme.ntm（干净检出下探针仍可运行）。
        let injectedTheme = docs.appendingPathComponent("roadtest_probe_theme.ntm")
        let themeData = AppModel.effectiveBuiltinThemeURL(for: .eva).flatMap { try? Data(contentsOf: $0) }
            ?? (try? Data(contentsOf: injectedTheme))
        guard let themeData else {
            writeResult(["fps": fps, "passed": false, "error": "无可用主题（内置缺失且 Documents/roadtest_probe_theme.ntm 不存在）"], docs: docs)
            return
        }
        let recording = SyntheticTelemetryRecording.make()
        let seconds = Int(ProcessInfo.processInfo.environment["MIOS_ROADTEST_PROBE_SECONDS"] ?? "") ?? 3
        let frames = fps * seconds
        let exporter = RoadTestCompositeExporter()
        retained = exporter
        exporter.export(recording: recording,
                        themeData: themeData,
                        themeTitle: "简约 · pure_minimal",
                        fps: fps,
                        includeDataPage: true,
                        maxFrames: frames)
        let start = Date()
        while exporter.isExporting, Date().timeIntervalSince(start) < 240 {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let exportSeconds = Date().timeIntervalSince(start)
        guard let url = exporter.outputURL else {
            writeResult(["fps": fps, "passed": false,
                         "error": exporter.errorMessage ?? "导出失败",
                         "exportSeconds": exportSeconds,
                         "completedFrames": exporter.progress?.completedFrames ?? -1,
                         "stageSeconds": exporter.stageSeconds], docs: docs)
            retained = nil
            return
        }
        do {
            let info = try TourVideoFileProbe.inspect(url: url)
            let fpsMatched = abs(Double(info.nominalFrameRate) - Double(fps)) < 1.0
            // 数据页默认 4 秒：总帧数 = 录制短片帧数 + 数据页帧数。
            let dataPageFrames = fps * Int(RoadTestVideoPlan.defaultDataPageDuration)
            let expectedFrames = frames + dataPageFrames
            let countMatched = info.frameCount == expectedFrames
            let sizeMatched = Int(info.naturalWidth) == 1280 && Int(info.naturalHeight) == 720
            var result: [String: Any] = [
                "fps": fps,
                "expectedFrames": expectedFrames,
                "recordingFrames": frames,
                "dataPageIncluded": true,
                "dataPageFrames": dataPageFrames,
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
            result["stageSeconds"] = exporter.stageSeconds
            result["probeSeconds"] = seconds
            if let jsTimings = await exporter.fetchJSTimings() {
                result["jsTimings"] = jsTimings
            }
            writeResult(result, docs: docs)
            let kept = docs.appendingPathComponent("roadtest_probe.mp4")
            try? fm.removeItem(at: kept)
            try? fm.copyItem(at: url, to: kept)
            // Extract a mid frame and a data-page frame for visual evidence.
            let asset = AVURLAsset(url: kept)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            let time = CMTime(seconds: 1.5, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: time, actualTime: nil) {
                let png = UIImage(cgImage: cg).pngData()
                try? png?.write(to: docs.appendingPathComponent("roadtest_probe_frame.png"))
            }
            let dataPageTime = CMTime(seconds: Double(seconds) + 2, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: dataPageTime, actualTime: nil) {
                let png = UIImage(cgImage: cg).pngData()
                try? png?.write(to: docs.appendingPathComponent("roadtest_probe_datapage.png"))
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
