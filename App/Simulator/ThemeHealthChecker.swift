import Foundation
import UIKit
import MiOSFlasherCore

/// F5 主题体检执行器：用离线 WKWebView VM 逐个向量跑矩阵、抓帧、统计、
/// 生成报告。全部判定是警告，不会修改主题或阻止导入/刷写。
@MainActor
final class ThemeHealthChecker: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var report: HealthCheckReport?
    @Published private(set) var errorMessage: String?

    private var engine: ThemeSimulatorEngine?
    private var cancelFlag = false

    func cancel() {
        cancelFlag = true
    }

    func run(themeData: Data, title: String) {
        guard !running else { return }
        running = true
        cancelFlag = false
        completed = 0
        report = nil
        errorMessage = nil
        let vectors = HealthMatrixCatalog.loadBundled()
        total = vectors.count
        let engine = ThemeSimulatorEngine()
        self.engine = engine
        engine.loadTheme(data: themeData, title: title) { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.errorMessage = engine.errorMessage ?? "主题加载失败"
                self.running = false
                return
            }
            let programs = engine.themeInfo?.programs ?? []
            self.runNext(index: 0, vectors: vectors, engine: engine, programs: programs, results: [])
        }
    }

    private func runNext(index: Int,
                         vectors: [HealthMatrixVector],
                         engine: ThemeSimulatorEngine,
                         programs: Set<Int>,
                         results: [HealthVectorResult]) {
        guard !cancelFlag else {
            running = false
            return
        }
        guard index < vectors.count else {
            let finalReport = HealthMatrixEvaluator.evaluate(results: results)
            finish(finalReport)
            return
        }
        let vector = vectors[index]
        let state = vector.simulatorState()
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(state)
        let started = ProcessInfo.processInfo.systemUptime
        let errorSnapshot = engine.errorMessage
        engine.captureFrame(telemetryJSON: telemetryJSON,
                            optionsJSON: optionsJSON,
                            frames: vector.frames,
                            dt: ThemeSimulatorBridge.defaultFrameInterval) { [weak self] dataURL in
            guard let self else { return }
            let durationMs = (ProcessInfo.processInfo.systemUptime - started) * 1000
            let errorMessage: String?
            if let error = engine.errorMessage, error != errorSnapshot {
                errorMessage = error
                engine.errorMessage = nil
            } else {
                errorMessage = nil
            }
            let stats: HealthFrameStats?
            if let dataURL = dataURL, let data = ThemeHealthChecker.decodeDataURL(dataURL) {
                stats = ThemeHealthChecker.stats(fromPNG: data)
            } else {
                stats = nil
            }
            let hasProgram: Bool?
            if let modal = vector.expectedModalProgram {
                hasProgram = programs.isEmpty ? nil : programs.contains(modal)
            } else {
                hasProgram = nil
            }
            let result = HealthVectorResult(vector: vector,
                                            stats: stats,
                                            frameDataURL: dataURL,
                                            errorMessage: errorMessage,
                                            hasRequiredProgram: hasProgram,
                                            durationMs: durationMs)
            self.completed = index + 1
            self.runNext(index: index + 1,
                         vectors: vectors,
                         engine: engine,
                         programs: programs,
                         results: results + [result])
        }
    }

    private func finish(_ report: HealthCheckReport) {
        self.report = report
        running = false
        engine = nil
    }

    /// Precomputed demo report (screenshots / previews without running the matrix).
    func applyDemoReport(_ report: HealthCheckReport) {
        self.report = report
        total = report.total
        completed = report.total
        running = false
    }

    static func decodeDataURL(_ dataURL: String) -> Data? {
        guard let range = dataURL.range(of: "base64,") else { return nil }
        return Data(base64Encoded: String(dataURL[range.upperBound...]), options: .ignoreUnknownCharacters)
    }

    static func stats(fromPNG data: Data) -> HealthFrameStats {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return .undecodable }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return .undecodable }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: &pixels,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            return .undecodable
        }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return HealthMatrixEvaluator.statsFromRGBA(pixels,
                                                   width: width,
                                                   height: height,
                                                   sampleStep: max(1, width / 160))
    }
}
