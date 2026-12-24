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
    case headlight
    case tireMonitor
    case tireAlert
    case overheatAlert
    case faultAlert
    case noticeAlert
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
        case .headlight: return "灯光/自动大灯"
        case .tireMonitor: return "胎压监测"
        case .tireAlert: return "胎压报警"
        case .overheatAlert: return "高温报警"
        case .faultAlert: return "故障报警"
        case .noticeAlert: return "提醒通知"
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
        case .boot: return 3.4        // 容纳完整开机动画（含 RACE 停顿）再交接
        case .reverse: return 4.0
        case .tireAlert, .overheatAlert, .faultAlert, .noticeAlert: return 2.5
        case .navigation, .settingsPage, .musicPage, .batteryPage, .phonePage: return 2.5
        case .returnCruise: return 2.5
        default: return 3.0
        }
    }
}

/// One preview-tour step: either a fixed narrative scene or a probed dock page.
public struct PreviewTourStep: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case fixed(PreviewTourScene)
        case dock(ThemeSimulatorDockEntry)
    }

    public let kind: Kind
    public let title: String
    public let duration: Double

    public init(kind: Kind, title: String, duration: Double) {
        self.kind = kind
        self.title = title
        self.duration = duration
    }

    /// Legacy scene equivalent (nil for message/trip/custom dock pages).
    public var scene: PreviewTourScene? {
        switch kind {
        case .fixed(let scene):
            return scene
        case .dock(let entry):
            switch entry.kind {
            case .navigation: return .navigation
            case .settings: return .settingsPage
            case .music: return .musicPage
            case .battery: return .batteryPage
            case .phone: return .phonePage
            default: return nil
            }
        }
    }

    public var dockEntry: ThemeSimulatorDockEntry? {
        if case .dock(let entry) = kind { return entry }
        return nil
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
    /// Tour steps: legacy fixed 17 scenes without a probed dock, or fixed
    /// scenes + the loaded theme's probed dock page sequence.
    public let steps: [PreviewTourStep]
    public private(set) var status: PreviewTourStatus
    public private(set) var sceneIndex: Int
    public private(set) var sceneElapsed: Double
    public private(set) var completedLoops: Int
    private var volumeTriggerCounter: Int
    private var bootCounter: Int

    public init(baseState: ThemeSimulatorState = .cockpitDefault) {
        self.baseState = baseState
        self.steps = PreviewTour.buildSteps(baseState: baseState)
        self.status = .inactive
        self.sceneIndex = 0
        self.sceneElapsed = 0
        self.completedLoops = 0
        self.volumeTriggerCounter = baseState.volumeTrigger
        self.bootCounter = 0
    }

    public var sceneCount: Int { steps.count }

    public var currentStep: PreviewTourStep? {
        guard status.isActive, sceneIndex < steps.count else { return nil }
        return steps[sceneIndex]
    }

    public var currentScene: PreviewTourScene? {
        currentStep?.scene
    }

    public var currentStepTitle: String {
        guard status.isActive, sceneIndex < steps.count else { return "" }
        return steps[sceneIndex].title
    }

    public var sceneProgress: Double {
        guard status.isActive, sceneIndex < steps.count else { return 0 }
        let duration = steps[sceneIndex].duration
        return Swift.min(1, Swift.max(0, sceneElapsed / duration))
    }

    /// Telemetry snapshot for the current scene/time, nil in manual mode.
    public var currentState: ThemeSimulatorState? {
        guard status.isActive else { return nil }
        return snapshot()
    }

    public mutating func start(at scene: PreviewTourScene = .boot, elapsed: Double = 0) {
        let found = steps.firstIndex { $0.scene == scene }
        let fallback = Swift.min(Swift.max(0, scene.rawValue), Swift.max(0, steps.count - 1))
        sceneIndex = found ?? fallback
        completedLoops = 0
        volumeTriggerCounter = baseState.volumeTrigger
        bootCounter = 0
        status = .playing
        let duration = steps[sceneIndex].duration
        sceneElapsed = Swift.min(Swift.max(0, elapsed), Swift.max(0, duration - 0.000_001))
        if steps[sceneIndex].scene == .volumeHUD {
            volumeTriggerCounter += 1 + PreviewTour.volumeStepTimes.filter { $0 <= sceneElapsed + 1e-9 }.count
        }
        if steps[sceneIndex].scene == .boot {
            bootCounter += 1
        }
    }

    public mutating func start(atStepIndex index: Int, elapsed: Double = 0) {
        guard !steps.isEmpty else { return }
        sceneIndex = Swift.min(Swift.max(0, index), steps.count - 1)
        completedLoops = 0
        volumeTriggerCounter = baseState.volumeTrigger
        bootCounter = 0
        status = .playing
        let duration = steps[sceneIndex].duration
        sceneElapsed = Swift.min(Swift.max(0, elapsed), Swift.max(0, duration - 0.000_001))
        if steps[sceneIndex].scene == .volumeHUD {
            volumeTriggerCounter += 1 + PreviewTour.volumeStepTimes.filter { $0 <= sceneElapsed + 1e-9 }.count
        }
        if steps[sceneIndex].scene == .boot {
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
            let step = steps[sceneIndex]
            let duration = step.duration
            let oldElapsed = sceneElapsed
            let stepDelta = Swift.min(remaining, Swift.max(0, duration - oldElapsed))
            let newElapsed = oldElapsed + stepDelta
            if step.scene == .volumeHUD {
                let crossed = PreviewTour.volumeStepTimes.filter { $0 > oldElapsed + 1e-9 && $0 <= newElapsed + 1e-9 }.count
                volumeTriggerCounter += crossed
            }
            sceneElapsed = newElapsed
            remaining -= stepDelta
            if sceneElapsed >= duration - 1e-9 {
                sceneElapsed = 0
                advanceScene()
            }
        }
        return snapshot()
    }

    private mutating func advanceScene() {
        if sceneIndex + 1 >= steps.count {
            sceneIndex = 0
            completedLoops += 1
        } else {
            sceneIndex += 1
        }
        let step = steps[sceneIndex]
        if step.scene == .volumeHUD {
            volumeTriggerCounter += 1
        }
        if step.scene == .boot {
            bootCounter += 1
        }
    }

    public static func buildSteps(baseState: ThemeSimulatorState) -> [PreviewTourStep] {
        guard !baseState.dockEntries.isEmpty else {
            // Legacy fixed sequence without a probed dock. The standalone
            // phone page is intentionally absent: incoming-call + in-call
            // scenes already cover the call UI, so a separate phone page
            // would repeat the same content.
            return PreviewTourScene.allCases.filter { $0 != .phonePage }.map {
                PreviewTourStep(kind: .fixed($0), title: $0.title, duration: $0.duration)
            }
        }
        func fixed(_ scene: PreviewTourScene) -> PreviewTourStep {
            PreviewTourStep(kind: .fixed(scene), title: scene.title, duration: scene.duration)
        }
        var steps: [PreviewTourStep] = [
            fixed(.boot), fixed(.cruise), fixed(.boost), fixed(.shift),
            fixed(.reverse), fixed(.charging)
        ]
        if baseState.hasCallPopupPage {
            steps.append(fixed(.incomingCall))
            steps.append(fixed(.inCall))
        }
        steps.append(fixed(.volumeHUD))
        steps.append(fixed(.signals))
        steps.append(fixed(.headlight))
        steps.append(fixed(.tireMonitor))
        steps.append(fixed(.tireAlert))
        steps.append(fixed(.overheatAlert))
        steps.append(fixed(.faultAlert))
        steps.append(fixed(.noticeAlert))
        // Dock pages come from the probed theme entries (navigation,
        // messages, music, settings, battery, trip, custom) — each page
        // appears exactly once here; the fixed narrative scenes above do
        // not repeat them, and there is no separate phone page (the
        // ringing + in-call scenes already cover the call UI).
        for entry in baseState.dockEntries where !entry.isHome && entry.kind != .phone {
            steps.append(PreviewTourStep(kind: .dock(entry),
                                         title: dockStepTitle(entry),
                                         duration: PreviewTourScene.settingsPage.duration))
        }
        steps.append(fixed(.nightMode))
        steps.append(fixed(.returnCruise))
        return steps
    }

    public static func dockStepTitle(_ entry: ThemeSimulatorDockEntry) -> String {
        switch entry.kind {
        case .navigation: return "导航投屏"
        case .settings: return "设置页"
        case .music: return "音乐页"
        case .battery: return "\(entry.title)页"
        case .messages: return "消息页"
        case .trip: return "行程页"
        case .phone: return "电话页"
        case .home: return entry.title
        case .custom: return entry.title
        }
    }

    private func snapshot() -> ThemeSimulatorState {
        var state = baseState
        state.charging = false
        // 回收默认关，只在减速幕（换挡尾段 / 回驾驶舱）按脚本打开，
        // 演示视频里能看到负功率与负电流，不污染其它幕。
        state.regenActive = false
        state.regenLevel = 0.6
        state.turnLeft = false
        state.turnRight = false
        state.hazard = false
        state.activeNotifications = []
        state.lightMode = .off
        state.tpmsHasData = true
        state.frontTirePressureBar = baseState.frontTirePressureBar
        state.rearTirePressureBar = baseState.rearTirePressureBar
        state.simulatedNotification = nil
        state.incomingCall = false
        state.naviMode = false
        state.callState = 0
        state.callElapsedSeconds = 0
        state.callContact = ""
        state.volumeDirection = 0
        state.volumeTrigger = volumeTriggerCounter
        state.dockPage = .home
        state.dockCursor = 0
        state.activeDockEntryID = nil
        state.dockEntries = baseState.dockEntries
        state.hasCallPopupPage = baseState.hasCallPopupPage
        state.menuPopT = 0
        state.musicProgressSeconds = baseState.musicProgressSeconds
        state.powerState = .on
        state.readyOverride = nil
        state.bootRequest = baseState.bootRequest + bootCounter
        state.bootSkip = baseState.bootSkip
        state.settingsEditPulse = baseState.settingsEditPulse
        state.settings = ThemeSimulatorSettingsState(category: 0,
                                                     rowInCategory: 0,
                                                     editing: false,
                                                     values: baseState.settings.values)

        let step = steps[sceneIndex]
        let t = Swift.min(Swift.max(0, sceneElapsed), step.duration)
        if case .dock(let entry) = step.kind {
            return snapshotDockEntry(state: state, entry: entry, t: t, duration: step.duration)
        }
        guard let scene = step.scene else { return state }
        switch scene {
        case .boot:
            // 开机动画由 VM 的 PROG_BOOT 按真实 2.80s 时序播放，随后自动交接驾驶舱。
            // 开机期间 READY 未点亮（P 档），巡航幕开头再点亮 READY 后起步。
            state.gear = .p
            state.readyOverride = false
            state.speedKmh = 0
        case .cruise:
            // 开机 → READY 点亮 → 巡航：前 0.9s 停在 P 档 READY 熄灭，
            // 随后 READY 点亮、挂 D 起步，车速曲线压缩到剩余时长（终点仍 88）。
            if t < 0.9 {
                state.gear = .p
                state.readyOverride = false
                state.speedKmh = 0
            } else {
                state.gear = .d
                state.readyOverride = true
                state.speedKmh = cruiseSpeed((t - 0.9) / 2.1 * 3.0)
            }
        case .boost:
            state.gear = .d
            state.speedKmh = boostSpeed(t)
        case .shift:
            let info = gearScene(t)
            state.gear = info.gear
            state.speedKmh = info.speed
            if t >= 2.0 {
                // 换挡尾段 104→0 减速：动能回收渐入（0.25s 淡入避免功率跳变），
                // 低速时桥接层自动衰减，刹停不残留负功率。
                state.regenActive = true
                state.regenLevel = (baseState.regenActive ? Swift.max(baseState.regenLevel, 0.85) : 0.85) * Swift.min(1, (t - 2.0) / 0.25)
            }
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
        case .headlight:
            state.gear = .d
            state.speedKmh = 42
            // 近光 → 远光 → 自动大灯（EXT180/181/194 全覆盖）。
            state.lightMode = t < 1.0 ? .lowBeam : (t < 2.0 ? .highBeam : .auto)
        case .tireMonitor:
            state.gear = .d
            state.speedKmh = 42
            if t >= 1.5 {
                // 无 TPMS 数据：主题应自动隐藏胎压格（随后胎压报警幕再展示低压）。
                state.tpmsHasData = false
            }
        case .tireAlert:
            state.gear = .d
            state.speedKmh = 42
            state.activeNotifications = [.tirePressure]
        case .overheatAlert:
            state.gear = .d
            state.speedKmh = 42
            // 前半电池高温、后半电机过热：两类高温弹窗各展示一次。
            state.activeNotifications = t < 1.25 ? [.batteryOverheat] : [.motorOverheat]
        case .faultAlert:
            state.gear = .d
            state.speedKmh = 42
            state.activeNotifications = [.absFault, .obdFault]
        case .noticeAlert:
            state.gear = .d
            state.speedKmh = 42
            state.activeNotifications = [.lowBattery, .maintenance]
            state.simulatedNotification = ThemeSimulatorSimulatedNotification(type: .maintenance, level: 0)
            state.batteryPercent = 8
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
            settings.setEditing(t >= 1.8 && t < 2.3)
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
                state.lightMode = .auto
            } else {
                state.weatherFlag = 1
                state.weatherType = 1
            }
        case .returnCruise:
            state.gear = .d
            if t < 1.5 {
                state.speedKmh = 42
            } else {
                // 回驾驶舱减速段即回收展示：42→0 减速时回收渐入，
                // 低速自动衰减，演示视频结尾能看清负功率收尾。
                state.speedKmh = 42 * Swift.max(0, 1 - (t - 1.5))
                state.regenActive = true
                state.regenLevel = (baseState.regenActive ? Swift.max(baseState.regenLevel, 0.75) : 0.75) * Swift.min(1, (t - 1.5) / 0.25)
            }
        }
        return state
    }

    private func snapshotDockEntry(state input: ThemeSimulatorState,
                                   entry: ThemeSimulatorDockEntry,
                                   t: Double,
                                   duration: Double) -> ThemeSimulatorState {
        var state = input
        state.gear = .d
        state.speedKmh = 42
        if let index = baseState.dockEntries.firstIndex(where: { $0.id == entry.id }) {
            state.dockCursor = index
        }
        state.activeDockEntryID = entry.id
        state.dockPage = entry.kind
        state.naviMode = (entry.kind == .navigation)
        state.menuPopT = dockPop(t)
        switch entry.kind {
        case .settings:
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
            settings.setEditing(t >= 1.8 && t < 2.3)
            state.settings = settings
        case .music:
            state.musicPlaying = true
            let durationMusic = ThemeSimulatorBridge.musicDurationSeconds
            let fraction = duration > 0 ? t / duration : 0
            state.musicProgressSeconds = Swift.min(durationMusic,
                                                   baseState.musicProgressSeconds + 24 * fraction)
        case .battery:
            let fraction = duration > 0 ? t / duration : 0
            state.batteryPercent = Swift.min(100, baseState.batteryPercent + 0.8 * fraction)
        default:
            break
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

    /// 换挡幕：A → E → C → F → D → S → X1 → X2，速度 94 → 104，尾部 1s 减速到 0 并回到 D。
    private func gearScene(_ t: Double) -> (gear: ThemeSimulatorGear, speed: Double) {
        // Gear progression A→E→C→F→D→S→X1→X2 (C/F are the MMAX2
        // coast/furious gears on firmware IDs 3/4), then decelerate in D
        // so the reverse scene starts from a standstill.
        let bounds: [(end: Double, gear: ThemeSimulatorGear, from: Double, to: Double)] = [
            (0.25, .a, 94, 95),
            (0.50, .e, 95, 97),
            (0.75, .c, 97, 99),
            (1.00, .f, 99, 101),
            (1.25, .d, 101, 102),
            (1.50, .s, 102, 104),
            (1.75, .x1, 104, 104),
            (2.00, .x2, 104, 104),
        ]
        var start = 0.0
        for bound in bounds {
            if t < bound.end {
                let k = (t - start) / (bound.end - start)
                return (bound.gear, bound.from + (bound.to - bound.from) * k)
            }
            start = bound.end
        }
        let x2End = 2.00
        if true {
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
