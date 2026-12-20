import Foundation
import AVFoundation
import UIKit
import MiOSFlasherCore

/// F7 演示视频 MP4 导出：固定 dt 步进（与 captureFrame 同一确定性路径），
/// AVAssetWriter H.264 854×480 @ 所选帧率（30/60，默认 60），可选烧录场景字幕，支持取消与临时文件清理。
@MainActor
final class TourVideoExporter: ObservableObject {
    @Published private(set) var progress: TourExportProgress?
    @Published private(set) var isExporting = false
    @Published private(set) var outputURL: URL?
    @Published private(set) var errorMessage: String?

    private var engine: ThemeSimulatorEngine?
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var cancelled = false
    private var tempURL: URL?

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

    /// Export the scripted preview tour from the already-loaded theme data.
    /// `fps` 贯穿全程：VM 固定步长 dt = 1/fps，AVAssetWriter 时间刻度 = fps。
    /// `maxFrames` 仅用于 DEBUG 读回验证（导出短片段）。
    func export(themeData: Data,
                themeTitle: String,
                includeCaptions: Bool,
                fps: Int = TourVideoPlan.fps,
                startAtScene: PreviewTourScene? = nil,
                maxFrames: Int? = nil) {
        guard !isExporting else { return }
        isExporting = true
        cancelled = false
        outputURL = nil
        errorMessage = nil
        let engine = ThemeSimulatorEngine()
        self.engine = engine
        engine.loadTheme(data: themeData, title: themeTitle) { [weak self] ok in
            Task { @MainActor in
                guard let self else { return }
                guard ok else {
                    self.fail(engine.errorMessage ?? "主题加载失败，无法导出视频")
                    return
                }
                let layout = engine.themeInfo?.dockLayout
                    ?? ThemeSimulatorDockProbe.probe(programs: [], flags: 0)
                var base = ThemeSimulatorState.cockpitDefault
                base.applyDockLayout(layout)
                let plan = TourVideoPlan(steps: PreviewTour.buildSteps(baseState: base),
                                         fps: fps,
                                         includeCaptions: includeCaptions)
                self.progress = TourExportProgress(plan: plan)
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
            .appendingPathComponent("MiOSFlasher-Tour-\(safeTitle)-\(Int(Date().timeIntervalSince1970)).mp4")
        tempURL = url
        try? FileManager.default.removeItem(at: url)
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: TourVideoPlan.width,
                AVVideoHeightKey: TourVideoPlan.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 2_400_000,
                    AVVideoMaxKeyFrameIntervalKey: 60,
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
            var tour = PreviewTour(baseState: baseState)
            if let scene = startAtScene {
                tour.start(at: scene)
            } else {
                tour.start()
            }
            engine.resetCaptureSession { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.cancelled else { return }
                    self.frameIndexLoop(plan: plan,
                                        tour: tour,
                                        engine: engine,
                                        frame: 0,
                                        maxFrames: maxFrames)
                }
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func frameIndexLoop(plan: TourVideoPlan,
                                tour: PreviewTour,
                                engine: ThemeSimulatorEngine,
                                frame: Int,
                                maxFrames: Int? = nil) {
        guard !cancelled else {
            finishCancelled()
            return
        }
        let lastFrame = maxFrames.map { min(plan.frameCount, max(1, $0)) } ?? plan.frameCount
        guard frame < lastFrame else {
            finishWriting(plan: plan)
            return
        }
        guard let writerInput = writerInput, let adaptor = adaptor else {
            fail("视频写入器未就绪")
            return
        }
        // Back-pressure: wait until the writer can accept more samples.
        if !writerInput.isReadyForMoreMediaData {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { [weak self] in
                self?.frameIndexLoop(plan: plan, tour: tour, engine: engine, frame: frame, maxFrames: maxFrames)
            }
            return
        }
        var mutableTour = tour
        let snapshot = mutableTour.tick(dt: plan.frameInterval) ?? mutableTour.currentState
            ?? ThemeSimulatorState.cockpitDefault
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(snapshot)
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
                guard let dataURL = dataURL,
                      let pngData = ThemeHealthChecker.decodeDataURL(dataURL),
                      let image = UIImage(data: pngData),
                      let buffer = self.makePixelBuffer(from: image, plan: plan, caption: plan.caption(forFrame: frame)) else {
                    self.fail("第 \(frame) 帧渲染失败")
                    return
                }
                let time = plan.presentationTime(forFrame: frame)
                if !adaptor.append(buffer, withPresentationTime: time) {
                    self.fail(self.writer?.error?.localizedDescription ?? "写入帧失败")
                    return
                }
                self.progress?.advanceFrame()
                self.frameIndexLoop(plan: plan, tour: mutableTour, engine: engine, frame: frame + 1, maxFrames: maxFrames)
            }
        }
    }

    private func makePixelBuffer(from image: UIImage,
                                 plan: TourVideoPlan,
                                 caption: String?) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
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
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer),
                                      width: TourVideoPlan.width,
                                      height: TourVideoPlan.height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: CGFloat(TourVideoPlan.width), height: CGFloat(TourVideoPlan.height))
        context.setFillColor(UIColor.black.cgColor)
        context.fill(rect)
        if let cgImage = image.cgImage {
            context.draw(cgImage, in: rect)
        }
        if let caption = caption, plan.includeCaptions {
            drawCaption(caption, in: context)
        }
        return pixelBuffer
    }

    private func drawCaption(_ caption: String, in context: CGContext) {
        let videoWidth = CGFloat(TourVideoPlan.width)
        let videoHeight = CGFloat(TourVideoPlan.height)
        let uiImage = UIGraphicsImageRenderer(size: CGSize(width: videoWidth,
                                                           height: videoHeight)).image { ctx in
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ]
            let text = caption as NSString
            let size = text.size(withAttributes: attrs)
            let box = CGRect(x: 16, y: videoHeight - size.height - 28,
                             width: size.width + 24, height: size.height + 12)
            UIColor.black.withAlphaComponent(0.62).setFill()
            UIBezierPath(roundedRect: box, cornerRadius: 8).fill()
            text.draw(at: CGPoint(x: box.minX + 12, y: box.minY + 6), withAttributes: attrs)
        }
        if let overlay = uiImage.cgImage {
            context.draw(overlay, in: CGRect(x: 0, y: 0, width: videoWidth, height: videoHeight))
        }
    }

    private func finishWriting(plan: TourVideoPlan) {
        guard let writer = writer, let input = writerInput else { return }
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

    /// Remove a previous temp export once the share sheet has taken it.
    func cleanupTempFile() {
        if let tempURL = tempURL {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }
}

#if DEBUG
/// DEBUG 读回验证：环境变量 `MIOS_TOUR_EXPORT_PROBE=30|60|both` 时，
/// 用真实 TourVideoExporter（WKWebView VM 固定步进 + AVAssetWriter）导出 1 秒短片，
/// 再用 `TourVideoFileProbe` 读回 AVAsset 轨道帧率与帧数，写入 Documents/tour_probe_<fps>.json。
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
        // 默认 1 秒短片（30fps => 30 帧，60fps => 60 帧）；`MIOS_TOUR_EXPORT_PROBE_SECONDS` 可导出更长片段测耗时。
        let seconds = max(1, Int(ProcessInfo.processInfo.environment["MIOS_TOUR_EXPORT_PROBE_SECONDS"] ?? "1") ?? 1)
        let frames = fps * seconds
        guard let themeURL = AppModel.effectiveBuiltinThemeURL(for: .minimal),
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
            // 留存验证文件到 Documents 便于事后检查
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
