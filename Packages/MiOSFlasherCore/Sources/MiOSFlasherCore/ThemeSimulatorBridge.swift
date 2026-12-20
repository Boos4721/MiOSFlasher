import Foundation

public enum ThemeSimulatorGear: String, CaseIterable, Identifiable, Codable, Sendable {
    case p = "P"
    case n = "N"
    case d = "D"
    case r = "R"
    case h = "H"
    case x1 = "X1"
    case x2 = "X2"

    public var id: String { rawValue }
    public var title: String { rawValue }
}

/// SwiftUI-facing control state for the in-app NTM simulator.
public struct ThemeSimulatorState: Equatable, Sendable {
    public var speedKmh: Double
    public var gear: ThemeSimulatorGear
    public var batteryPercent: Double
    public var charging: Bool
    public var turnLeft: Bool
    public var turnRight: Bool
    public var hazard: Bool
    public var beamOn: Bool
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

    public init(speedKmh: Double = 0,
                gear: ThemeSimulatorGear = .p,
                batteryPercent: Double = 76,
                charging: Bool = false,
                turnLeft: Bool = false,
                turnRight: Bool = false,
                hazard: Bool = false,
                beamOn: Bool = false,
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
                menuPopT: Double = 0,
                settings: ThemeSimulatorSettingsState = ThemeSimulatorSettingsState(),
                musicProgressSeconds: Double = ThemeSimulatorBridge.defaultMusicProgressSeconds,
                inputEvent: Int = 0,
                inputEventCount: Int = 0,
                inputEventLast: Int = 0) {
        self.speedKmh = speedKmh
        self.gear = gear
        self.batteryPercent = batteryPercent
        self.charging = charging
        self.turnLeft = turnLeft
        self.turnRight = turnRight
        self.hazard = hazard
        self.beamOn = beamOn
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
        self.menuPopT = menuPopT
        self.settings = settings
        self.musicProgressSeconds = musicProgressSeconds
        self.inputEvent = inputEvent
        self.inputEventCount = inputEventCount
        self.inputEventLast = inputEventLast
    }

    /// Effective page considering the legacy `naviMode` flag.
    public var effectiveDockPage: ThemeSimulatorDockPage {
        if naviMode { return .navigation }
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
    public let rangeKm: Double
    public let nosPct: Double
    public let gearId: Int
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
}

extension ThemeSimulatorTelemetry: Encodable {
    enum CodingKeys: String, CodingKey {
        case timeSeconds = "time_s"
        case speed
        case powerW = "power_w"
        case peakPwrW = "peak_pwr_w"
        case batPct = "bat_pct"
        case rangeKm = "range_km"
        case nosPct = "nos_pct"
        case gearId = "gear_id"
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
                inputLast: Int? = nil) {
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
    }

    enum CodingKeys: String, CodingKey {
        case dock, pop, modal, cardAnim, standby, setCat, setRow, setFocus, setEdit, setVals
        case inputEvent = "input_event", inputCount = "input_count", inputLast = "input_last"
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
        let gearId: Int
        let ready: Double
        let hill: Double
        let reverseState: Int
        switch state.gear {
        case .p:
            gearId = 0; ready = 0; hill = 0; reverseState = 0
        case .n:
            gearId = 0; ready = 1; hill = 0; reverseState = 0
        case .d:
            gearId = 3; ready = 1; hill = 0; reverseState = 0
        case .r:
            // Reverse via EXT198: GEAR_ID stays D (3), READY=1, EXT198=1.
            gearId = 3; ready = 1; hill = 0; reverseState = 1
        case .h:
            gearId = 0; ready = 0; hill = 1; reverseState = 0
        case .x1:
            gearId = 5; ready = 1; hill = 0; reverseState = 0
        case .x2:
            gearId = 6; ready = 1; hill = 0; reverseState = 0
        }
        let speed: Double
        switch state.gear {
        case .p, .h:
            speed = 0
        case .r:
            speed = Swift.min(Swift.max(0, state.speedKmh), 8)
        default:
            speed = Swift.max(0, state.speedKmh)
        }
        let power: Double
        if speed <= 0.01 {
            power = 0
        } else {
            let base = 380 + speed * 42 + speed * speed * 0.55
            let boost = (state.gear == .x1 || state.gear == .x2) ? 800.0 : 0.0
            power = Swift.min(8000, base + boost)
        }
        let bat = Swift.min(100, Swift.max(0, state.batteryPercent))
        let charging = state.charging ? 1.0 : 0.0
        let hazard = state.hazard
        let turnL = (!hazard && state.turnLeft) ? 1 : 0
        let turnR = (!hazard && state.turnRight) ? 1 : 0
        let volume = Int(Swift.min(100, Swift.max(0, state.volumePercent)).rounded())
        let weather = Swift.min(17, Swift.max(0, state.weatherType))
        let weatherFlag = state.weatherFlag == 0 ? 0 : 1
        let page = state.effectiveDockPage
        let callPopupActive = state.incomingCall || page.usesCallPopup
        let popupActive = callPopupActive
        let contact = state.callContact.isEmpty && callPopupActive
            ? ThemeSimulatorBridge.defaultCallContact
            : state.callContact
        let musicDuration = ThemeSimulatorBridge.musicDurationSeconds
        let musicProgress = Swift.min(musicDuration, Swift.max(0, state.musicProgressSeconds))
        return ThemeSimulatorTelemetry(
            timeSeconds: state.timeSeconds,
            speed: speed,
            powerW: power,
            peakPwrW: Swift.max(power, 0),
            batPct: bat,
            rangeKm: bat * 0.54,
            nosPct: state.gear == .x1 || state.gear == .x2 ? 100 : 80,
            gearId: gearId,
            ready: ready,
            hillHold: hill,
            nitroAct: state.gear == .x2 ? 1 : 0,
            fTpBar: 2.4,
            rTpBar: 2.5,
            fTpTemp: 28,
            rTpTemp: 30,
            ambTemp: 18,
            odoKm: 23720,
            tripKm: 25.5,
            tripSec: 2546,
            avgKmh: 31,
            maxKmh: 58,
            hour: 15,
            minute: 7,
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
            chargeRemMin: state.charging ? Swift.max(0, (100 - bat) / 0.3 / 60.0) : -1,
            bat1Pct: bat,
            bat2Pct: -1,
            hasHwNos: 1,
            signalLvl: 4,
            beamOn: state.beamOn ? 1 : 0,
            indBeamMode: state.beamOn ? 1 : 0,
            indPosLight: state.beamOn ? 0 : 1,
            indAutoLight: 0,
            indCruise: 0,
            indAbsState: 1,
            indSideStand: 0,
            indHeadLock: 0,
            indTpErr: 0,
            indObdFault: 0,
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
            popupLevel: popupActive ? 1 : 0,
            popupSrc: popupActive ? 6 : 0,
            popupId: 0,
            popupTitle: popupActive ? "蓝牙来电" : "",
            popupText: popupActive ? "138****8888 来电" : ""
        )
    }

    public static let defaultCallContact = "驾驶员 (138****8888)"

    public static func renderOptions(for state: ThemeSimulatorState) -> ThemeSimulatorRenderOptions {
        let page = state.effectiveDockPage
        let settings = state.settings
        return ThemeSimulatorRenderOptions(dock: page.dockIndex,
                                           pop: Swift.min(1.0, Swift.max(0, state.menuPopT)),
                                           modal: page.modalProgram,
                                           cardAnim: 1,
                                           standby: false,
                                           setCat: settings.category,
                                           setRow: settings.globalRow,
                                           setEdit: settings.editing ? 1 : 0,
                                           setVals: settings.values,
                                           inputEvent: state.inputEvent > 0 ? state.inputEvent : nil,
                                           inputCount: state.inputEventCount,
                                           inputLast: state.inputEventLast)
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
}
