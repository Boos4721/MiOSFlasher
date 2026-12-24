import Foundation

/// 固件 ABI NR_GEAR_ID：0=P/H、1=A、2=E、3=D、4=S、5=X1、6=X2；R 走 EXT198。
/// 新版固件新增 EXT_GEAR_RAW (199) 原始总线档位：C=1、F=2（另有车型 F=9）；
/// E/D/S 在主题里按 GEAR_ID 回退显示，模拟器分别发送 raw 0/3/4 以便区分。
/// C（滑行）映射 GEAR_ID 3、F（激烈）映射 4，与 D/S 同值，
/// 靠 EXT199 区分，主题据此显示 C/F 或 D/S。E 与 S 是两个独立档位，没有 ES 档。
/// 档位选择器顺序固定为 P R H A E C F D S X1 X2。
public enum ThemeSimulatorGear: String, CaseIterable, Identifiable, Codable, Sendable {
    case p = "P"
    case r = "R"
    case h = "H"
    case a = "A"
    case e = "E"
    case c = "C"
    case f = "F"
    case d = "D"
    case s = "S"
    case x1 = "X1"
    case x2 = "X2"

    public var id: String { rawValue }
    public var title: String { rawValue }

    /// 档位选择器顺序：P R H A E C F D S X1 X2。
    public static let pickerOrder: [ThemeSimulatorGear] = [.p, .r, .h, .a, .e, .c, .f, .d, .s, .x1, .x2]

    /// 选择器副标注（固件映射说明）；无标注返回 nil。
    public var pickerNote: String? {
        switch self {
        case .c: return "固件3·滑行"
        case .f: return "固件4·激烈"
        default: return nil
        }
    }

    /// 固件 NR_GEAR_ID（R 仍返回 D=3，EXT198 由 reverse_state 表示）。
    public var gearId: Int {
        switch self {
        case .p, .h: return 0
        case .a: return 1
        case .e: return 2
        case .d, .r, .c: return 3
        case .s, .f: return 4
        case .x1: return 5
        case .x2: return 6
        }
    }

    /// EXT_GEAR_RAW (199) 原始档位（新版固件）：C=1、F=2 为上游主题
    /// 字节码确认值；E=0、D=3、S=4 与 GEAR_ID 对齐区分；其余档位主题不读 raw，
    /// 发送与 GEAR_ID 相同的值（P/H=0、A=1、R=3、X1=5、X2=6）。
    public var gearRaw: Int {
        switch self {
        case .e: return 0
        case .c: return 1
        case .f: return 2
        case .d: return 3
        case .s: return 4
        case .p, .h: return 0
        case .a: return 1
        case .r: return 3
        case .x1: return 5
        case .x2: return 6
        }
    }
}

/// 模拟器大灯模式（灯光卡：远光/近光/自动）。
/// 下发寄存器：NR_BEAM_ON + EXT_IND_BEAM_MODE (180) + EXT_IND_POS_LIGHT (181)
/// + EXT_IND_AUTO_LIGHT (194)。EXT180 枚举由上游 xiaomi_os 主题字节码反推：
/// 0=关、1=近光、3=远光、4=自动远光（4 且 EXT194=1 显示自动大灯图标）。
public enum ThemeSimulatorLightMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case lowBeam
    case highBeam
    case auto

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .off: return "关"
        case .lowBeam: return "近光"
        case .highBeam: return "远光"
        case .auto: return "自动"
        }
    }
    /// NR_BEAM_ON：大灯点亮（近/远/自动）为 1。
    public var beamOn: Bool { self != .off }
    /// EXT_IND_BEAM_MODE (180)。
    public var indBeamMode: Int {
        switch self {
        case .off: return 0
        case .lowBeam: return 1
        case .highBeam: return 3
        case .auto: return 4
        }
    }
    /// EXT_IND_POS_LIGHT (181)：大灯点亮时示廓/位置灯同步点亮。
    public var indPosLight: Int { self == .off ? 0 : 1 }
    /// EXT_IND_AUTO_LIGHT (194)：自动大灯标志。
    public var indAutoLight: Int { self == .auto ? 1 : 0 }
}

public enum ThemeSimulatorPowerState: String, CaseIterable, Codable, Sendable {
    case on
    case off
    case standbyCharge
}

/// SwiftUI-facing control state for the in-app NTM simulator.
/// Simulator notification/alert scenes (build48). Each case maps onto the
/// firmware ABI notification channels exactly as the real TFT firmware
/// presents them (same table as the web theme editor):
/// - message slots EXT_MSG_* (100-104, 110-119): kind 0=胎压 1=故障
///   2=来电 3=边撑 4=龙头锁, level 0=notice 1=caution 2=critical;
/// - top popup EXT_POPUP_* (130-135): level + src (1=OEM 2=OBD/VCU
///   3=MCU 4=TPMS 5=system 6=BT call 7=local toast) + DYN_POPUP text;
/// - indicator bits EXT_IND_TP_ERR(186) / EXT_IND_OBD_FAULT(187) /
///   EXT_IND_ABS_STATE(189, 4=red fault) / EXT_IND_SIDE_STAND(184) /
///   EXT_IND_HEAD_LOCK(185);
/// - value registers NR_F_TP_BAR(11) / NR_BAT_PCT(5) where the alert is
///   value-driven. Battery/motor overheat and maintenance have no
///   dedicated ABI bit: they surface as kind-1 fault messages plus a
///   specific popup (src 2/3/5), which is how the firmware reports them.
public enum ThemeSimulatorNotification: String, CaseIterable, Equatable, Hashable, Sendable {
    case tirePressure
    case batteryOverheat
    case motorOverheat
    case absFault
    case obdFault
    case lowBattery
    case maintenance
    case sideStand
    case headLock

    public var title: String {
        switch self {
        case .tirePressure: return "胎压报警"
        case .batteryOverheat: return "电池高温报警"
        case .motorOverheat: return "电机过热/故障"
        case .absFault: return "ABS 故障"
        case .obdFault: return "整车故障码"
        case .lowBattery: return "低电量提醒"
        case .maintenance: return "保养提醒"
        case .sideStand: return "边撑未收起"
        case .headLock: return "龙头锁未解锁"
        }
    }

    /// EXT_MSG kind / message-slot index (0...4).
    public var msgKind: Int {
        switch self {
        case .tirePressure: return 0
        case .sideStand: return 3
        case .headLock: return 4
        default: return 1
        }
    }

    /// EXT_MSG level / EXT_POPUP_LEVEL: 0 notice, 1 caution, 2 critical.
    public var level: Int {
        switch self {
        case .maintenance, .headLock: return 0
        case .lowBattery, .sideStand: return 1
        default: return 2
        }
    }

    /// EXT_POPUP_SRC: 2=OBD/VCU, 3=MCU, 4=TPMS, 5=system.
    public var popupSrc: Int {
        switch self {
        case .tirePressure: return 4
        case .motorOverheat: return 3
        case .batteryOverheat, .absFault, .obdFault: return 2
        case .lowBattery, .maintenance, .sideStand, .headLock: return 5
        }
    }

    public var popupId: Int {
        switch self {
        case .tirePressure: return 101
        case .batteryOverheat: return 201
        case .motorOverheat: return 202
        case .absFault: return 203
        case .obdFault: return 204
        case .lowBattery: return 205
        case .maintenance: return 206
        case .sideStand: return 207
        case .headLock: return 208
        }
    }

    public var popupTitle: String {
        switch self {
        case .tirePressure: return "胎压异常预警"
        case .batteryOverheat: return "电池温度过高"
        case .motorOverheat: return "电机温度过高"
        case .absFault: return "ABS 系统故障"
        case .obdFault: return "整车故障码"
        case .lowBattery: return "电量不足"
        case .maintenance: return "保养提醒"
        case .sideStand: return "边撑未收起"
        case .headLock: return "龙头锁已上锁"
        }
    }

    public var popupText: String {
        switch self {
        case .tirePressure: return "前轮 1.8 bar 偏低，请减速并及时检查补气"
        case .batteryOverheat: return "电池温度异常升高，请停车等待冷却"
        case .motorOverheat: return "电机过热保护，请减速或停车冷却"
        case .absFault: return "ABS 自检异常，请谨慎骑行并检修"
        case .obdFault: return "检测到系统预警，请停车检查"
        case .lowBattery: return "当前电量较低，请尽快充电"
        case .maintenance: return "已达保养里程，请预约保养"
        case .sideStand: return "请先收起边撑再启动骑行"
        case .headLock: return "解锁龙头锁后即可切换 READY"
        }
    }

    /// Popup arbitration priority when several alerts are active:
    /// higher level first, then this order.
    public var priority: Int {
        switch self {
        case .tirePressure: return 0
        case .batteryOverheat: return 1
        case .motorOverheat: return 2
        case .absFault: return 3
        case .obdFault: return 4
        case .lowBattery: return 5
        case .sideStand: return 6
        case .maintenance: return 7
        case .headLock: return 8
        }
    }
}

/// 模拟发送的通知类型（build49）：类型决定消息槽 kind 与弹窗 src，
/// 等级由用户另选（0 通知 / 1 警告 / 2 严重）。
public enum ThemeSimulatorSimulatedNotificationType: String, CaseIterable, Identifiable, Sendable {
    case tirePressure
    case fault
    case maintenance
    case sideStand
    case headLock

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .tirePressure: return "胎压"
        case .fault: return "故障"
        case .maintenance: return "保养"
        case .sideStand: return "边撑"
        case .headLock: return "龙头锁"
        }
    }
    public var msgKind: Int {
        switch self {
        case .tirePressure: return 0
        case .fault, .maintenance: return 1
        case .sideStand: return 3
        case .headLock: return 4
        }
    }
    public var popupSrc: Int {
        switch self {
        case .tirePressure: return 4
        case .fault: return 2
        case .maintenance, .sideStand, .headLock: return 5
        }
    }
    public var popupTitle: String {
        switch self {
        case .tirePressure: return "胎压异常预警"
        case .fault: return "整车故障码"
        case .maintenance: return "保养提醒"
        case .sideStand: return "边撑未收起"
        case .headLock: return "龙头锁已上锁"
        }
    }
    public var popupText: String {
        switch self {
        case .tirePressure: return "胎压偏低，请减速并及时检查补气"
        case .fault: return "检测到系统预警，请停车检查"
        case .maintenance: return "已达保养里程，请预约保养"
        case .sideStand: return "请先收起边撑再启动骑行"
        case .headLock: return "解锁龙头锁后即可切换 READY"
        }
    }
}

/// 一条用户模拟发送的通知（build49）：进入消息槽与顶部弹窗，
/// 与报警开关共存；等级更高（或同级）时弹窗优先显示本条，来电仍最高。
public struct ThemeSimulatorSimulatedNotification: Equatable, Sendable {
    public var type: ThemeSimulatorSimulatedNotificationType
    /// 0 通知 / 1 警告 / 2 严重。
    public var level: Int
    public init(type: ThemeSimulatorSimulatedNotificationType, level: Int) {
        self.type = type
        self.level = min(2, max(0, level))
    }
}

public struct ThemeSimulatorState: Equatable, Sendable {
    public var speedKmh: Double
    public var gear: ThemeSimulatorGear
    public var batteryPercent: Double
    /// Odometer reading fed to NR_ODO via the bridge payload.
    public var odoKm: Double
    /// Trip distance fed to NR_TRIP via the bridge payload.
    public var tripKm: Double
    /// Battery pack voltage (V) when known; nil omits `bat_volt_v` from the payload.
    public var batVoltV: Double?
    /// Wall-clock hour/minute shown on the dashboard (0...23 / 0...59).
    public var clockHour: Int
    public var clockMinute: Int
    public var charging: Bool
    /// 动能回收（build64）：开启且行驶中时功率为负，VM 据此推导
    /// EXT287/288 负电流（放电正、回充负），主题靠负功率识别回收。
    public var regenActive: Bool
    /// 回收强度 0...1（UI 百分比），只在 regenActive 时生效。
    public var regenLevel: Double
    public var turnLeft: Bool
    public var turnRight: Bool
    public var hazard: Bool
    /// 大灯模式（关/近光/远光/自动），下发 EXT180/181/194。
    public var lightMode: ThemeSimulatorLightMode
    /// 兼容旧调用：true = 远光，false = 关；读取为大灯是否点亮。
    public var beamOn: Bool {
        get { lightMode.beamOn }
        set { lightMode = newValue ? .highBeam : .off }
    }
    public var musicPlaying: Bool
    public var incomingCall: Bool
    /// EXT285 call state: 0 = idle, 1 = ringing, 2 = in-call.
    public var callState: Int
    /// EXT286 call elapsed seconds.
    public var callElapsedSeconds: Double
    /// Contact shown by the call popup (DYN_POPUP_BODY sub_idx=1).
    public var callContact: String
    public var volumePercent: Double
    public var volumeTrigger: Int
    public var volumeDirection: Int
    public var weatherType: Int
    public var weatherValid: Bool
    /// EXT281 day/night flag: 1 = daytime, 0 = night (matches pure_minimal assumption).
    public var weatherFlag: Int
    public var naviMode: Bool
    public var animationPlaying: Bool
    public var timeSeconds: Double
    /// Active dashboard bottom-dock page.
    public var dockPage: ThemeSimulatorDockPage
    /// Probed dock entries from the loaded theme (home first). Empty means
    /// no theme probe yet: legacy `dockPage` mapping is used.
    public var dockEntries: [ThemeSimulatorDockEntry]
    /// Dock cursor index into `dockEntries` (wraps; 0 = home/cockpit).
    public var dockCursor: Int
    /// Currently open probed dock entry ID; nil = cockpit/home.
    public var activeDockEntryID: String?
    /// Whether the loaded theme provides the call popup page
    /// (`PROG_POPUP` + `FLAG_HAS_POPUP`).
    public var hasCallPopupPage: Bool
    /// Dock pop animation value (0...1); fed to `NR_MENU_POP_T` via `opts.pop`.
    public var menuPopT: Double
    /// Settings page state (`PROG_MODAL_SET`).
    public var settings: ThemeSimulatorSettingsState
    /// Current music playback position in seconds (0...musicDurationSeconds).
    public var musicProgressSeconds: Double
    /// W4 input injection: last injected key event code (0 = none, 1 up, 2 down, 3 confirm, 4 back).
    public var inputEvent: Int
    /// Monotonic count of injected key events.
    public var inputEventCount: Int
    /// Last-injected key event code (persists between events).
    public var inputEventLast: Int
    /// 电源状态：开机 / 关机（黑屏待机）/ 待机充电（PROG_CHARGE 待机态）。
    public var powerState: ThemeSimulatorPowerState
    /// 单调递增的开机请求令牌（变化时 VM 重置并播放 PROG_BOOT）。
    public var bootRequest: Int
    /// 单调递增的跳过开机令牌（变化时 VM 立即跳到驾驶舱）。
    public var bootSkip: Int
    /// 单调递增的设置编辑确认脉冲令牌（0→1 至少一帧→0 的 set_edit 脉冲）。
    public var settingsEditPulse: Int
    /// READY 手动覆盖：nil = 随档位（P/H 关、骑行档开）；非 nil = 用户手动指定，
    /// 换档时由 UI 清除覆盖回到随档位。经 bridge 下发 NR_READY。
    public var readyOverride: Bool?
    /// 当前激活的通知/报警场景（build48 通知组开关）。
    public var activeNotifications: Set<ThemeSimulatorNotification>
    /// 胎压 / 胎温（NR_F_TP_BAR / NR_R_TP_BAR / NR_F_TP_TEMP / NR_R_TP_TEMP）。
    public var frontTirePressureBar: Double
    public var rearTirePressureBar: Double
    public var frontTireTempC: Double
    public var rearTireTempC: Double
    /// 是否有胎压数据（build49）：false = 无 TPMS，胎压/胎温寄存器下发 0，
    /// 主题按无数据隐藏胎压格；true 时滑杆值即寄存器值（低压自动报警）。
    public var tpmsHasData: Bool
    /// 用户模拟发送的通知（build49）；nil = 未发送。
    public var simulatedNotification: ThemeSimulatorSimulatedNotification?

    public init(speedKmh: Double = 0,
                gear: ThemeSimulatorGear = .p,
                batteryPercent: Double = 76,
                odoKm: Double = 23720,
                tripKm: Double = 25.5,
                batVoltV: Double? = nil,
                clockHour: Int = 15,
                clockMinute: Int = 7,
                charging: Bool = false,
                regenActive: Bool = false,
                regenLevel: Double = 0.6,
                turnLeft: Bool = false,
                turnRight: Bool = false,
                hazard: Bool = false,
                beamOn: Bool = false,
                lightMode: ThemeSimulatorLightMode? = nil,
                musicPlaying: Bool = true,
                incomingCall: Bool = false,
                callState: Int = 0,
                callElapsedSeconds: Double = 0,
                callContact: String = "",
                volumePercent: Double = 30,
                volumeTrigger: Int = 0,
                volumeDirection: Int = 0,
                weatherType: Int = 0,
                weatherValid: Bool = true,
                weatherFlag: Int = 1,
                naviMode: Bool = false,
                animationPlaying: Bool = true,
                timeSeconds: Double = 0,
                dockPage: ThemeSimulatorDockPage = .home,
                dockEntries: [ThemeSimulatorDockEntry] = [],
                dockCursor: Int = 0,
                activeDockEntryID: String? = nil,
                hasCallPopupPage: Bool = false,
                menuPopT: Double = 0,
                settings: ThemeSimulatorSettingsState = ThemeSimulatorSettingsState(),
                musicProgressSeconds: Double = ThemeSimulatorBridge.defaultMusicProgressSeconds,
                inputEvent: Int = 0,
                inputEventCount: Int = 0,
                inputEventLast: Int = 0,
                powerState: ThemeSimulatorPowerState = .on,
                bootRequest: Int = 0,
                bootSkip: Int = 0,
                settingsEditPulse: Int = 0,
                readyOverride: Bool? = nil,
                activeNotifications: Set<ThemeSimulatorNotification> = [],
                frontTirePressureBar: Double = 2.4,
                rearTirePressureBar: Double = 2.5,
                frontTireTempC: Double = 28,
                rearTireTempC: Double = 30,
                tpmsHasData: Bool = true,
                simulatedNotification: ThemeSimulatorSimulatedNotification? = nil) {
        self.speedKmh = speedKmh
        self.gear = gear
        self.batteryPercent = batteryPercent
        self.odoKm = odoKm
        self.tripKm = tripKm
        self.batVoltV = batVoltV
        self.clockHour = clockHour
        self.clockMinute = clockMinute
        self.charging = charging
        self.regenActive = regenActive
        self.regenLevel = regenLevel
        self.turnLeft = turnLeft
        self.turnRight = turnRight
        self.hazard = hazard
        self.lightMode = lightMode ?? (beamOn ? .highBeam : .off)
        self.musicPlaying = musicPlaying
        self.incomingCall = incomingCall
        self.callState = callState
        self.callElapsedSeconds = callElapsedSeconds
        self.callContact = callContact
        self.volumePercent = volumePercent
        self.volumeTrigger = volumeTrigger
        self.volumeDirection = volumeDirection
        self.weatherType = weatherType
        self.weatherValid = weatherValid
        self.weatherFlag = weatherFlag
        self.naviMode = naviMode
        self.animationPlaying = animationPlaying
        self.timeSeconds = timeSeconds
        self.dockPage = dockPage
        self.dockEntries = dockEntries
        self.dockCursor = dockCursor
        self.activeDockEntryID = activeDockEntryID
        self.hasCallPopupPage = hasCallPopupPage
        self.menuPopT = menuPopT
        self.settings = settings
        self.musicProgressSeconds = musicProgressSeconds
        self.inputEvent = inputEvent
        self.inputEventCount = inputEventCount
        self.inputEventLast = inputEventLast
        self.powerState = powerState
        self.bootRequest = bootRequest
        self.bootSkip = bootSkip
        self.settingsEditPulse = settingsEditPulse
        self.readyOverride = readyOverride
        self.activeNotifications = activeNotifications
        self.frontTirePressureBar = frontTirePressureBar
        self.rearTirePressureBar = rearTirePressureBar
        self.frontTireTempC = frontTireTempC
        self.rearTireTempC = rearTireTempC
        self.tpmsHasData = tpmsHasData
        self.simulatedNotification = simulatedNotification
    }

    /// 生效的 READY：手动覆盖优先，否则随档位（P/H 关，其余开）。
    public var effectiveReady: Bool {
        if let readyOverride { return readyOverride }
        switch gear {
        case .p, .h: return false
        case .r, .a, .e, .c, .d, .f, .s, .x1, .x2: return true
        }
    }

    /// 生效的动能回收：开关开、READY、未充电、骑行档（A/E/C/D/F/S；
    /// P/H/R/X 氮气档不回收）且车速 > 3 km/h（低速回收自然衰减到零）。
    public var effectiveRegen: Bool {
        guard regenActive, effectiveReady, !effectiveCharging, speedKmh > 3 else { return false }
        switch gear {
        case .a, .e, .c, .d, .f, .s: return true
        case .p, .h, .r, .x1, .x2: return false
        }
    }

    /// 生效的充电状态：关机不充电；待机充电恒为充电；开机跟随充电开关。
    public var effectiveCharging: Bool {
        switch powerState {
        case .off: return false
        case .standbyCharge: return true
        case .on: return charging
        }
    }

    /// Effective page considering the legacy `naviMode` flag and the probed
    /// dock entry when one is open.
    public var effectiveDockPage: ThemeSimulatorDockPage {
        if naviMode { return .navigation }
        if let entry = activeDockEntry { return entry.kind }
        return dockPage
    }

    /// Thumbnail / default cockpit frame: D gear, 42 km/h, battery 86%, daytime.
    public static let cockpitDefault = ThemeSimulatorState(speedKmh: 42,
                                                           gear: .d,
                                                           batteryPercent: 86,
                                                           weatherType: 1,
                                                           weatherValid: true,
                                                           weatherFlag: 1)
}

/// Telemetry payload matching the JS VM's `renderFrame(telem, dt, opts)` keys.
public struct ThemeSimulatorTelemetry: Equatable, Sendable {
    public let timeSeconds: Double
    public let speed: Double
    public let powerW: Double
    public let peakPwrW: Double
    public let batPct: Double
    /// Battery pack voltage (V); encoded as `bat_volt_v` only when non-nil.
    public let batVoltV: Double?
    public let rangeKm: Double
    public let nosPct: Double
    public let gearId: Int
    /// EXT_GEAR_RAW (199) 原始档位，编码为 `gear_raw`。
    public let gearRaw: Int
    public let ready: Double
    public let hillHold: Double
    public let nitroAct: Double
    public let fTpBar: Double
    public let rTpBar: Double
    public let fTpTemp: Double
    public let rTpTemp: Double
    public let ambTemp: Double
    public let odoKm: Double
    public let tripKm: Double
    public let tripSec: Double
    public let avgKmh: Double
    public let maxKmh: Double
    public let hour: Int
    public let minute: Int
    public let btConn: Int
    public let musicConn: Int
    public let musicPlay: Int
    public let musicProg: Double
    public let musicDur: Double
    public let musicRatio: Double
    public let turnL: Int
    public let turnR: Int
    public let hazard: Int
    public let charging: Double
    public let standbyCharging: Double
    public let chargeRemMin: Double
    public let bat1Pct: Double
    public let bat2Pct: Double
    public let hasHwNos: Int
    public let signalLvl: Int
    public let beamOn: Int
    public let indBeamMode: Int
    public let indPosLight: Int
    public let indAutoLight: Int
    public let indCruise: Int
    public let indAbsState: Int
    public let indSideStand: Int
    public let indHeadLock: Int
    public let indTpErr: Int
    public let indObdFault: Int
    public let indHeatedGrip: Int
    public let indBleConn: Int
    public let indGpsBars: Int
    public let indWeatherValid: Int
    public let weatherType: Int
    public let weatherFlag: Int
    public let weatherWarn: Int
    public let reverseState: Int
    public let callState: Int
    public let callElapsedS: Double
    public let callContact: String
    public let volumePct: Int
    public let volumeTrig: Int
    public let volumeDir: Int
    public let popupActive: Int
    public let popupMix: Double
    public let popupLevel: Int
    public let popupSrc: Int
    public let popupId: Int
    public let popupTitle: String
    public let popupText: String
    /// EXT_MSG_VISIBLE_MASK (102): bit per message slot 0...4.
    public let msgVisible: Int
    /// EXT_MSG_SEL (101): selected message index within the visible list.
    public let msgSel: Int
    /// Per-slot EXT_MSG_LEVEL overrides (index 0...4, -1 = VM default).
    public let msgLevels: [Int]
    /// Per-slot DYN_MSG_TITLE overrides (index 0...4, "" = VM default).
    public let msgTitles: [String]
    /// Per-slot DYN_MSG_BODY overrides (index 0...4, "" = VM default).
    public let msgBodies: [String]
}

extension ThemeSimulatorTelemetry: Encodable {
    enum CodingKeys: String, CodingKey {
        case timeSeconds = "time_s"
        case speed
        case powerW = "power_w"
        case peakPwrW = "peak_pwr_w"
        case batPct = "bat_pct"
        case batVoltV = "bat_volt_v"
        case rangeKm = "range_km"
        case nosPct = "nos_pct"
        case gearId = "gear_id"
        case gearRaw = "gear_raw"
        case ready
        case hillHold = "hill_hold"
        case nitroAct = "nitro_act"
        case fTpBar = "f_tp_bar"
        case rTpBar = "r_tp_bar"
        case fTpTemp = "f_tp_temp"
        case rTpTemp = "r_tp_temp"
        case ambTemp = "amb_temp"
        case odoKm = "odo_km"
        case tripKm = "trip_km"
        case tripSec = "trip_sec"
        case avgKmh = "avg_kmh"
        case maxKmh = "max_kmh"
        case hour
        case minute
        case btConn = "bt_conn"
        case musicConn = "music_conn"
        case musicPlay = "music_play"
        case musicProg = "music_prog"
        case musicDur = "music_dur"
        case musicRatio = "music_ratio"
        case turnL = "turn_l"
        case turnR = "turn_r"
        case hazard
        case charging
        case standbyCharging = "standby_charging"
        case chargeRemMin = "charge_rem_min"
        case bat1Pct = "bat1_pct"
        case bat2Pct = "bat2_pct"
        case hasHwNos = "has_hw_nos"
        case signalLvl = "signal_lvl"
        case beamOn = "beam_on"
        case indBeamMode = "ind_beam_mode"
        case indPosLight = "ind_pos_light"
        case indAutoLight = "ind_auto_light"
        case indCruise = "ind_cruise"
        case indAbsState = "ind_abs_state"
        case indSideStand = "ind_side_stand"
        case indHeadLock = "ind_head_lock"
        case indTpErr = "ind_tp_err"
        case indObdFault = "ind_obd_fault"
        case indHeatedGrip = "ind_heated_grip"
        case indBleConn = "ind_ble_conn"
        case indGpsBars = "ind_gps_bars"
        case indWeatherValid = "ind_weather_valid"
        case weatherType = "weather_type"
        case weatherFlag = "weather_flag"
        case weatherWarn = "weather_warn"
        case reverseState = "reverse_state"
        case callState = "call_state"
        case callElapsedS = "call_elapsed_s"
        case callContact = "call_contact"
        case volumePct = "volume_pct"
        case volumeTrig = "volume_trig"
        case volumeDir = "volume_dir"
        case popupActive = "popup_active"
        case popupMix = "popup_mix"
        case popupLevel = "popup_level"
        case popupSrc = "popup_src"
        case popupId = "popup_id"
        case popupTitle = "popup_title"
        case popupText = "popup_text"
        case msgVisible = "msg_visible"
        case msgSel = "msg_sel"
        case msgLevels = "msg_levels"
        case msgTitles = "msg_titles"
        case msgBodies = "msg_bodies"
    }
}

/// Render options passed as the third argument to `NtmVM.renderFrame`.
public struct ThemeSimulatorRenderOptions: Equatable, Sendable, Encodable {
    public var dock: Int
    public var pop: Double
    public var modal: Int?
    public var cardAnim: Double
    public var standby: Bool
    public var setCat: Int?
    public var setRow: Int?
    public var setFocus: Int?
    public var setEdit: Int?
    /// Sparse global-row value overrides; encoded as a JSON object keyed by row index.
    public var setVals: [Int: Int]?
    /// W4 injected key event: {event, count, last}.
    public var inputEvent: Int?
    public var inputCount: Int?
    public var inputLast: Int?
    /// 对齐 Python `render_frame(..., power_on=)`：开机/待机语义（关机时 false）。
    public var powerOn: Bool?
    /// 关机：渲染纯黑待机画面。
    public var powerOff: Bool?
    /// 开机动画请求 / 跳过令牌（变化时 VM 重置/跳过 PROG_BOOT）。
    public var bootRequest: Int?
    public var bootSkip: Int?
    /// 设置页编辑确认脉冲令牌（VM 将其转为 set_edit 0→1（一帧）→0）。
    public var setEditPulse: Int?

    public init(dock: Int = 2,
                pop: Double = 0,
                modal: Int? = nil,
                cardAnim: Double = 1,
                standby: Bool = false,
                setCat: Int? = nil,
                setRow: Int? = nil,
                setFocus: Int? = nil,
                setEdit: Int? = nil,
                setVals: [Int: Int]? = nil,
                inputEvent: Int? = nil,
                inputCount: Int? = nil,
                inputLast: Int? = nil,
                powerOn: Bool? = nil,
                powerOff: Bool? = nil,
                bootRequest: Int? = nil,
                bootSkip: Int? = nil,
                setEditPulse: Int? = nil) {
        self.dock = dock
        self.pop = pop
        self.modal = modal
        self.cardAnim = cardAnim
        self.standby = standby
        self.setCat = setCat
        self.setRow = setRow
        self.setFocus = setFocus
        self.setEdit = setEdit
        self.setVals = setVals
        self.inputEvent = inputEvent
        self.inputCount = inputCount
        self.inputLast = inputLast
        self.powerOn = powerOn
        self.powerOff = powerOff
        self.bootRequest = bootRequest
        self.bootSkip = bootSkip
        self.setEditPulse = setEditPulse
    }

    enum CodingKeys: String, CodingKey {
        case dock, pop, modal, cardAnim, standby, setCat, setRow, setFocus, setEdit, setVals
        case inputEvent = "input_event", inputCount = "input_count", inputLast = "input_last"
        case powerOn, powerOff, bootRequest, bootSkip, setEditPulse
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(dock, forKey: .dock)
        try container.encode(pop, forKey: .pop)
        try container.encodeIfPresent(modal, forKey: .modal)
        try container.encode(cardAnim, forKey: .cardAnim)
        try container.encode(standby, forKey: .standby)
        try container.encodeIfPresent(setCat, forKey: .setCat)
        try container.encodeIfPresent(setRow, forKey: .setRow)
        try container.encodeIfPresent(setFocus, forKey: .setFocus)
        try container.encodeIfPresent(setEdit, forKey: .setEdit)
        if let setVals = setVals {
            var encoded: [String: Int] = [:]
            for (row, value) in setVals {
                encoded[String(row)] = value
            }
            try container.encode(encoded, forKey: .setVals)
        }
        if let inputEvent = inputEvent, inputEvent > 0 {
            try container.encode(inputEvent, forKey: .inputEvent)
            try container.encode(inputCount ?? 0, forKey: .inputCount)
            try container.encode(inputLast ?? inputEvent, forKey: .inputLast)
        }
        try container.encodeIfPresent(powerOn, forKey: .powerOn)
        if powerOff == true { try container.encode(true, forKey: .powerOff) }
        if let bootRequest = bootRequest, bootRequest > 0 {
            try container.encode(bootRequest, forKey: .bootRequest)
        }
        if let bootSkip = bootSkip, bootSkip > 0 {
            try container.encode(bootSkip, forKey: .bootSkip)
        }
        if let setEditPulse = setEditPulse, setEditPulse > 0 {
            try container.encode(setEditPulse, forKey: .setEditPulse)
        }
    }
}

public enum ThemeSimulatorBridge {
    public static let batteryModalProgram = 3 // NTM.PROG_MODAL_PWR
    public static let musicModalProgram = 4 // NTM.PROG_MODAL_MUSIC
    public static let msgModalProgram = 6 // NTM.PROG_MODAL_MSG
    public static let naviModalProgram = 7 // NTM.PROG_MODAL_NAVI
    public static let settingsModalProgram = 9 // NTM.PROG_MODAL_SET
    public static let popupProgram = 10 // NTM.PROG_POPUP
    public static let popupFlag: UInt32 = 1024 // NTM.FLAG_HAS_POPUP
    public static let defaultWarmupFrames = 6
    public static let defaultFrameInterval = 1.0 / 30.0
    public static let defaultMusicProgressSeconds: Double = 92
    public static let musicDurationSeconds: Double = 238

    public static func telemetry(for state: ThemeSimulatorState) -> ThemeSimulatorTelemetry {
        let gearId = state.gear.gearId
        // READY：默认随档位（P/H 关、骑行档开），用户可手动覆盖（readyOverride）。
        let ready: Double = state.effectiveReady ? 1 : 0
        let hill: Double
        let reverseState: Int
        switch state.gear {
        case .p:
            hill = 0; reverseState = 0
        case .h:
            hill = 1; reverseState = 0
        case .r:
            // Reverse via EXT198: GEAR_ID stays D (3), EXT198=1.
            hill = 0; reverseState = 1
        case .a, .e, .c, .f, .d, .s, .x1, .x2:
            hill = 0; reverseState = 0
        }
        let speed: Double
        if !state.effectiveReady {
            // 未 READY 时车辆不可骑行：车速与功率归零（主题 READY 指示熄灭）。
            speed = 0
        } else {
            switch state.gear {
            case .p, .h:
                speed = 0
            case .r:
                speed = Swift.min(Swift.max(0, state.speedKmh), 8)
            default:
                speed = Swift.max(0, state.speedKmh)
            }
        }
        // Per-gear power semantics: A assist crawl (low), E low power, C/D normal,
        // F/S high power, X1/X2 nitro (extra boost); R is a low-speed crawl.
        let powerFactor: Double
        switch state.gear {
        case .p, .h: powerFactor = 0
        case .a: powerFactor = 0.25
        case .e: powerFactor = 0.55
        case .r: powerFactor = 0.5
        case .c, .d: powerFactor = 1.0
        case .f, .s: powerFactor = 1.35
        case .x1: powerFactor = 1.10
        case .x2: powerFactor = 1.25
        }
        let power: Double
        if state.effectiveRegen, speed > 3 {
            // 动能回收：负功率。强度随车速上升、低速衰减；C 滑行档回收弱，
            // F/S 激烈档回收强。42 km/h、D 档、60% 强度约 -850 W，
            // VM 推导 EXT287 约 -15 A，足够主题判定回收（阈值 -100 W）。
            let regenGearFactor: Double
            switch state.gear {
            case .a: regenGearFactor = 0.6
            case .e: regenGearFactor = 0.7
            case .c: regenGearFactor = 0.35
            case .f, .s: regenGearFactor = 1.25
            default: regenGearFactor = 1.0
            }
            let level = Swift.min(1, Swift.max(0, state.regenLevel))
            let taper = Swift.min(1, speed / 18)
            let magnitude = (120 + speed * 26 + speed * speed * 0.12)
                * level * regenGearFactor * taper
            power = -Swift.min(3200, magnitude)
        } else if speed <= 0.01 || powerFactor <= 0 {
            power = 0
        } else {
            let base = 300 + speed * 36 + speed * speed * 0.35
            let nitroBoost = (state.gear == .x1 || state.gear == .x2) ? 800.0 : 0.0
            power = Swift.min(8000, base * powerFactor + nitroBoost)
        }
        let notifications = state.activeNotifications
        // Low-battery alert is value-driven: NR_BAT_PCT drops to 8%.
        let bat = notifications.contains(.lowBattery)
            ? Swift.min(8, Swift.min(100, Swift.max(0, state.batteryPercent)))
            : Swift.min(100, Swift.max(0, state.batteryPercent))
        let charging = state.effectiveCharging ? 1.0 : 0.0
        let standbyCharging: Double = state.powerState == .standbyCharge ? 1.0 : 0.0
        let hazard = state.hazard
        let turnL = (!hazard && state.turnLeft) ? 1 : 0
        let turnR = (!hazard && state.turnRight) ? 1 : 0
        let volume = Int(Swift.min(100, Swift.max(0, state.volumePercent)).rounded())
        let weather = Swift.min(17, Swift.max(0, state.weatherType))
        let weatherFlag = state.weatherFlag == 0 ? 0 : 1
        let page = state.effectiveDockPage
        let callPopupPage = page.usesCallPopup || (state.activeDockEntry?.kind == .phone)
        let callPopupActive = state.incomingCall || callPopupPage
        // Notification popup arbitration: the call popup (src 6) wins;
        // otherwise the highest-level alert shows (priority breaks ties).
        let alertPopup = notifications.sorted {
            $0.level != $1.level ? $0.level > $1.level : $0.priority < $1.priority
        }.first
        // build49 模拟通知：等级不低于最高报警时弹窗显示模拟条。
        let simulated = state.simulatedNotification
        let simulatedWinsPopup = simulated.map { $0.level >= (alertPopup?.level ?? -1) } ?? false
        let popupActive = callPopupActive || alertPopup != nil || simulated != nil
        // Message slots (EXT_MSG_*): one bit per kind; the call occupies
        // kind 2 while ringing / in-call. Per-slot level/title/body come
        // from the highest-priority alert of that kind.
        var msgVisible = 0
        var msgLevels = [Int](repeating: -1, count: 5)
        var msgTitles = [String](repeating: "", count: 5)
        var msgBodies = [String](repeating: "", count: 5)
        for kind in 0...4 {
            let kindAlerts = notifications.filter { $0.msgKind == kind }.sorted {
                $0.level != $1.level ? $0.level > $1.level : $0.priority < $1.priority
            }
            if let lead = kindAlerts.first {
                msgVisible |= (1 << kind)
                msgLevels[kind] = lead.level
                msgTitles[kind] = lead.popupTitle
                msgBodies[kind] = lead.popupText
            }
        }
        if let simulated {
            let kind = simulated.type.msgKind
            msgVisible |= (1 << kind)
            if simulated.level >= msgLevels[kind] {
                msgLevels[kind] = simulated.level
                msgTitles[kind] = simulated.type.popupTitle
                msgBodies[kind] = simulated.type.popupText
            }
        }
        if state.incomingCall || state.callState > 0 {
            msgVisible |= (1 << 2)
        }
        let contact = state.callContact.isEmpty && callPopupActive
            ? ThemeSimulatorBridge.defaultCallContact
            : state.callContact
        // build49 胎压滑杆即寄存器值：无数据下发 0；胎压报警开关把前轮压到 1.8。
        let tpmsFrontBar = state.tpmsHasData
            ? min(4.5, max(0, notifications.contains(.tirePressure)
                ? min(state.frontTirePressureBar, 1.8) : state.frontTirePressureBar)) : 0
        let tpmsRearBar = state.tpmsHasData
            ? min(4.5, max(0, state.rearTirePressureBar)) : 0
        let musicDuration = ThemeSimulatorBridge.musicDurationSeconds
        let musicProgress = Swift.min(musicDuration, Swift.max(0, state.musicProgressSeconds))
        return ThemeSimulatorTelemetry(
            timeSeconds: state.timeSeconds,
            speed: speed,
            powerW: power,
            peakPwrW: Swift.max(power, 0),
            batPct: bat,
            batVoltV: state.batVoltV,
            rangeKm: bat * 0.54,
            nosPct: state.gear == .x1 || state.gear == .x2 ? 100 : 80,
            gearId: gearId,
            gearRaw: state.gear.gearRaw,
            ready: ready,
            hillHold: hill,
            nitroAct: state.gear == .x2 ? 1 : 0,
            fTpBar: tpmsFrontBar,
            rTpBar: tpmsRearBar,
            fTpTemp: state.tpmsHasData ? state.frontTireTempC : 0,
            rTpTemp: state.tpmsHasData ? state.rearTireTempC : 0,
            ambTemp: 18,
            odoKm: state.odoKm,
            tripKm: state.tripKm,
            tripSec: 2546,
            avgKmh: 31,
            maxKmh: 58,
            hour: state.clockHour,
            minute: state.clockMinute,
            btConn: 1,
            musicConn: 1,
            musicPlay: state.musicPlaying ? 1 : 0,
            musicProg: musicProgress,
            musicDur: musicDuration,
            musicRatio: musicDuration > 0 ? musicProgress / musicDuration : 0,
            turnL: turnL,
            turnR: turnR,
            hazard: hazard ? 1 : 0,
            charging: charging,
            standbyCharging: standbyCharging,
            chargeRemMin: charging >= 0.5 ? Swift.max(0, (100 - bat) / 0.3 / 60.0) : -1,
            bat1Pct: bat,
            bat2Pct: -1,
            hasHwNos: 1,
            signalLvl: 4,
            beamOn: state.lightMode.beamOn ? 1 : 0,
            indBeamMode: state.lightMode.indBeamMode,
            indPosLight: state.lightMode.indPosLight,
            indAutoLight: state.lightMode.indAutoLight,
            indCruise: 0,
            indAbsState: notifications.contains(.absFault) ? 4 : 1,
            indSideStand: notifications.contains(.sideStand) ? 1 : 0,
            indHeadLock: notifications.contains(.headLock) ? 1 : 0,
            indTpErr: (notifications.contains(.tirePressure)
                || (state.tpmsHasData && min(tpmsFrontBar, tpmsRearBar) < 1.8)) ? 1 : 0,
            indObdFault: notifications.contains(.obdFault) ? 1 : 0,
            indHeatedGrip: 0,
            indBleConn: 1,
            indGpsBars: 3,
            indWeatherValid: state.weatherValid ? 1 : 0,
            weatherType: weather,
            weatherFlag: weatherFlag,
            weatherWarn: 0,
            reverseState: reverseState,
            callState: Swift.min(2, Swift.max(0, state.callState)),
            callElapsedS: Swift.max(0, state.callElapsedSeconds),
            callContact: contact,
            volumePct: volume,
            volumeTrig: Swift.max(0, state.volumeTrigger),
            volumeDir: state.volumeDirection == 0 ? 0 : 1,
            popupActive: popupActive ? 1 : 0,
            popupMix: popupActive ? 1 : 0,
            popupLevel: callPopupActive ? 1 : (simulatedWinsPopup ? (simulated?.level ?? 0) : (alertPopup?.level ?? 0)),
            popupSrc: callPopupActive ? 6 : (simulatedWinsPopup ? (simulated?.type.popupSrc ?? 0) : (alertPopup?.popupSrc ?? 0)),
            popupId: callPopupActive ? 0 : (simulatedWinsPopup ? 900 : (alertPopup?.popupId ?? 0)),
            popupTitle: callPopupActive ? "蓝牙来电" : (simulatedWinsPopup ? (simulated?.type.popupTitle ?? "") : (alertPopup?.popupTitle ?? "")),
            popupText: callPopupActive ? "138****8888 来电" : (simulatedWinsPopup ? (simulated?.type.popupText ?? "") : (alertPopup?.popupText ?? "")),
            msgVisible: msgVisible,
            msgSel: 0,
            msgLevels: msgLevels,
            msgTitles: msgTitles,
            msgBodies: msgBodies
        )
    }

    public static let defaultCallContact = "驾驶员 (138****8888)"

    public static func renderOptions(for state: ThemeSimulatorState) -> ThemeSimulatorRenderOptions {
        let page = state.effectiveDockPage
        let settings = state.settings
        let powerOff = state.powerState == .off
        let dock: Int
        let modal: Int?
        if !state.dockEntries.isEmpty {
            if let active = state.activeDockEntry {
                dock = active.slot
                modal = active.program
            } else if state.dockPage == .home && !state.naviMode {
                // Cockpit: report the modal cursor slot; home owns no slot,
                // so the cursor must not jump to another page (build36 fix).
                dock = state.reportedDockSlot
                modal = nil
            } else if let modalPage = page.modalProgram,
                      let entry = state.dockEntries.first(where: { $0.program == modalPage }) {
                dock = entry.slot
                modal = modalPage
            } else {
                // Legacy / call-popup page without a probed dock slot.
                dock = state.reportedDockSlot
                modal = page.modalProgram
            }
        } else {
            dock = page.dockIndex
            modal = page.modalProgram
        }
        return ThemeSimulatorRenderOptions(dock: dock,
                                           pop: Swift.min(1.0, Swift.max(0, state.menuPopT)),
                                           modal: modal,
                                           cardAnim: 1,
                                           standby: state.powerState == .standbyCharge,
                                           setCat: settings.category,
                                           setRow: settings.globalRow,
                                           setEdit: settings.editing ? 1 : 0,
                                           setVals: settings.values,
                                           inputEvent: state.inputEvent > 0 ? state.inputEvent : nil,
                                           inputCount: state.inputEventCount,
                                           inputLast: state.inputEventLast,
                                           powerOn: !powerOff,
                                           powerOff: powerOff,
                                           bootRequest: state.bootRequest > 0 ? state.bootRequest : nil,
                                           bootSkip: state.bootSkip > 0 ? state.bootSkip : nil,
                                           setEditPulse: state.settingsEditPulse > 0 ? state.settingsEditPulse : nil)
    }

    public static func encodeTelemetry(_ telemetry: ThemeSimulatorTelemetry) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(telemetry) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func encodeOptions(_ options: ThemeSimulatorRenderOptions) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(options) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func encodeState(_ state: ThemeSimulatorState) -> (telemetryJSON: String, optionsJSON: String) {
        (encodeTelemetry(telemetry(for: state)), encodeOptions(renderOptions(for: state)))
    }

    /// Base64 payload is data-URI/base64 alphabet only, safe inside a JS single-quoted literal.
    public static func loadThemeScript(base64: String) -> String? {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        guard !base64.isEmpty, base64.allSatisfy({ allowed.contains($0) }) else { return nil }
        return "NTMSim.loadThemeBase64('\(base64)')"
    }

    /// JavaScript string literal escaping for JSON payloads passed to evaluateJavaScript.
    public static func jsStringLiteral(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }

    public static func applyStateScript(telemetryJSON: String, optionsJSON: String) -> String {
        "NTMSim.applyState(\(jsStringLiteral(telemetryJSON)), \(jsStringLiteral(optionsJSON)))"
    }

    public static func captureScript(telemetryJSON: String,
                                     optionsJSON: String,
                                     frames: Int = defaultWarmupFrames,
                                     dt: Double = defaultFrameInterval) -> String {
        let safeFrames = Swift.max(1, frames)
        return "NTMSim.captureFrame(\(jsStringLiteral(telemetryJSON)), \(safeFrames), \(dt), \(jsStringLiteral(optionsJSON)))"
    }

    /// 有状态帧捕获会话：同一 VM 跨帧保留 state bank / 开机计时 / 电量曲线等状态。
    public static func captureSessionResetScript() -> String {
        "NTMSim.captureSessionReset()"
    }

    public static func captureSessionStepScript(telemetryJSON: String,
                                                optionsJSON: String,
                                                frames: Int = 1,
                                                dt: Double = defaultFrameInterval) -> String {
        let safeFrames = Swift.max(1, frames)
        return "NTMSim.captureSessionStep(\(jsStringLiteral(telemetryJSON)), \(safeFrames), \(dt), \(jsStringLiteral(optionsJSON)))"
    }

    /// 批量帧捕获脚本（build41）：一次往返渲染多帧，JS 返回原始 RGBA 像素
    /// base64（每行一帧，空行表示与上一帧相同）。`telemetryJSONs` 每项须为
    /// `encodeTelemetry` 产出的 JSON 对象文本。
    public static func captureSessionBatchScript(telemetryJSONs: [String],
                                                 optionsJSONs: [String],
                                                 dt: Double = defaultFrameInterval) -> String {
        let telemArray = "[" + telemetryJSONs.joined(separator: ",") + "]"
        let optsArray = "[" + optionsJSONs.joined(separator: ",") + "]"
        return "NTMSim.captureSessionBatch(\(jsStringLiteral(telemArray)), \(dt), \(jsStringLiteral(optsArray)))"
    }
}
