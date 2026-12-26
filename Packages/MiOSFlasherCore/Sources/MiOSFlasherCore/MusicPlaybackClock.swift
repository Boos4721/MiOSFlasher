import Foundation

/// W5 音乐页真实驱动 —— 探测结论（写在代码里，供后续维护者参考）：对 `App/Resources/Simulator/vm.js`、上游 SDK `ntm_sdk.py` 以及内置 EVA 主题的寄存器使用做了全量…
public struct MusicPlaybackClock: Equatable, Sendable {
    public let duration: Double
    public private(set) var progress: Double
    public private(set) var isPlaying: Bool
    public var loops: Bool

    public init(duration: Double = ThemeSimulatorBridge.musicDurationSeconds,
                progress: Double = ThemeSimulatorBridge.defaultMusicProgressSeconds,
                isPlaying: Bool = false,
                loops: Bool = false) {
        self.duration = max(0.001, duration)
        self.progress = min(max(0, progress), max(0.001, duration))
        self.isPlaying = isPlaying
        self.loops = loops
    }

    public var ratio: Double {
        min(1, max(0, progress / duration))
    }

    public mutating func setPlaying(_ playing: Bool) {
        isPlaying = playing
    }

    public mutating func toggle() {
        isPlaying.toggle()
    }

    public mutating func seek(to time: Double) {
        progress = min(max(0, time), duration)
    }

    /// Advance by wall-clock `dt` while playing.
    @discardableResult
    public mutating func tick(dt: Double) -> Double {
        guard isPlaying, dt.isFinite, dt > 0 else { return progress }
        progress += dt
        if progress >= duration {
            if loops {
                progress = progress.truncatingRemainder(dividingBy: duration)
            } else {
                progress = duration
                isPlaying = false
            }
        }
        return progress
    }

    public var timeLabel: String {
        let total = max(0, Int(progress.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
