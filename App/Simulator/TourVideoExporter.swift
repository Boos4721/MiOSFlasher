import Foundation
import AVFoundation
import UIKit
import MiOSFlasherCore

/// F7 演示视频 MP4 导出：固定 dt 步进（与 captureFrame 同一确定性路径），AVAssetWriter H.264 854×480 @ 所选帧率（30/60，默认 60），可选烧录场景字幕，支持取消与…
@MainActor
final class TourVideoExporter: ObservableObject {
    /// 共享实例（build72）：关闭导出面板不再取消，导出在后台继续；
    /// 重新打开面板看到同一进度/结果，完成时发本地通知。
    static let shared = TourVideoExporter()

    /// 上次导出被系统回收/杀进程中断的留痕（旧 WK 管线回退时使用）。
    @Published private(set) var interruptedCheckpoint: String?
    /// Native checkpoint available for resume (build72).
    @Published private(set) var checkpointSummary: TourExportCheckpoint?
    @Published private(set) var checkpointDiskBytes = 0
    @Published private(set) var isCheckpointPaused = false
    var pauseRequested = false
    var usingNativePipeline = false
    var sessionStartFrames = 0
    private static let checkpointKey = "mios.tourExport.checkpoint"
    private var checkpointTitle: String?
    private var checkpointTotalFrames = 0
    @Published private(set) var progress: TourExportProgress?
    @Published private(set) var isExporting = false
    @Published private(set) var outputURL: URL?
    @Published private(set) var errorMessage: String?
    /// 导出速度/剩余（build59）：帧/秒与预计剩余秒，进度卡与灵动岛共用。
    @Published private(set) var framesPerSecond: Double = 0
    @Published private(set) var estimatedRemainingSeconds: Double?
    private var exportStartedAt: Date?
    private var dashboardStorage: Data?
    private var dashboardContext: CGContext?
    private var lastDashboard: CGImage?
    private var captionCache: [String: CGImage] = [:]
    /// 批量渲染帧数（build59）：一次 JS 往返 30 帧，差分区域回传，未变帧复用；下一批预取与当前批编码并行。
    static let batchSize = 30

    private var engine: ThemeSimulatorEngine?
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var cancelled = false
    private var tempURL: URL?

    init() {
        if let saved = UserDefaults.standard.string(forKey: Self.checkpointKey), !saved.isEmpty {
            interruptedCheckpoint = saved
        }
        refreshCheckpointSummary()
    }

    func refreshCheckpointSummary() {
        if let loaded = TourExportCheckpointStore.loadLatest() {
            checkpointSummary = loaded.checkpoint
            checkpointDiskBytes = TourExportCheckpointStore.diskBytes(in: loaded.directory)
            interruptedCheckpoint = nil
        } else {
            checkpointSummary = nil
            checkpointDiskBytes = 0
        }
    }

    func deleteCheckpoint() {
        guard !isExporting else { return }
        TourExportCheckpointStore.deleteAll()
        checkpointSummary = nil
        checkpointDiskBytes = 0
        isCheckpointPaused = false
        clearCheckpoint()
    }

    /// Pause native export at the next batch, keeping committed segments.
    func requestPauseAtCheckpoint() {
        guard isExporting, usingNativePipeline else { return }
        pauseRequested = true
    }

    private func saveCheckpoint(completed: Int) {
        guard let checkpointTitle else { return }
        let text = "上次演示视频导出（\(checkpointTitle)）在 \(completed)/\(checkpointTotalFrames) 帧时被系统中断，未生成完整视频，请重新导出；切后台时保持充电可提高后台完成概率。"
        UserDefaults.standard.set(text, forKey: Self.checkpointKey)
    }

    private func clearCheckpoint() {
        checkpointTitle = nil
        interruptedCheckpoint = nil
        UserDefaults.standard.removeObject(forKey: Self.checkpointKey)
    }

    #if DEBUG
    /// 仅 DEBUG 截图演示：直接展示导出完成状态（不实际编码视频）。
    func applyDemoOutput(url: URL) {
        outputURL = url
        isExporting = false
        errorMessage = nil
    }
    #endif

    func cancel() {
        cancelled = true
        pauseRequested = false
        progress?.cancel()
    }

    /// Export the scripted preview tour. Native segmented pipeline is the
    /// primary path (background-capable, checkpointed); the WKWebView path
    /// below is only a fallback when native rendering fails before the
    /// first segment commits. `fps`贯穿全程：dt = 1/fps。
    func export(themeData: Data,
                themeTitle: String,
                includeCaptions: Bool,
                fps: Int = TourVideoPlan.fps,
                startAtScene: PreviewTourScene? = nil,
                maxFrames: Int? = nil,
                baseState: ThemeSimulatorState? = nil,
                presetName: String? = nil) {
        guard !isExporting else { return }
        // Starting a new export explicitly discards any old checkpoint.
        TourExportCheckpointStore.deleteAll()
        checkpointSummary = nil
        checkpointDiskBytes = 0
        beginExportSession(title: themeTitle, presetName: presetName)
        runWithContinuedTask(subtitle: themeTitle) { [weak self] in
            guard let self else { return false }
            return await self.runNativeExport(themeData: themeData,
                                              themeTitle: themeTitle,
                                              includeCaptions: includeCaptions,
                                              fps: fps,
                                              startAtScene: startAtScene,
                                              maxFrames: maxFrames,
                                              baseState: baseState,
                                              presetName: presetName)
        }
    }

    /// Resume the on-disk checkpoint from the export panel (user action, so
    /// iOS 26 continued processing may take it over).
    func resumeCheckpoint() {
        guard !isExporting, checkpointSummary != nil else { return }
        beginExportSession(title: checkpointSummary?.themeTitle ?? "演示视频",
                           presetName: checkpointSummary?.presetName)
        runWithContinuedTask(subtitle: checkpointSummary?.themeTitle ?? "演示视频") { [weak self] in
            guard let self else { return false }
            return await self.runNativeResume()
        }
    }

    /// BGProcessingTask wake after the process was killed: resume the
    /// checkpoint without a continued-processing submission (that API
    /// requires a foreground user action). Returns true if work started.
    func resumeCheckpointForBackgroundWake() async -> Bool {
        refreshCheckpointSummary()
        guard !isExporting, checkpointSummary != nil else { return false }
        beginExportSession(title: checkpointSummary?.themeTitle ?? "演示视频",
                           presetName: checkpointSummary?.presetName)
        Task { @MainActor [weak self] in
            _ = await self?.runNativeResume()
        }
        return true
    }

    func beginExportSession(title: String, presetName: String?) {
        isExporting = true
        isCheckpointPaused = false
        interruptedCheckpoint = nil
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundContinuationManager.shared.requestNotificationAuthorizationIfNeeded()
        cancelled = false
        pauseRequested = false
        usingNativePipeline = true
        sessionStartFrames = 0
        framesPerSecond = 0
        estimatedRemainingSeconds = nil
        exportStartedAt = Date()
        dashboardStorage = nil; dashboardContext = nil; lastDashboard = nil
        captionCache = [:]
        FlashLiveActivityController.shared.start(
            title: "导出演示视频", stage: "加载主题", progress: 0,
            detail: presetName.map { "\(title) · 预设「\($0)」" } ?? title)
        cleanupTempFile()
        outputURL = nil
        errorMessage = nil
    }

    /// iOS 26 continued processing when available; otherwise (or on any
    /// submit failure) run immediately on the checkpoint pipeline.
    func runWithContinuedTask(subtitle: String,
                              work: @escaping () async -> Bool) {
        let submitted = ContinuedProcessingCoordinator.shared.start(
            title: "导出演示视频", subtitle: subtitle,
            onStart: {
                Task { @MainActor in
                    let success = await work()
                    ContinuedProcessingCoordinator.shared.finish(success: success)
                }
            },
            onExpire: { [weak self] in
                self?.requestPauseAtCheckpoint()
            })
        if !submitted {
            Task { @MainActor in
                _ = await work()
            }
        }
    }

    /// Legacy WKWebView pipeline, kept as fallback only.
    func exportLegacy(themeData: Data,
                      themeTitle: String,
                      includeCaptions: Bool,
                      fps: Int,
                      startAtScene: PreviewTourScene?,
                      maxFrames: Int?,
                      baseState: ThemeSimulatorState?) {
        usingNativePipeline = false
        sessionStartFrames = 0
        exportStartedAt = Date()
        FlashLiveActivityController.shared.update(
            stage: "加载主题（兼容管线）", progress: 0, detail: themeTitle)
        let engine = ThemeSimulatorEngine()
        self.engine = engine
        engine.loadTheme(data: themeData, title: themeTitle) { [weak self] ok in
            Task { @MainActor in
                guard let self else { return }
                if self.cancelled { self.finishCancelled(); return }
                guard ok else {
                    self.fail(engine.errorMessage ?? "主题加载失败，无法导出视频")
                    return
                }
                let layout = engine.themeInfo?.dockLayout
                    ?? ThemeSimulatorDockProbe.probe(programs: [], flags: 0)
                var base = baseState ?? ThemeSimulatorState.cockpitDefault
                base.applyDockLayout(layout)
                let plan = TourVideoPlan(steps: PreviewTour.buildSteps(baseState: base),
                                         fps: fps,
                                         includeCaptions: includeCaptions)
                self.progress = TourExportProgress(plan: plan)
                self.checkpointTitle = themeTitle
                self.checkpointTotalFrames = plan.frameCount
                self.saveCheckpoint(completed: 0)
                self.beginWriting(plan: plan,
                                  baseState: base,
                                  startAtScene: startAtScene,
                                  maxFrames: maxFrames,
                                  engine: engine,
                                  themeTitle: themeTitle)
            }
        }
    }

    private func beginWriting(plan: TourVideoPlan,
                              baseState: ThemeSimulatorState,
                              startAtScene: PreviewTourScene?,
                              maxFrames: Int?,
                              engine: ThemeSimulatorEngine,
                              themeTitle: String) {
        let safeTitle = themeTitle.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiOSFlasher-Tour-\(safeTitle)-\(UUID().uuidString).mp4")
        tempURL = url
        try? FileManager.default.removeItem(at: url)
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: TourVideoPlan.width,
                AVVideoHeightKey: TourVideoPlan.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: plan.fps >= 60 ? 5_000_000 : 3_500_000,
                    AVVideoMaxKeyFrameIntervalKey: plan.fps * 2,
                    AVVideoExpectedSourceFrameRateKey: plan.fps,
                    AVVideoAllowFrameReorderingKey: true,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: TourVideoPlan.width,
                kCVPixelBufferHeightKey as String: TourVideoPlan.height
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                                                               sourcePixelBufferAttributes: attributes)
            guard writer.canAdd(input) else {
                fail("演示视频导出失败：请确认存储空间充足、不要切到后台后重新导出")
                return
            }
            writer.add(input)
            guard writer.startWriting() else {
                fail(writer.error.map { FriendlyError.message(for: $0, context: "导出演示视频") } ?? "演示视频导出失败：请确认存储空间充足后重新导出")
                return
            }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.writerInput = input
            self.adaptor = adaptor
            var tour = PreviewTour(baseState: baseState)
            if let scene = startAtScene {
                tour.start(at: scene)
            } else {
                tour.start()
            }
            engine.resetCaptureSession { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.cancelled { self.finishCancelled(); return }
                    Task { @MainActor in
                        await self.batchLoop(plan: plan, tour: tour,
                                             engine: engine, maxFrames: maxFrames)
                    }
                }
            }
        } catch {
            fail(FriendlyError.message(for: error, context: "导出演示视频"))
        }
    }

    private struct FrameJob {
        let frame: Int
        let telemetryJSON: String
        let optionsJSON: String
        let caption: String?
    }

    /// build59 流水线：30 帧/批 JS 差分渲染，下一批预取与当前批解码/编码并行；未变帧复用上一帧像素，像素缓冲走 adaptor 池。
    private func batchLoop(plan: TourVideoPlan, tour: PreviewTour,
                           engine: ThemeSimulatorEngine, maxFrames: Int?) async {
        let lastFrame = maxFrames.map { min(plan.frameCount, max(1, $0)) } ?? plan.frameCount
        var mutableTour = tour
        func makeJobs(from start: Int) -> [FrameJob] {
            let end = min(start + Self.batchSize, lastFrame)
            return (start..<end).map { frame in
                let snapshot = mutableTour.tick(dt: plan.frameInterval)
                    ?? mutableTour.currentState ?? ThemeSimulatorState.cockpitDefault
                let (t, o) = ThemeSimulatorBridge.encodeState(snapshot)
                return FrameJob(frame: frame, telemetryJSON: t, optionsJSON: o,
                                caption: plan.caption(forFrame: frame))
            }
        }
        func fetchOnce(_ jobs: [FrameJob]) async -> [String?]? {
            await withCheckedContinuation { cont in
                engine.captureSessionBatch(telemetryJSONs: jobs.map(\.telemetryJSON),
                                           optionsJSONs: jobs.map(\.optionsJSON),
                                           dt: plan.frameInterval) { cont.resume(returning: $0) }
            }
        }
        // 后台批次重试（build72）：WKWebView 在后台/锁屏时 JS 可能被系统挂起，
        // 批次回调迟迟不回或返回空。不要因此失败或从头来：等回到前台或
        // BGProcessingTask 给 CPU 时间后重试同一批，帧序不变。
        func fetch(_ jobs: [FrameJob]) async -> [String?]? {
            for attempt in 0..<6 {
                if cancelled { return nil }
                if let payloads = await fetchOnce(jobs), payloads.count == jobs.count {
                    return payloads
                }
                if attempt == 5 { break }
                // 后台且无系统处理时间时等一等，避免空转重试耗尽次数。
                var waited = 0
                while UIApplication.shared.applicationState != .active
                        && !BackgroundContinuationManager.shared.isProcessingTaskActive
                        && waited < 120 && !cancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    waited += 1
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            return nil
        }
        var start = 0
        var pending: Task<(jobs: [FrameJob], payloads: [String?]?), Never>?
        while start < lastFrame {
            if cancelled { finishCancelled(); return }
            let task = pending ?? Task { let j = makeJobs(from: start); return (j, await fetch(j)) }
            pending = nil
            let batch = await task.value
            guard let payloads = batch.payloads, payloads.count == batch.jobs.count else {
                fail("第 \(start) 帧起批量渲染失败：多为切后台后系统挂起模拟器。请回到 App 保持前台重新导出，导出中切后台请保持充电。"); return
            }
            let next = start + batch.jobs.count
            if next < lastFrame, !cancelled {
                pending = Task { let j = makeJobs(from: next); return (j, await fetch(j)) }
            }
            for (job, payload) in zip(batch.jobs, payloads) {
                if cancelled { finishCancelled(); return }
                let dashboard: CGImage?
                if let payload { dashboard = applyDashboardDiff(payload) }
                else { dashboard = lastDashboard }
                guard let dashboard, let buffer = makeBuffer(adaptor: adaptor, dashboard: dashboard, caption: job.caption, includeCaptions: plan.includeCaptions) else {
                    fail("第 \(job.frame) 帧渲染失败"); return
                }
                while !(writerInput?.isReadyForMoreMediaData ?? false) {
                    if cancelled { finishCancelled(); return }
                    if let writer, writer.status == .failed || writer.status == .cancelled {
                        fail(writer.error.map { FriendlyError.message(for: $0, context: "导出演示视频") } ?? "演示视频导出失败：请确认存储空间充足后重新导出"); return
                    }
                    try? await Task.sleep(nanoseconds: 2_000_000)
                }
                guard adaptor?.append(buffer, withPresentationTime: plan.presentationTime(forFrame: job.frame)) == true else {
                    fail(writer?.error.map { FriendlyError.message(for: $0, context: "导出演示视频") } ?? "演示视频导出失败：请确认存储空间充足后重新导出"); return
                }
                progress?.advanceFrame()
            }
            updateSpeedAndIsland(plan: plan)
            start = next
        }
        finishWriting(plan: plan)
    }

    private func updateSpeedAndIsland(plan: TourVideoPlan) {
        guard let progress, let started = exportStartedAt else { return }
        if !usingNativePipeline {
            saveCheckpoint(completed: progress.completedFrames)
        }
        let elapsed = max(0.001, Date().timeIntervalSince(started))
        framesPerSecond = Double(max(0, progress.completedFrames - sessionStartFrames)) / elapsed
        let remaining = max(0, plan.frameCount - progress.completedFrames)
        estimatedRemainingSeconds = framesPerSecond > 0 ? Double(remaining) / framesPerSecond : nil
        let eta = estimatedRemainingSeconds.map { "剩余约 \(Int($0.rounded(.up)))秒" } ?? ""
        FlashLiveActivityController.shared.update(
            stage: "渲染演示视频 · \(progress.currentSceneTitle)",
            progress: progress.fraction,
            detail: "\(progress.completedFrames)/\(plan.frameCount)帧 \(eta)")
        ContinuedProcessingCoordinator.shared.updateProgress(
            completed: progress.completedFrames, total: plan.frameCount,
            stage: "\(progress.currentSceneTitle) \(progress.completedFrames)/\(plan.frameCount)帧")
    }

    /// JS 差分区域 "x,y,w,h,base64png" 应用到持久仪表缓冲。
    private func applyDashboardDiff(_ payload: String) -> CGImage? {
        let parts = payload.split(separator: ",", maxSplits: 4, omittingEmptySubsequences: false)
        guard parts.count == 5, let x = Int(parts[0]), let y = Int(parts[1]),
              let w = Int(parts[2]), let h = Int(parts[3]), w > 0, h > 0,
              let png = Data(base64Encoded: String(parts[4])),
              let src = CGImageSourceCreateWithData(png as CFData, nil),
              let region = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        if dashboardContext == nil {
            var storage = Data(count: TourVideoPlan.width * TourVideoPlan.height * 4)
            let ctx = storage.withUnsafeMutableBytes { raw in
                CGContext(data: raw.baseAddress, width: TourVideoPlan.width,
                          height: TourVideoPlan.height, bitsPerComponent: 8,
                          bytesPerRow: TourVideoPlan.width * 4,
                          space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                            | CGBitmapInfo.byteOrder32Little.rawValue)
            }
            guard let ctx else { return nil }
            ctx.interpolationQuality = .none
            dashboardStorage = storage; dashboardContext = ctx
        }
        guard let ctx = dashboardContext else { return nil }
        ctx.draw(region, in: CGRect(x: x, y: TourVideoPlan.height - y - h, width: w, height: h))
        lastDashboard = ctx.makeImage()
        return lastDashboard
    }

    func makeBuffer(adaptor: AVAssetWriterInputPixelBufferAdaptor?, dashboard: CGImage, caption: String?, includeCaptions: Bool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool = adaptor?.pixelBufferPool,
           CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) != kCVReturnSuccess {
            buffer = nil
        }
        if buffer == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
            guard CVPixelBufferCreate(kCFAllocatorDefault, TourVideoPlan.width,
                                      TourVideoPlan.height, kCVPixelFormatType_32BGRA,
                                      attrs as CFDictionary, &buffer) == kCVReturnSuccess else { return nil }
        }
        guard let pixelBuffer = buffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: TourVideoPlan.width, height: TourVideoPlan.height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .none
        let rect = CGRect(x: 0, y: 0, width: TourVideoPlan.width, height: TourVideoPlan.height)
        context.draw(dashboard, in: rect)
        if let caption, includeCaptions, let overlay = captionOverlay(caption) {
            context.draw(overlay, in: rect)
        }
        return pixelBuffer
    }

    private func captionOverlay(_ caption: String) -> CGImage? {
        if let cached = captionCache[caption] { return cached }
        let size = CGSize(width: TourVideoPlan.width, height: TourVideoPlan.height)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .bold),
                .foregroundColor: UIColor.white]
            let text = caption as NSString
            let textSize = text.size(withAttributes: attrs)
            let box = CGRect(x: 16, y: size.height - textSize.height - 28,
                             width: textSize.width + 24, height: textSize.height + 12)
            UIColor.black.withAlphaComponent(0.62).setFill()
            UIBezierPath(roundedRect: box, cornerRadius: 8).fill()
            text.draw(at: CGPoint(x: box.minX + 12, y: box.minY + 6), withAttributes: attrs)
        }
        captionCache[caption] = image.cgImage
        return image.cgImage
    }

    private func finishWriting(plan: TourVideoPlan) {
        guard let writer = writer, let input = writerInput else { return }
        FlashLiveActivityController.shared.update(
            stage: "编码视频", progress: 0.99, detail: "正在封装 MP4")
        input.markAsFinished()
        let url = writer.outputURL
        writer.finishWriting { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if writer.status == .completed {
                    self.outputURL = url
                    self.isExporting = false
                    self.clearCheckpoint()
                    self.restoreIdleTimer()
                    BackgroundContinuationManager.shared.deliverNotificationIfBackgrounded(
                        title: "演示视频导出完成",
                        body: "视频已生成，回到 MIOS Flasher 可保存到相册或分享。")
                    FlashLiveActivityController.shared.finish(
                        success: true, detail: url.lastPathComponent)
                    self.writer = nil
                    self.writerInput = nil
                    self.adaptor = nil
                } else {
                    self.fail(writer.error.map { FriendlyError.message(for: $0, context: "导出演示视频") } ?? "演示视频导出失败：请确认存储空间充足后重新导出")
                }
            }
        }
    }

    func finishCancelled() {
        TourExportCheckpointStore.deleteAll()
        checkpointSummary = nil
        checkpointDiskBytes = 0
        isCheckpointPaused = false
        usingNativePipeline = false
        clearCheckpoint()
        restoreIdleTimer()
        writer?.cancelWriting()
        cleanupTempFile()
        writer = nil
        writerInput = nil
        adaptor = nil
        isExporting = false
        errorMessage = nil
        FlashLiveActivityController.shared.finish(
            success: false, detail: "导出已取消", cancelled: true)
    }

    func fail(_ message: String) {
        usingNativePipeline = false
        clearCheckpoint()
        restoreIdleTimer()
        BackgroundContinuationManager.shared.deliverNotificationIfBackgrounded(
            title: "演示视频导出失败", body: message)
        writer?.cancelWriting()
        cleanupTempFile()
        writer = nil
        writerInput = nil
        adaptor = nil
        isExporting = false
        errorMessage = message
        FlashLiveActivityController.shared.finish(success: false, detail: message)
    }

    private func restoreIdleTimer() {
        // 刷机/上传守护进行中时由守护负责防锁屏，不要在这里提前恢复。
        let others = BackgroundContinuationManager.shared.activeOperations
            .subtracting(["导出演示视频"])
        if others.isEmpty {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// Remove a previous temp export once the share sheet has taken it.
    func cleanupTempFile() {
        if let tempURL = tempURL {
            try? FileManager.default.removeItem(at: tempURL)
        }
        tempURL = nil
    }
}


// MARK: - Native segmented export (build72)

extension TourVideoExporter {
    enum NativeExportError: Error {
        case fallback(String)
        case paused
        case cancelled
        case failed(String)
    }

    struct NativeContext {
        var renderer: NativeTourRenderer
        var checkpoint: TourExportCheckpoint
        var jobs: [TourExportFrameJob]
        var plan: TourVideoPlan
        var directory: URL
    }

    /// Run work off the main actor without Sendable constraints on the
    /// renderer / CGImage payloads (they are confined to one queue).
    func runDetached<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    func runNativeExport(themeData: Data,
                         themeTitle: String,
                         includeCaptions: Bool,
                         fps: Int,
                         startAtScene: PreviewTourScene?,
                         maxFrames: Int?,
                         baseState: ThemeSimulatorState?,
                         presetName: String?) async -> Bool {
        do {
            let context = try await prepareNative(themeData: themeData,
                                                  themeTitle: themeTitle,
                                                  includeCaptions: includeCaptions,
                                                  fps: fps,
                                                  startAtScene: startAtScene,
                                                  maxFrames: maxFrames,
                                                  baseState: baseState,
                                                  presetName: presetName)
            return await runNativeContext(context, allowFallback: true,
                                          fallback: { [weak self] in
                self?.exportLegacy(themeData: themeData, themeTitle: themeTitle,
                                   includeCaptions: includeCaptions, fps: fps,
                                   startAtScene: startAtScene, maxFrames: maxFrames,
                                   baseState: baseState)
            })
        } catch NativeExportError.cancelled {
            finishCancelled()
            return false
        } catch {
            // Native load/prepare failed before any segment: legacy fallback.
            if cancelled { finishCancelled(); return false }
            TourExportCheckpointStore.deleteAll()
            checkpointSummary = nil
            checkpointDiskBytes = 0
            exportLegacy(themeData: themeData, themeTitle: themeTitle,
                         includeCaptions: includeCaptions, fps: fps,
                         startAtScene: startAtScene, maxFrames: maxFrames,
                         baseState: baseState)
            // Legacy path reports its own completion via Live Activity.
            return true
        }
    }

    func runNativeResume() async -> Bool {
        guard let loaded = TourExportCheckpointStore.loadLatest() else {
            fail("找不到可续导的检查点，请重新导出")
            return false
        }
        let checkpoint = loaded.checkpoint
        let plan: TourVideoPlan
        if !checkpoint.sceneDurations.isEmpty {
            plan = TourVideoPlan(sceneDurations: checkpoint.sceneDurations,
                                 sceneTitles: checkpoint.sceneTitles,
                                 fps: checkpoint.fps,
                                 includeCaptions: checkpoint.includeCaptions)
        } else {
            plan = TourVideoPlan(sceneDurations: [Double(checkpoint.totalFrames) / Double(max(1, checkpoint.fps))],
                                 sceneTitles: [checkpoint.themeTitle],
                                 fps: checkpoint.fps,
                                 includeCaptions: checkpoint.includeCaptions)
        }
        progress = TourExportProgress(plan: plan, completedFrames: checkpoint.completedFrames)
        sessionStartFrames = checkpoint.completedFrames
        checkpointSummary = checkpoint
        checkpointDiskBytes = TourExportCheckpointStore.diskBytes(in: loaded.directory)
        FlashLiveActivityController.shared.update(
            stage: "从断点续导", progress: progress?.fraction ?? 0,
            detail: "\(checkpoint.completedFrames)/\(checkpoint.totalFrames)帧")
        let renderer = NativeTourRenderer()
        do {
            _ = try await runDetached {
                try renderer.load(themeData: loaded.themeData, title: checkpoint.themeTitle)
            }
        } catch {
            finishNativeFailure("续导时主题加载失败：\(error.localizedDescription)。检查点已保留，可重试或删除后重新导出。")
            return false
        }
        let context = NativeContext(renderer: renderer, checkpoint: checkpoint,
                                    jobs: loaded.jobs, plan: plan,
                                    directory: loaded.directory)
        return await runNativeContext(context, allowFallback: false, fallback: {})
    }

    private func prepareNative(themeData: Data,
                               themeTitle: String,
                               includeCaptions: Bool,
                               fps: Int,
                               startAtScene: PreviewTourScene?,
                               maxFrames: Int?,
                               baseState: ThemeSimulatorState?,
                               presetName: String?) async throws -> NativeContext {
        let renderer = NativeTourRenderer()
        let info = try await runDetached {
            try renderer.load(themeData: themeData, title: themeTitle)
        }
        if cancelled { throw NativeExportError.cancelled }
        var base = baseState ?? ThemeSimulatorState.cockpitDefault
        base.applyDockLayout(info.dockLayout)
        let plan = TourVideoPlan(steps: PreviewTour.buildSteps(baseState: base),
                                 fps: fps, includeCaptions: includeCaptions)
        let totalFrames = maxFrames.map { min(plan.frameCount, max(1, $0)) } ?? plan.frameCount
        var tour = PreviewTour(baseState: base)
        if let scene = startAtScene { tour.start(at: scene) } else { tour.start() }
        var jobs: [TourExportFrameJob] = []
        jobs.reserveCapacity(totalFrames)
        for frame in 0..<totalFrames {
            let snapshot = tour.tick(dt: plan.frameInterval)
                ?? tour.currentState ?? ThemeSimulatorState.cockpitDefault
            let (telemetry, options) = ThemeSimulatorBridge.encodeState(snapshot)
            jobs.append(TourExportFrameJob(frame: frame, telemetryJSON: telemetry,
                                           optionsJSON: options,
                                           caption: plan.caption(forFrame: frame)))
        }
        let checkpoint = TourExportCheckpoint(
            themeTitle: themeTitle, themeFileName: "theme.ntm",
            themeByteCount: themeData.count, jobsFileName: "jobs.json",
            fps: fps, includeCaptions: includeCaptions, presetName: presetName,
            totalFrames: totalFrames, segmentFrames: max(30, fps * 5),
            sceneDurations: plan.sceneDurations, sceneTitles: plan.sceneTitles,
            usedNativePipeline: true)
        let directory = try TourExportCheckpointStore.create(
            checkpoint: checkpoint, jobs: jobs, themeData: themeData)
        progress = TourExportProgress(plan: plan)
        sessionStartFrames = 0
        checkpointSummary = checkpoint
        checkpointDiskBytes = TourExportCheckpointStore.diskBytes(in: directory)
        return NativeContext(renderer: renderer, checkpoint: checkpoint,
                             jobs: jobs, plan: plan, directory: directory)
    }

    private func runNativeContext(_ initial: NativeContext,
                                  allowFallback: Bool,
                                  fallback: @escaping () -> Void) async -> Bool {
        var context = initial
        do {
            let output = try await renderSegments(&context)
            finishNativeSuccess(url: output)
            return true
        } catch NativeExportError.cancelled {
            finishCancelled()
            return false
        } catch NativeExportError.paused {
            finishNativePaused(checkpoint: context.checkpoint, directory: context.directory)
            return false
        } catch NativeExportError.fallback(let message) {
            if allowFallback && context.checkpoint.completedFrames == 0 && !cancelled {
                TourExportCheckpointStore.deleteAll()
                checkpointSummary = nil
                checkpointDiskBytes = 0
                fallback()
                return true
            }
            finishNativeFailure(message)
            return false
        } catch {
            if cancelled { finishCancelled(); return false }
            if pauseRequested {
                finishNativePaused(checkpoint: context.checkpoint, directory: context.directory)
                return false
            }
            finishNativeFailure(FriendlyError.message(for: error, context: "导出演示视频"))
            return false
        }
    }

    private func renderSegments(_ context: inout NativeContext) async throws -> URL {
        let plan = context.plan
        let renderer = context.renderer
        let completed = context.checkpoint.completedFrames
        let completedJobs = Array(context.jobs.prefix(completed))
        do {
            try await runDetached {
                try renderer.resetCapture()
                if completed > 0 {
                    try renderer.fastForward(jobs: completedJobs,
                                             dt: plan.frameInterval)
                }
            }
        } catch {
            throw context.checkpoint.completedFrames == 0
                ? NativeExportError.fallback(error.localizedDescription)
                : NativeExportError.failed("断点状态恢复失败：\(error.localizedDescription)。检查点已保留。")
        }
        while let range = context.checkpoint.nextSegmentRange() {
            if cancelled { throw NativeExportError.cancelled }
            if pauseRequested { throw NativeExportError.paused }
            let segment = try await writeSegment(context: context, range: range)
            context.checkpoint.commit(segment)
            do {
                try TourExportCheckpointStore.save(context.checkpoint, in: context.directory)
            } catch {
                throw NativeExportError.failed("检查点保存失败：\(error.localizedDescription)。请确认存储空间充足后从断点续导。")
            }
            checkpointSummary = context.checkpoint
            checkpointDiskBytes = TourExportCheckpointStore.diskBytes(in: context.directory)
            progress?.setCompletedFrames(context.checkpoint.completedFrames)
            updateSpeedAndIsland(plan: plan)
        }
        FlashLiveActivityController.shared.update(
            stage: "合并视频分段", progress: 0.99, detail: "正在封装 MP4")
        ContinuedProcessingCoordinator.shared.updateProgress(
            completed: context.checkpoint.totalFrames,
            total: context.checkpoint.totalFrames, stage: "合并视频分段")
        return try await mergeSegments(context: context)
    }

    private func writeSegment(context: NativeContext,
                              range: Range<Int>) async throws -> TourExportCheckpoint.Segment {
        let plan = context.plan
        let fileName = TourExportCheckpointStore.segmentFileName(startFrame: range.lowerBound)
        let finalURL = context.directory.appendingPathComponent(fileName)
        let partialURL = context.directory.appendingPathComponent(fileName + ".partial.mp4")
        try? FileManager.default.removeItem(at: partialURL)
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        do {
            (writer, input, adaptor) = try makeSegmentWriter(url: partialURL, plan: plan)
        } catch {
            throw context.checkpoint.completedFrames == 0
                ? NativeExportError.fallback(error.localizedDescription)
                : NativeExportError.failed(error.localizedDescription)
        }
        var appended = 0
        do {
            var cursor = range.lowerBound
            while cursor < range.upperBound {
                if cancelled { throw NativeExportError.cancelled }
                if pauseRequested { throw NativeExportError.paused }
                let batchEnd = min(cursor + Self.batchSize, range.upperBound)
                let batch = Array(context.jobs[cursor..<batchEnd])
                let renderer = context.renderer
                let images: [CGImage]
                do {
                    images = try await runDetached {
                        try renderer.renderBatch(jobs: batch, dt: plan.frameInterval)
                    }
                } catch {
                    throw context.checkpoint.completedFrames == 0 && appended == 0
                        ? NativeExportError.fallback(error.localizedDescription)
                        : NativeExportError.failed("第 \(cursor) 帧起原生渲染失败：\(error.localizedDescription)。检查点已保留，可从断点续导。")
                }
                for (offset, image) in images.enumerated() {
                    if cancelled { throw NativeExportError.cancelled }
                    if pauseRequested { throw NativeExportError.paused }
                    let job = batch[offset]
                    guard let buffer = makeBuffer(adaptor: adaptor, dashboard: image,
                                                  caption: job.caption,
                                                  includeCaptions: plan.includeCaptions) else {
                        throw NativeExportError.failed("第 \(job.frame) 帧像素缓冲创建失败")
                    }
                    while !input.isReadyForMoreMediaData {
                        if cancelled { throw NativeExportError.cancelled }
                        if pauseRequested { throw NativeExportError.paused }
                        if writer.status == .failed || writer.status == .cancelled {
                            throw NativeExportError.failed(
                                writer.error.map { FriendlyError.message(for: $0, context: "导出演示视频") }
                                    ?? "演示视频导出失败：请确认存储空间充足后从断点续导")
                        }
                        try? await Task.sleep(nanoseconds: 2_000_000)
                    }
                    let localFrame = job.frame - range.lowerBound
                    let time = CMTime(value: CMTimeValue(localFrame),
                                      timescale: CMTimeScale(plan.fps))
                    guard adaptor.append(buffer, withPresentationTime: time) else {
                        throw NativeExportError.failed(
                            writer.error.map { FriendlyError.message(for: $0, context: "导出演示视频") }
                                ?? "演示视频导出失败：请确认存储空间充足后从断点续导")
                    }
                    appended += 1
                }
                cursor = batchEnd
                progress?.setCompletedFrames(cursor)
                updateSpeedAndIsland(plan: plan)
            }
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: partialURL)
            throw error
        }
        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: partialURL)
            throw NativeExportError.failed(
                writer.error.map { FriendlyError.message(for: $0, context: "导出演示视频") }
                    ?? "演示视频分段封装失败：请确认存储空间充足后从断点续导")
        }
        try? FileManager.default.removeItem(at: finalURL)
        do {
            try FileManager.default.moveItem(at: partialURL, to: finalURL)
        } catch {
            throw NativeExportError.failed("分段落盘失败：\(error.localizedDescription)")
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: finalURL.path)[.size] as? Int) ?? 0
        return TourExportCheckpoint.Segment(fileName: fileName,
                                            startFrame: range.lowerBound,
                                            frameCount: range.count,
                                            byteCount: bytes)
    }

    private func makeSegmentWriter(url: URL, plan: TourVideoPlan) throws
        -> (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInputPixelBufferAdaptor) {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: TourVideoPlan.width,
            AVVideoHeightKey: TourVideoPlan.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.fps >= 60 ? 5_000_000 : 3_500_000,
                AVVideoMaxKeyFrameIntervalKey: plan.fps * 2,
                AVVideoExpectedSourceFrameRateKey: plan.fps,
                AVVideoAllowFrameReorderingKey: true,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: TourVideoPlan.width,
            kCVPixelBufferHeightKey as String: TourVideoPlan.height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(input) else {
            throw NativeExportError.failed("演示视频导出失败：请确认存储空间充足后重新导出")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw NativeExportError.failed(
                writer.error.map { FriendlyError.message(for: $0, context: "导出演示视频") }
                    ?? "演示视频导出失败：请确认存储空间充足后重新导出")
        }
        writer.startSession(atSourceTime: .zero)
        return (writer, input, adaptor)
    }

    private func mergeSegments(context: NativeContext) async throws -> URL {
        let safeTitle = context.checkpoint.themeTitle
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiOSFlasher-Tour-\(safeTitle)-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: output)
        let segments = context.checkpoint.segments.sorted { $0.startFrame < $1.startFrame }
        guard !segments.isEmpty else {
            throw NativeExportError.failed("没有可合并的视频分段")
        }
        if segments.count == 1 {
            try FileManager.default.copyItem(
                at: context.directory.appendingPathComponent(segments[0].fileName),
                to: output)
            tempURL = output
            return output
        }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NativeExportError.failed("视频合并轨道创建失败")
        }
        var cursor = CMTime.zero
        for segment in segments {
            let asset = AVURLAsset(url: context.directory.appendingPathComponent(segment.fileName))
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let source = tracks.first else {
                throw NativeExportError.failed("视频分段 \(segment.fileName) 无视频轨道")
            }
            let frameDuration = CMTime(value: CMTimeValue(segment.frameCount),
                                       timescale: CMTimeScale(context.plan.fps))
            let assetDuration = asset.duration
            let duration = assetDuration.isValid && assetDuration.seconds > 0
                ? min(frameDuration, assetDuration) : frameDuration
            do {
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration),
                                          of: source, at: cursor)
            } catch {
                throw NativeExportError.failed("视频分段合并失败：\(error.localizedDescription)。检查点已保留，可重试续导完成合并。")
            }
            cursor = cursor + frameDuration
        }
        guard let session = AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw NativeExportError.failed("视频合并会话创建失败")
        }
        session.outputURL = output
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = false
        await withCheckedContinuation { continuation in
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            throw NativeExportError.failed(
                session.error.map { FriendlyError.message(for: $0, context: "合并演示视频") }
                    ?? "视频分段合并失败。检查点已保留，可重试续导完成合并。")
        }
        tempURL = output
        return output
    }

    func finishNativeSuccess(url: URL) {
        outputURL = url
        isExporting = false
        isCheckpointPaused = false
        usingNativePipeline = false
        TourExportCheckpointStore.deleteAll()
        checkpointSummary = nil
        checkpointDiskBytes = 0
        clearCheckpoint()
        restoreIdleTimer()
        BackgroundContinuationManager.shared.deliverNotificationIfBackgrounded(
            title: "演示视频导出完成",
            body: "视频已生成，回到 MIOS Flasher 可保存到相册或分享。")
        FlashLiveActivityController.shared.finish(
            success: true, detail: url.lastPathComponent)
    }

    func finishNativePaused(checkpoint: TourExportCheckpoint, directory: URL) {
        isExporting = false
        isCheckpointPaused = true
        usingNativePipeline = false
        pauseRequested = false
        checkpointSummary = checkpoint
        checkpointDiskBytes = TourExportCheckpointStore.diskBytes(in: directory)
        progress?.setCompletedFrames(checkpoint.completedFrames)
        restoreIdleTimer()
        BackgroundContinuationManager.shared.scheduleProcessingTask()
        BackgroundContinuationManager.shared.deliverNotificationIfBackgrounded(
            title: "演示视频导出已暂停",
            body: "已完成 \(checkpoint.completedFrames)/\(checkpoint.totalFrames) 帧并保存检查点。回到 MIOS Flasher 可从断点续导，系统也可能在后台唤醒继续。")
        FlashLiveActivityController.shared.finish(
            success: false,
            detail: "已暂停 \(checkpoint.completedFrames)/\(checkpoint.totalFrames)帧，可续导")
    }

    func finishNativeFailure(_ message: String) {
        isExporting = false
        usingNativePipeline = false
        refreshCheckpointSummary()
        let hint = checkpointSummary.map {
            " 已保留检查点（\($0.completedFrames)/\($0.totalFrames) 帧），可从断点续导。"
        } ?? ""
        errorMessage = message + hint
        restoreIdleTimer()
        BackgroundContinuationManager.shared.deliverNotificationIfBackgrounded(
            title: "演示视频导出失败", body: message)
        FlashLiveActivityController.shared.finish(success: false, detail: message)
    }
}


#if DEBUG
/// DEBUG 读回验证：环境变量 `MIOS_TOUR_EXPORT_PROBE=30|60|both` 时，用真实 TourVideoExporter（WKWebView VM 固定步进 + AVAssetWriter）…
@MainActor
enum TourVideoExportProbe {
    private static var running = false
    private static var retainedExporters: [TourVideoExporter] = []

    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let spec = env["MIOS_TOUR_EXPORT_PROBE"], !spec.isEmpty, !running else { return }
        running = true
        let fpsList: [Int]
        switch spec {
        case "both": fpsList = [30, 60]
        case "30": fpsList = [30]
        case "60": fpsList = [60]
        default: fpsList = [Int(spec) ?? TourVideoPlan.fps]
        }
        Task { @MainActor in
            for fps in fpsList {
                await runOne(fps: fps)
            }
            running = false
        }
    }

    private static func runOne(fps: Int) async {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let seconds = max(1, Int(ProcessInfo.processInfo.environment["MIOS_TOUR_EXPORT_PROBE_SECONDS"] ?? "1") ?? 1)
        let frames = fps * seconds
        guard let themeURL = AppModel.effectiveBuiltinThemeURL(for: .eva),
              let themeData = try? Data(contentsOf: themeURL) else {
            writeResult(["fps": fps, "passed": false, "error": "内置主题不可用"], docs: docs)
            return
        }
        let exporter = TourVideoExporter()
        retainedExporters.append(exporter)
        exporter.export(themeData: themeData,
                        themeTitle: "probe",
                        includeCaptions: false,
                        fps: fps,
                        maxFrames: frames)
        let start = Date()
        while exporter.isExporting, Date().timeIntervalSince(start) < 120 {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        let exportSeconds = Date().timeIntervalSince(start)
        guard let url = exporter.outputURL else {
            writeResult(["fps": fps, "passed": false, "error": exporter.errorMessage ?? "导出失败"], docs: docs)
            retainedExporters.removeAll { $0 === exporter }
            return
        }
        do {
            let info = try TourVideoFileProbe.inspect(url: url)
            let fpsMatched = abs(Double(info.nominalFrameRate) - Double(fps)) < 1.0
            let countMatched = info.frameCount == frames
            let durationMatched = abs(info.durationSeconds - Double(frames) / Double(fps)) < 0.05
            let result: [String: Any] = [
                "fps": fps,
                "expectedFrames": frames,
                "nominalFrameRate": Double(info.nominalFrameRate),
                "frameCount": info.frameCount,
                "durationSeconds": info.durationSeconds,
                "width": info.naturalWidth,
                "height": info.naturalHeight,
                "timescale": info.timescale,
                "fpsMatched": fpsMatched,
                "countMatched": countMatched,
                "durationMatched": durationMatched,
                "fileBytes": (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0,
                "exportSeconds": exportSeconds,
                "passed": fpsMatched && countMatched && durationMatched,
            ]
            writeResult(result, docs: docs)
            let kept = docs.appendingPathComponent("tour_probe_\(fps).mp4")
            try? fm.removeItem(at: kept)
            try? fm.copyItem(at: url, to: kept)
        } catch {
            writeResult(["fps": fps, "passed": false, "error": error.localizedDescription], docs: docs)
        }
        exporter.cleanupTempFile()
        retainedExporters.removeAll { $0 === exporter }
    }

    private static func writeResult(_ result: [String: Any], docs: URL) {
        let fps = result["fps"] ?? 0
        let url = docs.appendingPathComponent("tour_probe_\(fps).json")
        if let data = try? JSONSerialization.data(withJSONObject: result,
                                                  options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
#endif
