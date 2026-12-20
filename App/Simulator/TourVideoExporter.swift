import Foundation
import AVFoundation
import UIKit
import MiOSFlasherCore

/// F7 一键巡览 MP4 导出：固定 dt 步进（与 captureFrame 同一确定性路径），
/// AVAssetWriter H.264 854×480 @ 30fps，可选烧录场景字幕，支持取消与临时文件清理。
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
    func export(themeData: Data,
                themeTitle: String,
                includeCaptions: Bool,
                startAtScene: PreviewTourScene? = nil) {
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
                                         includeCaptions: includeCaptions)
                self.progress = TourExportProgress(plan: plan)
                self.beginWriting(plan: plan,
                                  baseState: base,
                                  startAtScene: startAtScene,
                                  engine: engine,
                                  themeTitle: themeTitle)
            }
        }
    }

    private func beginWriting(plan: TourVideoPlan,
                              baseState: ThemeSimulatorState,
                              startAtScene: PreviewTourScene?,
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
                    self.frameIndexLoop(plan: plan, tour: tour, engine: engine, frame: 0)
                }
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func frameIndexLoop(plan: TourVideoPlan,
                                tour: PreviewTour,
                                engine: ThemeSimulatorEngine,
                                frame: Int) {
        guard !cancelled else {
            finishCancelled()
            return
        }
        guard frame < plan.frameCount else {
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
                self?.frameIndexLoop(plan: plan, tour: tour, engine: engine, frame: frame)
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
                let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(plan.fps))
                if !adaptor.append(buffer, withPresentationTime: time) {
                    self.fail(self.writer?.error?.localizedDescription ?? "写入帧失败")
                    return
                }
                self.progress?.advanceFrame()
                self.frameIndexLoop(plan: plan, tour: mutableTour, engine: engine, frame: frame + 1)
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
