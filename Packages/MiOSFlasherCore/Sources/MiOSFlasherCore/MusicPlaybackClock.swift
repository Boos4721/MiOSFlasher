import Foundation

/// W5 音乐页真实驱动 —— 探测结论（写在代码里，供后续维护者参考）：
///
/// 对 `App/Resources/Simulator/vm.js`、上游 SDK `ntm_sdk.py` 以及内置 EVA 主题的
/// 寄存器使用做了全量检索：
/// - `NR_*`（0...48）只有音乐连接/播放/进度/时长/比例（24...28），没有频谱或电平寄存器；
/// - `EXT_*` 只提供 `MUSIC_HAS_LYRIC (129)`，以及 `DYN.MUSIC_TITLE/ARTIST/LYRIC_CUR/LYRIC_PREV`
///   文本源，没有 `SPECTRUM` / `LEVEL` / `BEAT` / `BASS` 等实时音频能量寄存器；
/// - 上游主题（EVA / Pure Minimal）的 MODAL_MUSIC 只读取 `NR_MUSIC_PROG/DUR/RATIO/PLAY`
///   与歌词文本，不消费任何音频电平。
///
/// 因此本版本**不接入麦克风或本地音频电平**（没有寄存器可消费，接入只会空耗权限与电量）；
/// 仅实现：播放时进度按真实时间推进（基于 `NR_MUSIC_DUR` 的曲目时长模型）、
/// 播放/暂停、拖动定位。若未来固件/主题 ABI 新增电平寄存器，可在此扩展。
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

    /// Advance by wall-clock `dt` while playing. Returns the new progress.
    /// At the end of the track: stops at duration, or wraps to 0 when looping.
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
