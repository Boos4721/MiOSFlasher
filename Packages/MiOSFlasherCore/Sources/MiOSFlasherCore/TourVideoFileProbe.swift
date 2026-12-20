import Foundation
import AVFoundation

/// 导出视频文件读回信息（用于验证帧率与帧数）。
public struct TourVideoFileInfo: Equatable, Sendable {
    public let nominalFrameRate: Float
    public let frameCount: Int
    public let durationSeconds: Double
    public let naturalWidth: Double
    public let naturalHeight: Double
    public let timescale: Int32

    public init(nominalFrameRate: Float,
                frameCount: Int,
                durationSeconds: Double,
                naturalWidth: Double,
                naturalHeight: Double,
                timescale: Int32) {
        self.nominalFrameRate = nominalFrameRate
        self.frameCount = frameCount
        self.durationSeconds = durationSeconds
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
        self.timescale = timescale
    }
}

public enum TourVideoFileProbeError: Error, Equatable, LocalizedError, Sendable {
    case unreadableAsset
    case noVideoTrack
    case readerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableAsset: return "无法读取视频文件"
        case .noVideoTrack: return "视频文件没有视频轨道"
        case .readerFailed(let message): return "读取视频帧失败：\(message)"
        }
    }
}

/// 读回导出的 MP4：平均帧率（AVAssetTrack.nominalFrameRate）、实际帧数（逐帧解码计数）与时长。
public enum TourVideoFileProbe {
    public static func inspect(url: URL) throws -> TourVideoFileInfo {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TourVideoFileProbeError.unreadableAsset
        }
        let asset = AVURLAsset(url: url)
        let tracks = asset.tracks(withMediaType: .video)
        guard let track = tracks.first else {
            throw TourVideoFileProbeError.noVideoTrack
        }
        let duration = track.timeRange.duration.seconds
        let size = track.naturalSize

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw TourVideoFileProbeError.readerFailed(error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else {
            throw TourVideoFileProbeError.readerFailed("无法添加视频输出")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw TourVideoFileProbeError.readerFailed(reader.error?.localizedDescription ?? "读取器启动失败")
        }
        var frameCount = 0
        while let sample = output.copyNextSampleBuffer() {
            // AVAssetReader 会额外产出无样本的附件/同步缓冲（numSamples == 0），只统计真实帧。
            frameCount += CMSampleBufferGetNumSamples(sample)
        }
        if reader.status == .failed {
            throw TourVideoFileProbeError.readerFailed(reader.error?.localizedDescription ?? "读取中断")
        }
        return TourVideoFileInfo(nominalFrameRate: track.nominalFrameRate,
                                 frameCount: frameCount,
                                 durationSeconds: duration.isFinite ? duration : 0,
                                 naturalWidth: Double(size.width),
                                 naturalHeight: Double(size.height),
                                 timescale: track.naturalTimeScale)
    }
}
