import Foundation

/// Pure frame sequencing for exporting the one-tap preview tour as MP4.
///
/// Deterministic fixed-dt stepping mirrors `captureFrame`: frame `n` is at
/// `n * dt`, the tour advances by `dt` per frame, and the captions follow the
/// scene boundary at the same timestamps.
public struct TourVideoPlan: Equatable, Sendable {
    public static let width = 854
    public static let height = 480
    public static let fps = 30

    public let sceneCount: Int
    public let sceneDuration: Double
    public let frameCount: Int
    public let duration: Double
    public let fps: Int
    public let includeCaptions: Bool

    public init(sceneCount: Int = PreviewTourScene.allCases.count,
                sceneDuration: Double = PreviewTourScene.cruise.duration,
                fps: Int = TourVideoPlan.fps,
                includeCaptions: Bool = true) {
        let safeScenes = max(1, sceneCount)
        let safeDuration = max(0.001, sceneDuration)
        let safeFPS = max(1, fps)
        let total = safeDuration * Double(safeScenes)
        self.sceneCount = safeScenes
        self.sceneDuration = safeDuration
        self.fps = safeFPS
        self.includeCaptions = includeCaptions
        // Rounded frame count so duration == frameCount / fps exactly.
        self.frameCount = max(1, Int((total * Double(safeFPS)).rounded()))
        self.duration = Double(self.frameCount) / Double(safeFPS)
    }

    public var frameInterval: Double { 1.0 / Double(fps) }

    /// Scene index shown on frame `frame` (clamped).
    public func sceneIndex(forFrame frame: Int) -> Int {
        guard sceneDuration > 0 else { return 0 }
        let t = Double(frame) * frameInterval
        let index = Int(t / sceneDuration)
        return min(max(0, index), sceneCount - 1)
    }

    public func caption(forFrame frame: Int) -> String? {
        guard includeCaptions else { return nil }
        let index = sceneIndex(forFrame: frame)
        let scenes = PreviewTourScene.allCases
        guard index < scenes.count else { return nil }
        return scenes[index].title
    }

    public func progress(forFrame frame: Int) -> Double {
        guard frameCount > 0 else { return 0 }
        return min(1, max(0, Double(frame) / Double(frameCount)))
    }

    /// Frame timestamp in seconds.
    public func time(forFrame frame: Int) -> Double {
        Double(frame) * frameInterval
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
        let scenes = PreviewTourScene.allCases
        return index < scenes.count ? scenes[index].title : ""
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
