import Foundation

/// Ordered scenes of the one-tap simulator preview tour.
public enum PreviewTourScene: Int, CaseIterable, Equatable, Sendable {
    case boot = 0
    case cruise
    case boost
    case shift
    case reverse
    case charging
    case incomingCall
    case inCall
    case volumeHUD
    case signals
    case navigation
    case settingsPage
    case musicPage
    case batteryPage
    case phonePage
    case nightMode
    case returnCruise

    public var title: String {
        switch self {
        case .boot: return "开机动画"
        case .cruise: return "驾驶舱巡航"
        case .boost: return "全屏加速"
        case .shift: return "换挡"
        case .reverse: return "倒车"
        case .charging: return "充电"
        case .incomingCall: return "来电响铃"
        case .inCall: return "通话中"
        case .volumeHUD: return "音量 HUD"
        case .signals: return "转向/双闪"
        case .navigation: return "导航投屏"
        case .settingsPage: return "设置页"
        case .musicPage: return "音乐页"
        case .batteryPage: return "电量页"
        case .phonePage: return "电话页"
        case .nightMode: return "夜间模式"
        case .returnCruise: return "回到驾驶舱"
        }
    }

    /// 每幕时长：倒车幕延长到 4s 以容纳 0.6s 静止 + 挂 R + 蠕行 + 刹停；
    /// 其余场景 3s。
    public var duration: Double {
        switch self {
        case .reverse: return 4.0
        default: return 3.0
        }
    }
}

/// Lifecycle of the preview tour. `inactive` means pure manual controls.
public enum PreviewTourStatus: Equatable, Sendable {
    case inactive
    case playing
    case paused
    case pausedByInteraction

    public var isActive: Bool { self != .inactive }
    public var isPlaying: Bool { self == .playing }
    public var isPaused: Bool { self == .paused || self == .pausedByInteraction }
}

/// Pure, timer-free state machine that emits telemetry snapshots for the
/// scripted preview tour. The App layer drives `tick(dt:)` at ~10 Hz and
/// applies the returned `ThemeSimulatorState` through `ThemeSimulatorBridge`.
public struct PreviewTour: Equatable, Sendable {
    public static let tickInterval: Double = 0.1
    public static let callContact = "驾驶员 (138****8888)"
    /// 音量 HUD 场景的音量阶梯（本地时间, 增量, 方向）。
    public static let volumeBasePercent: Double = 40
    public static let volumeStepTimes: [Double] = [0.3, 0.9, 1.5, 2.1]
    public static let volumeSteps: [(time: Double, delta: Double, direction: Int)] = [
        (0.3, 10, 1),
        (0.9, 10, 1),
        (1.5, 10, 1),
        (2.1, -10, 0),
    ]

    public let baseState: ThemeSimulatorState
    public private(set) var status: PreviewTourStatus
    public private(set) var sceneIndex: Int
    public private(set) var sceneElapsed: Double
    public private(set) var completedLoops: Int
    private var volumeTriggerCounter: Int
    private var bootCounter: Int

    public init(baseState: ThemeSimulatorState = .cockpitDefault) {
        self.baseState = baseState
        self.status = .inactive
        self.sceneIndex = 0
        self.sceneElapsed = 0
        self.completedLoops = 0
        self.volumeTriggerCounter = baseState.volumeTrigger
        self.bootCounter = 0
    }

    public var currentScene: PreviewTourScene? {
        guard status.isActive else { return nil }
        return PreviewTourScene.allCases[sceneIndex]
    }

    public var sceneProgress: Double {
        guard status.isActive else { return 0 }
        let duration = PreviewTourScene.allCases[sceneIndex].duration
        return Swift.min(1, Swift.max(0, sceneElapsed / duration))
    }

    /// Telemetry snapshot for the current scene/time, nil in manual mode.
    public var currentState: ThemeSimulatorState? {
        guard status.isActive else { return nil }
        return snapshot()
    }

    public mutating func start(at scene: PreviewTourScene = .boot, elapsed: Double = 0) {
        sceneIndex = Swift.min(Swift.max(0, scene.rawValue), PreviewTourScene.allCases.count - 1)
        completedLoops = 0
        volumeTriggerCounter = baseState.volumeTrigger
        bootCounter = 0
        status = .playing
        let duration = PreviewTourScene.allCases[sceneIndex].duration
        sceneElapsed = Swift.min(Swift.max(0, elapsed), Swift.max(0, duration - 0.000_001))
        if scene == .volumeHUD {
            volumeTriggerCounter += 1 + PreviewTour.volumeStepTimes.filter { $0 <= sceneElapsed + 1e-9 }.count
        }
        if scene == .boot {
            bootCounter += 1
        }
    }

    public mutating func pause() {
        guard status == .playing else { return }
        status = .paused
    }

    public mutating func pauseForInteraction() {
        guard status == .playing else { return }
        status = .pausedByInteraction
    }

    public mutating func resume() {
        guard status.isPaused else { return }
        status = .playing
    }

    public mutating func stop() {
        status = .inactive
        sceneIndex = 0
        sceneElapsed = 0
        completedLoops = 0
        volumeTriggerCounter = baseState.volumeTrigger
        bootCounter = 0
    }

    @discardableResult
    public mutating func tick(dt: Double) -> ThemeSimulatorState? {
        guard status == .playing else { return nil }
        guard dt.isFinite, dt > 0 else { return snapshot() }
        var remaining = dt
        var iterations = 0
        while remaining > 1e-12, iterations < 4096 {
            iterations += 1
            let scene = PreviewTourScene.allCases[sceneIndex]
            let duration = scene.duration
            let oldElapsed = sceneElapsed
            let step = Swift.min(remaining, Swift.max(0, duration - oldElapsed))
            let newElapsed = oldElapsed + step
            if scene == .volumeHUD {
                let crossed = PreviewTour.volumeStepTimes.filter { $0 > oldElapsed + 1e-9 && $0 <= newElapsed + 1e-9 }.count
                volumeTriggerCounter += crossed
            }
            sceneElapsed = newElapsed
            remaining -= step
            if sceneElapsed >= duration - 1e-9 {
                sceneElapsed = 0
                advanceScene()
            }
        }
        return snapshot()
    }

    private mutating func advanceScene() {
        if sceneIndex + 1 >= PreviewTourScene.allCases.count {
            sceneIndex = 0
            completedLoops += 1
        } else {
            sceneIndex += 1
        }
        let scene = PreviewTourScene.allCases[sceneIndex]
        if scene == .volumeHUD {
            volumeTriggerCounter += 1
        }
        if scene == .boot {
            bootCounter += 1
        }
    }

    private func snapshot() -> ThemeSimulatorState {
        var state = baseState
        state.charging = false
        state.turnLeft = false
        state.turnRight = false
        state.hazard = false
        state.incomingCall = false
        state.naviMode = false
        state.callState = 0
        state.callElapsedSeconds = 0
        state.callContact = ""
        state.volumeDirection = 0
        state.volumeTrigger = volumeTriggerCounter
        state.dockPage = .home
        state.menuPopT = 0
        state.musicProgressSeconds = baseState.musicProgressSeconds
        state.powerState = .on
        state.bootRequest = baseState.bootRequest + bootCounter
        state.bootSkip = baseState.bootSkip
        state.settingsEditPulse = baseState.settingsEditPulse
        state.settings = ThemeSimulatorSettingsState(category: 0,
                                                     rowInCategory: 0,
                                                     editing: false,
                                                     values: baseState.settings.values)

        let scene = PreviewTourScene.allCases[sceneIndex]
        let t = Swift.min(Swift.max(0, sceneElapsed), scene.duration)
        switch scene {
        case .boot:
            // 开机动画由 VM 的 PROG_BOOT 按真实 2.80s 时序播放，随后自动交接驾驶舱。
            state.gear = .p
            state.speedKmh = 0
        case .cruise:
            state.gear = .d
            state.speedKmh = cruiseSpeed(t)
        case .boost:
            state.gear = .d
            state.speedKmh = boostSpeed(t)
        case .shift:
            let info = gearScene(t)
            state.gear = info.gear
            state.speedKmh = info.speed
        case .reverse:
            let info = reverseScene(t)
            state.gear = info.gear
            state.speedKmh = info.speed
        case .charging:
            state.gear = .p
            state.speedKmh = 0
            state.charging = true
            state.batteryPercent = Swift.min(100, baseState.batteryPercent + 2.0 * (t / scene.duration))
        case .incomingCall:
            state.gear = .d
            state.speedKmh = 42 * Swift.min(1, t / 1.2)
            state.incomingCall = true
            state.callState = 1
            state.callElapsedSeconds = 0
            state.callContact = PreviewTour.callContact
        case .inCall:
            state.gear = .d
            state.speedKmh = 42
            state.incomingCall = true
            state.callState = 2
            state.callElapsedSeconds = t
            state.callContact = PreviewTour.callContact
        case .volumeHUD:
            state.gear = .d
            state.speedKmh = 42
            let info = volumeScene(t)
            state.volumePercent = info.percent
            state.volumeDirection = info.direction
        case .signals:
            state.gear = .d
            state.speedKmh = 42
            if t < 1.0 {
                state.turnLeft = true
            } else if t < 2.0 {
                state.turnRight = true
            } else {
                state.hazard = true
            }
        case .navigation:
            state.gear = .d
            state.speedKmh = 42
            state.naviMode = true
            state.dockPage = .navigation
            state.menuPopT = dockPop(t)
        case .settingsPage:
            state.gear = .d
            state.speedKmh = 42
            state.dockPage = .settings
            state.menuPopT = dockPop(t)
            var settings = state.settings
            settings.selectCategory(0)
            if t >= 1.0 {
                settings.selectRow(1) // 能量回收
            }
            if t >= 1.8 {
                let row = 1
                let next = (settings.value(forRow: row) + 1) % ThemeSimulatorSettingsCatalog.optionCount(row: row)
                settings.setValue(next, forRow: row)
            }
            settings.setEditing(t >= 1.8 && t < 2.4)
            state.settings = settings
        case .musicPage:
            state.gear = .d
            state.speedKmh = 42
            state.dockPage = .music
            state.menuPopT = dockPop(t)
            state.musicPlaying = true
            let duration = ThemeSimulatorBridge.musicDurationSeconds
            state.musicProgressSeconds = Swift.min(duration,
                                                   baseState.musicProgressSeconds + 24 * (t / scene.duration))
        case .batteryPage:
            // 电量页仅展示电量信息，不置 charging（行驶中不可充电）。
            state.gear = .d
            state.speedKmh = 42
            state.dockPage = .battery
            state.menuPopT = dockPop(t)
            state.batteryPercent = Swift.min(100, baseState.batteryPercent + 0.8 * (t / scene.duration))
        case .phonePage:
            state.gear = .d
            state.speedKmh = 42
            state.dockPage = .phone
            state.menuPopT = dockPop(t)
            state.callContact = PreviewTour.callContact
            state.incomingCall = true
            if t < 1.5 {
                state.callState = 1
                state.callElapsedSeconds = 0
            } else {
                state.callState = 2
                state.callElapsedSeconds = t - 1.5
            }
        case .nightMode:
            state.gear = .d
            state.speedKmh = 42
            // 白天 → 夜间 → 回到白天：展示 EXT281 昼夜配色切换。
            if t < 1.0 {
                state.weatherFlag = 1
                state.weatherType = 1
            } else if t < 2.0 {
                state.weatherFlag = 0
                state.weatherType = 1
            } else {
                state.weatherFlag = 1
                state.weatherType = 1
            }
        case .returnCruise:
            state.gear = .d
            if t < 2.0 {
                state.speedKmh = 42
            } else {
                state.speedKmh = 42 * Swift.max(0, 1 - (t - 2.0))
            }
        }
        return state
    }

    private func dockPop(_ t: Double) -> Double {
        Swift.min(1, Swift.max(0, t / 0.2))
    }

    private func cruiseSpeed(_ t: Double) -> Double {
        if t <= 1.5 {
            return 42 * Swift.max(0, t / 1.5)
        }
        return 42 + 46 * Swift.min(1, (t - 1.5) / 1.5)
    }

    /// boost 幕：88 → 94 km/h（前 2.5s 加速，随后保持 94），与巡航 88 连续。
    private func boostSpeed(_ t: Double) -> Double {
        88 + 6 * Swift.min(1, t / 2.5)
    }

    /// 换挡幕：A → E → D → S → X1 → X2，速度 94 → 104，尾部 1s 减速到 0 并回到 D。
    private func gearScene(_ t: Double) -> (gear: ThemeSimulatorGear, speed: Double) {
        let aEnd = 0.35, eEnd = 0.70, dEnd = 1.05, sEnd = 1.40, x1End = 1.70, x2End = 2.00
        if t < aEnd {
            return (.a, 94 + 1.0 * (t / aEnd))
        } else if t < eEnd {
            return (.e, 95 + 2.0 * ((t - aEnd) / (eEnd - aEnd)))
        } else if t < dEnd {
            return (.d, 97 + 3.0 * ((t - eEnd) / (dEnd - eEnd)))
        } else if t < sEnd {
            return (.s, 100 + 4.0 * ((t - dEnd) / (sEnd - dEnd)))
        } else if t < x1End {
            return (.x1, 104)
        } else if t < x2End {
            return (.x2, 104)
        } else {
            let duration = PreviewTourScene.shift.duration
            let k = Swift.min(1, Swift.max(0, (t - x2End) / (duration - x2End)))
            return (.d, 104 * (1 - k))
        }
    }

    /// 倒车幕：0.6s 静止(D,0) → 挂 R → 0→5 蠕行 → 保持 → 刹停 → 回到 D 静止。
    private func reverseScene(_ t: Double) -> (gear: ThemeSimulatorGear, speed: Double) {
        if t < 0.6 {
            return (.d, 0)
        } else if t < 0.8 {
            return (.r, 0)
        } else if t < 1.8 {
            return (.r, 5 * ((t - 0.8) / 1.0))
        } else if t < 3.2 {
            return (.r, 5)
        } else if t < 3.6 {
            return (.r, 5 * Swift.max(0, 1 - (t - 3.2) / 0.4))
        } else {
            return (.d, 0)
        }
    }

    private func volumeScene(_ t: Double) -> (percent: Double, direction: Int) {
        var percent = PreviewTour.volumeBasePercent
        var direction = 1
        for step in PreviewTour.volumeSteps where t + 1e-9 >= step.time {
            percent += step.delta
            direction = step.direction
        }
        return (Swift.min(100, Swift.max(0, percent)), direction)
    }
}
