import Foundation
import CoreMedia

/// 演示视频 / 路测合成视频的帧率选项（30 / 60，默认 60）。
public enum TourVideoFPS: Int, CaseIterable, Equatable, Sendable, Identifiable {
    case fps30 = 30
    case fps60 = 60

    /// 默认 60 fps；30 fps 标注「文件更小」。
    public static let defaultValue: TourVideoFPS = .fps60

    public var id: Int { rawValue }
    public var title: String { "\(rawValue) fps" }

    /// 选项说明（30 fps 突出「文件更小」）。
    public var detail: String {
        switch self {
        case .fps30: return "文件更小 · 导出更快"
        case .fps60: return "更流畅 · 文件更大"
        }
    }

    public var shortNote: String {
        switch self {
        case .fps30: return "文件更小"
        case .fps60: return "更流畅"
        }
    }

    public static func normalized(_ rawValue: Int) -> TourVideoFPS {
        TourVideoFPS(rawValue: rawValue) ?? .defaultValue
    }
}

/// 导出帧率偏好（UserDefaults 持久化，演示视频与路测合成共用）。
public struct VideoExportFPSPreference {
    public static let storageKey = "mios.videoExport.fps"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var fps: TourVideoFPS {
        get {
            guard defaults.object(forKey: Self.storageKey) != nil else { return .defaultValue }
            return TourVideoFPS.normalized(defaults.integer(forKey: Self.storageKey))
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.storageKey) }
    }
}

/// Pure frame sequencing for exporting the one-tap preview tour as MP4.
///
/// Deterministic fixed-dt stepping mirrors `captureFrame`: frame `n` is at
/// `n * dt`, the tour advances by `dt` per frame, and the captions follow the
/// scene boundary at the same timestamps. `fps` is honored end-to-end: the VM
/// fixed step is `1/fps`, the AVAssetWriter presentation times use timescale
/// `fps`, and `frameCount == round(duration * fps)`.
public struct TourVideoPlan: Equatable, Sendable {
    public static let width = 854
    public static let height = 480
    /// 支持的导出帧率：30 / 60。
    public static let supportedFPS: [Int] = TourVideoFPS.allCases.map(\.rawValue)
    /// 默认帧率：60（与 `TourVideoFPS.defaultValue` 一致）。
    public static let fps = TourVideoFPS.defaultValue.rawValue

    /// 每一幕的时长（与 `PreviewTourScene.duration` 一致，倒车幕 4s）。
    public let sceneDurations: [Double]
    /// 每一幕的标题（动态演示按主题探测底栏顺序生成）。
    public let sceneTitles: [String]
    public let sceneCount: Int
    /// 平均幕时长（兼容旧调用；统一时长计划下即每幕时长）。
    public let sceneDuration: Double
    public let frameCount: Int
    public let duration: Double
    public let fps: Int
    public let includeCaptions: Bool

    /// 默认计划：使用演示各幕真实时长（含开机动画 3s 与倒车 4s）。
    public init(fps: Int = TourVideoPlan.fps, includeCaptions: Bool = false) {
        self.init(sceneDurations: PreviewTourScene.allCases.map(\.duration),
                  sceneTitles: PreviewTourScene.allCases.map(\.title),
                  fps: fps,
                  includeCaptions: includeCaptions)
    }

    /// 动态演示计划：按当前主题的 `PreviewTour.steps` 生成。
    public init(steps: [PreviewTourStep], fps: Int = TourVideoPlan.fps, includeCaptions: Bool = false) {
        self.init(sceneDurations: steps.map(\.duration),
                  sceneTitles: steps.map(\.title),
                  fps: fps,
                  includeCaptions: includeCaptions)
    }

    /// 统一时长计划（测试 / 自定义场景数）。
    public init(sceneCount: Int,
                sceneDuration: Double,
                fps: Int = TourVideoPlan.fps,
                includeCaptions: Bool = false) {
        let safeScenes = max(1, sceneCount)
        let safeDuration = max(0.001, sceneDuration)
        self.init(sceneDurations: Array(repeating: safeDuration, count: safeScenes),
                  fps: fps,
                  includeCaptions: includeCaptions)
    }

    public init(sceneDurations: [Double],
                sceneTitles: [String]? = nil,
                fps: Int = TourVideoPlan.fps,
                includeCaptions: Bool = false) {
        let durations = (sceneDurations.isEmpty ? [3.0] : sceneDurations).map { max(0.001, $0) }
        let titles = sceneTitles ?? PreviewTourScene.allCases.map(\.title)
        let safeFPS = max(1, fps)
        let total = durations.reduce(0, +)
        self.sceneDurations = durations
        self.sceneTitles = (0..<durations.count).map { index in
            index < titles.count ? titles[index] : ""
        }
        self.sceneCount = durations.count
        self.sceneDuration = total / Double(durations.count)
        self.fps = safeFPS
        self.includeCaptions = includeCaptions
        // Rounded frame count so duration == frameCount / fps exactly.
        self.frameCount = max(1, Int((total * Double(safeFPS)).rounded()))
        self.duration = Double(self.frameCount) / Double(safeFPS)
    }

    public var frameInterval: Double { 1.0 / Double(fps) }

    /// Scene index shown on frame `frame` (clamped).
    public func sceneIndex(forFrame frame: Int) -> Int {
        guard sceneCount > 0 else { return 0 }
        guard frame > 0 else { return 0 }
        let t = Double(frame) * frameInterval
        var start = 0.0
        for (index, d) in sceneDurations.enumerated() {
            if t < start + d - 1e-9 { return index }
            start += d
        }
        return sceneCount - 1
    }

    public func caption(forFrame frame: Int) -> String? {
        guard includeCaptions else { return nil }
        let index = sceneIndex(forFrame: frame)
        guard index < sceneTitles.count else { return nil }
        return sceneTitles[index]
    }

    public func progress(forFrame frame: Int) -> Double {
        guard frameCount > 0 else { return 0 }
        return min(1, max(0, Double(frame) / Double(frameCount)))
    }

    /// Frame timestamp in seconds.
    public func time(forFrame frame: Int) -> Double {
        Double(frame) * frameInterval
    }

    /// AVAssetWriter presentation time for `frame`: timescale is always the
    /// chosen `fps`, so frame `n` lands at `n / fps` seconds.
    public func presentationTime(forFrame frame: Int) -> CMTime {
        CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
    }

    public func estimatedOutputFrames(after step: Int) -> Int {
        max(0, frameCount - min(max(0, step), frameCount))
    }
}

/// Pure state for the export job UI: frame cursor, cancel, completion.
public struct TourExportProgress: Equatable, Sendable {
    public let plan: TourVideoPlan
    public private(set) var completedFrames: Int
    public private(set) var isCancelled: Bool
    public private(set) var isFinished: Bool

    public init(plan: TourVideoPlan) {
        self.plan = plan
        self.completedFrames = 0
        self.isCancelled = false
        self.isFinished = false
    }

    public var fraction: Double {
        plan.frameCount > 0 ? Double(completedFrames) / Double(plan.frameCount) : 0
    }

    public var currentSceneTitle: String {
        let frame = min(max(0, completedFrames), max(0, plan.frameCount - 1))
        let index = plan.sceneIndex(forFrame: frame)
        return index < plan.sceneTitles.count ? plan.sceneTitles[index] : ""
    }

    public mutating func advanceFrame() {
        guard !isCancelled, !isFinished else { return }
        completedFrames = min(plan.frameCount, completedFrames + 1)
        if completedFrames >= plan.frameCount {
            isFinished = true
        }
    }

    public mutating func cancel() {
        isCancelled = true
    }
}
