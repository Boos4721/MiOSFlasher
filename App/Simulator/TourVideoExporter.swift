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

    /// 上次导出被系统回收/杀进程中断的留痕（启动时从检查点读出，面板提示重新导出）。
    @Published private(set) var interruptedCheckpoint: String?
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
        progress?.cancel()
    }

    /// Export the scripted preview tour from the already-loaded theme data.`fps` 贯穿全程：VM 固定步长 dt = 1/fps，AVAssetWrite…
    func export(themeData: Data,
                themeTitle: String,
                includeCaptions: Bool,
                fps: Int = TourVideoPlan.fps,
                startAtScene: PreviewTourScene? = nil,
                maxFrames: Int? = nil,
                baseState: ThemeSimulatorState? = nil,
                presetName: String? = nil) {
        guard !isExporting else { return }
        isExporting = true
        interruptedCheckpoint = nil
        // 前台导出时防自动锁屏；切后台后靠后台断言/BGProcessingTask 继续。
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundContinuationManager.shared.requestNotificationAuthorizationIfNeeded()
        cancelled = false
        framesPerSecond = 0
        estimatedRemainingSeconds = nil
        exportStartedAt = Date()
        dashboardStorage = nil; dashboardContext = nil; lastDashboard = nil
        captionCache = [:]
        FlashLiveActivityController.shared.start(
            title: "导出演示视频", stage: "加载主题", progress: 0,
            detail: presetName.map { "\(themeTitle) · 预设「\($0)」" } ?? themeTitle)
        cleanupTempFile()
        outputURL = nil
        errorMessage = nil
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
                // 自定义预设演示：预设决定电量/天气日夜/里程/胎压/音乐等基底，演示脚本仍控制档位/车速/页面时序；无预设时用默认驾驶舱。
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
                guard let dashboard, let buffer = makeBuffer(plan: plan, dashboard: dashboard, caption: job.caption) else {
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
        saveCheckpoint(completed: progress.completedFrames)
        let elapsed = max(0.001, Date().timeIntervalSince(started))
        framesPerSecond = Double(progress.completedFrames) / elapsed
        let remaining = max(0, plan.frameCount - progress.completedFrames)
        estimatedRemainingSeconds = framesPerSecond > 0 ? Double(remaining) / framesPerSecond : nil
        let eta = estimatedRemainingSeconds.map { "剩余约 \(Int($0.rounded(.up)))秒" } ?? ""
        FlashLiveActivityController.shared.update(
            stage: "渲染演示视频 · \(progress.currentSceneTitle)",
            progress: progress.fraction,
            detail: "\(progress.completedFrames)/\(plan.frameCount)帧 \(eta)")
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

    private func makeBuffer(plan: TourVideoPlan, dashboard: CGImage, caption: String?) -> CVPixelBuffer? {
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
        if let caption, plan.includeCaptions, let overlay = captionOverlay(caption) {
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

    private func finishCancelled() {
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

    private func fail(_ message: String) {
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
