import Foundation

/// Ordered scenes of the one-tap simulator preview tour.
public enum PreviewTourScene: Int, CaseIterable, Equatable, Sendable {
    case cruise = 0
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

    public var duration: Double { 3.0 }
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

    public let baseState: ThemeSimulatorState
    public private(set) var status: PreviewTourStatus
    public private(set) var sceneIndex: Int
    public private(set) var sceneElapsed: Double
    public private(set) var completedLoops: Int
    private var volumeTriggerCounter: Int

    public init(baseState: ThemeSimulatorState = .cockpitDefault) {
        self.baseState = baseState
        self.status = .inactive
        self.sceneIndex = 0
        self.sceneElapsed = 0
        self.completedLoops = 0
        self.volumeTriggerCounter = baseState.volumeTrigger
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

    public mutating func start(at scene: PreviewTourScene = .cruise, elapsed: Double = 0) {
        sceneIndex = Swift.min(Swift.max(0, scene.rawValue), PreviewTourScene.allCases.count - 1)
        completedLoops = 0
        volumeTriggerCounter = baseState.volumeTrigger
        status = .playing
        if scene == .volumeHUD {
            volumeTriggerCounter += 1
        }
        let duration = PreviewTourScene.allCases[sceneIndex].duration
        sceneElapsed = Swift.min(Swift.max(0, elapsed), Swift.max(0, duration - 0.000_001))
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
    }

    @discardableResult
    public mutating func tick(dt: Double) -> ThemeSimulatorState? {
        guard status == .playing else { return nil }
        guard dt.isFinite, dt > 0 else { return snapshot() }
        sceneElapsed += dt
        while true {
            let duration = PreviewTourScene.allCases[sceneIndex].duration
            guard sceneElapsed >= duration else { break }
            sceneElapsed -= duration
            advanceScene()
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
        if PreviewTourScene.allCases[sceneIndex] == .volumeHUD {
            volumeTriggerCounter += 1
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
        state.settings = ThemeSimulatorSettingsState(category: 0,
                                                     rowInCategory: 0,
                                                     editing: false,
                                                     values: baseState.settings.values)

        let scene = PreviewTourScene.allCases[sceneIndex]
        let t = Swift.min(Swift.max(0, sceneElapsed), scene.duration)
        switch scene {
        case .cruise:
            state.gear = .d
            state.speedKmh = cruiseSpeed(t)
        case .boost:
            state.gear = .d
            state.speedKmh = 88 + 6 * Swift.min(1, t / 1.5)
        case .shift:
            state.gear = t < 1.5 ? .x1 : .x2
            state.speedKmh = 94 + 10 * (t / 3.0)
        case .reverse:
            state.gear = .r
            state.speedKmh = 6 * Swift.min(1, t / 1.0)
        case .charging:
            state.gear = .p
            state.speedKmh = 0
            state.charging = true
            state.batteryPercent = Swift.min(100, baseState.batteryPercent + 2.0 * (t / 3.0))
        case .incomingCall:
            state.gear = .d
            state.speedKmh = 42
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
            state.volumePercent = Swift.min(100, baseState.volumePercent + 25 * Swift.min(1, t / 0.6))
            state.volumeDirection = 1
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
                                                   baseState.musicProgressSeconds + 24 * (t / 3.0))
        case .batteryPage:
            state.gear = .d
            state.speedKmh = 42
            state.dockPage = .battery
            state.menuPopT = dockPop(t)
            state.charging = t >= 1.5
            state.batteryPercent = Swift.min(100, baseState.batteryPercent + 0.8 * (t / 3.0))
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
}
