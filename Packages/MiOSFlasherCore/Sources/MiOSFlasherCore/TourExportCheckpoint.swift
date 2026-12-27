import Foundation

/// On-disk checkpoint for demo-video export (build72).
///
/// Export writes MP4 segments to disk and atomically updates this manifest
/// after each segment. If the system kills the app, the next launch (or a
/// BGProcessingTask wake) can fast-forward the deterministic VM through the
/// completed frames and continue with the remaining segments instead of
/// starting over. Frame jobs (telemetry/options JSON per frame) are stored
/// alongside so resume renders exactly the same tour.
public struct TourExportCheckpoint: Codable, Equatable, Sendable {
    public struct Segment: Codable, Equatable, Sendable {
        public var fileName: String
        public var startFrame: Int
        public var frameCount: Int
        public var byteCount: Int
        public init(fileName: String, startFrame: Int, frameCount: Int, byteCount: Int) {
            self.fileName = fileName
            self.startFrame = startFrame
            self.frameCount = frameCount
            self.byteCount = byteCount
        }
    }

    public var schemaVersion: Int
    public var exportId: String
    public var themeTitle: String
    public var themeFileName: String
    public var themeByteCount: Int
    public var jobsFileName: String
    public var fps: Int
    public var includeCaptions: Bool
    public var presetName: String?
    public var totalFrames: Int
    public var segmentFrames: Int
    /// Scene plan captured at export start so a resumed export reports the
    /// same scene titles/progress as the original run.
    public var sceneDurations: [Double]
    public var sceneTitles: [String]
    public var segments: [Segment]
    public var createdAt: Date
    public var updatedAt: Date
    /// Native (JavaScriptCore) pipeline or WKWebView fallback.
    public var usedNativePipeline: Bool

    public init(exportId: String = UUID().uuidString,
                themeTitle: String,
                themeFileName: String,
                themeByteCount: Int,
                jobsFileName: String,
                fps: Int,
                includeCaptions: Bool,
                presetName: String?,
                totalFrames: Int,
                segmentFrames: Int,
                sceneDurations: [Double] = [],
                sceneTitles: [String] = [],
                usedNativePipeline: Bool,
                now: Date = Date()) {
        self.schemaVersion = 1
        self.exportId = exportId
        self.themeTitle = themeTitle
        self.themeFileName = themeFileName
        self.themeByteCount = themeByteCount
        self.jobsFileName = jobsFileName
        self.fps = fps
        self.includeCaptions = includeCaptions
        self.presetName = presetName
        self.totalFrames = totalFrames
        self.segmentFrames = max(1, segmentFrames)
        self.sceneDurations = sceneDurations
        self.sceneTitles = sceneTitles
        self.segments = []
        self.createdAt = now
        self.updatedAt = now
        self.usedNativePipeline = usedNativePipeline
    }

    /// Frames covered by committed segments. Segments must be contiguous
    /// from frame 0; a gap means the checkpoint is corrupt.
    public var completedFrames: Int {
        var cursor = 0
        for segment in segments.sorted(by: { $0.startFrame < $1.startFrame }) {
            guard segment.startFrame == cursor, segment.frameCount > 0 else { return cursor }
            cursor += segment.frameCount
        }
        return min(cursor, totalFrames)
    }

    public var isComplete: Bool { completedFrames >= totalFrames && totalFrames > 0 }
    public var isCorrupt: Bool {
        let sorted = segments.sorted { $0.startFrame < $1.startFrame }
        var cursor = 0
        for segment in sorted {
            if segment.startFrame != cursor || segment.frameCount <= 0 { return true }
            cursor += segment.frameCount
        }
        return cursor > totalFrames
    }

    public var committedBytes: Int { segments.reduce(0) { $0 + $1.byteCount } }

    public mutating func commit(_ segment: Segment, now: Date = Date()) {
        segments.removeAll { $0.startFrame == segment.startFrame }
        segments.append(segment)
        segments.sort { $0.startFrame < $1.startFrame }
        updatedAt = now
    }

    /// Next segment range to render, nil when complete.
    public func nextSegmentRange() -> Range<Int>? {
        let start = completedFrames
        guard start < totalFrames else { return nil }
        return start..<min(totalFrames, start + segmentFrames)
    }

    public var summary: String {
        "演示视频导出（\(themeTitle)）已完成 \(completedFrames)/\(totalFrames) 帧"
    }
}

/// One deterministic frame job, persisted with the checkpoint.
public struct TourExportFrameJob: Codable, Equatable, Sendable {
    public var frame: Int
    public var telemetryJSON: String
    public var optionsJSON: String
    public var caption: String?
    public init(frame: Int, telemetryJSON: String, optionsJSON: String, caption: String?) {
        self.frame = frame
        self.telemetryJSON = telemetryJSON
        self.optionsJSON = optionsJSON
        self.caption = caption
    }
}
