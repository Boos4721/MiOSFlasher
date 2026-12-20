import Foundation

/// 开机动画状态机（PROG_BOOT 真实时长 2.80s → 驾驶舱）。
///
/// 纯逻辑：App 层在主题载入后自动调用 `replay()`；`tick(dt:)` 推进计时，
/// 到达 `maxDuration` 后进入 `.cockpit`；`skip()` 立即跳到驾驶舱并递增
/// 跳过令牌供 VM 使用。`supportsBoot == false` 的主题（无 FLAG_HAS_BOOT
/// 或缺少 PROG_BOOT）直接保持驾驶舱态。
public struct SimulatorBootState: Equatable, Sendable {
    public enum Phase: String, Equatable, Sendable {
        case cockpit
        case booting
    }

    /// 固件/VM 开机窗口（NTM_BOOT_MAX_SEC）。
    public static let maxDuration: Double = 2.80

    public let supportsBoot: Bool
    public private(set) var phase: Phase
    public private(set) var elapsed: Double
    /// 单调递增的开机请求令牌（写入 `ThemeSimulatorState.bootRequest`）。
    public private(set) var requestToken: Int
    /// 单调递增的跳过令牌（写入 `ThemeSimulatorState.bootSkip`）。
    public private(set) var skipToken: Int
    /// 本次开机是否已被跳过（用于测试与 UI 判定）。
    public private(set) var wasSkipped: Bool

    public init(supportsBoot: Bool = true,
                phase: Phase = .cockpit,
                elapsed: Double = 0,
                requestToken: Int = 0,
                skipToken: Int = 0,
                wasSkipped: Bool = false) {
        self.supportsBoot = supportsBoot
        self.phase = supportsBoot ? phase : .cockpit
        self.elapsed = supportsBoot ? elapsed : 0
        self.requestToken = requestToken
        self.skipToken = skipToken
        self.wasSkipped = wasSkipped
    }

    public var isBooting: Bool { phase == .booting }

    /// 0...1 开机进度。
    public var progress: Double {
        let d = Self.maxDuration
        guard d > 0 else { return 1 }
        return Swift.min(1, Swift.max(0, elapsed / d))
    }

    /// 开始/重播开机动画，返回新的请求令牌。
    @discardableResult
    public mutating func replay() -> Int {
        requestToken += 1
        elapsed = 0
        wasSkipped = false
        phase = supportsBoot ? .booting : .cockpit
        return requestToken
    }

    /// 跳过开机动画直达驾驶舱；仅开机中递增跳过令牌。
    @discardableResult
    public mutating func skip() -> Int {
        guard phase == .booting else { return skipToken }
        skipToken += 1
        elapsed = Self.maxDuration
        phase = .cockpit
        wasSkipped = true
        return skipToken
    }

    /// VM 侧上报 bootComplete（例如渲染帧达到 2.80s 后的消息）。
    public mutating func markCompleted() {
        guard phase == .booting else { return }
        elapsed = Self.maxDuration
        phase = .cockpit
    }

    /// 以固定步长推进开机计时；到达 2.80s 立即交接到驾驶舱。
    public mutating func tick(dt: Double) {
        guard phase == .booting, dt.isFinite, dt > 0 else { return }
        elapsed = Swift.min(Self.maxDuration, elapsed + dt)
        if elapsed >= Self.maxDuration {
            phase = .cockpit
        }
    }

    /// 把当前开机令牌写入模拟器状态。
    public func apply(to state: inout ThemeSimulatorState) {
        state.bootRequest = requestToken
        state.bootSkip = skipToken
    }
}

public extension ThemeSimulatorState {
    /// 发送一次设置页编辑确认脉冲（单调令牌；VM 将其转为单帧 set_edit=1）。
    mutating func sendSettingsEditPulse() {
        settingsEditPulse += 1
    }

    /// 设置页数值调整（芯片点选）：改值的同时发送确认脉冲，与固件
    /// 「确认进入编辑」语义一致——主题靠 EXT_SET_EDIT 上升沿触发
    /// 搭载行动作（如简约主题的主/副色调切换），只改值不发脉冲
    /// 会让色调类调整在模拟器里看起来无效。
    mutating func setCurrentSettingsValue(_ value: Int) {
        guard settings.hasRow else { return }
        settings.setCurrentValue(value)
        sendSettingsEditPulse()
    }

    /// 设置页数值步进（上一值/下一值/编辑中滚轮）：同上，改值+脉冲。
    mutating func cycleCurrentSettingsValue(by delta: Int) {
        guard settings.hasRow else { return }
        settings.cycleCurrentValue(by: delta)
        sendSettingsEditPulse()
    }
}
