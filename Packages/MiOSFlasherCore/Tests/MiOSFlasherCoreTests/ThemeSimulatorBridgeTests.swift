import XCTest
@testable import MiOSFlasherCore

final class ThemeSimulatorBridgeTests: XCTestCase {
    private func decode(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("invalid JSON: \(json)")
            return [:]
        }
        return object
    }

    func testDefaultCockpitStateIsD42Battery86Day() {
        let state = ThemeSimulatorState.cockpitDefault
        XCTAssertEqual(state.gear, .d)
        XCTAssertEqual(state.speedKmh, 42)
        XCTAssertEqual(state.batteryPercent, 86)
        XCTAssertEqual(state.weatherFlag, 1)
        let telemetry = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(telemetry.gearId, 3)
        XCTAssertEqual(telemetry.ready, 1)
        XCTAssertEqual(telemetry.speed, 42)
        XCTAssertEqual(telemetry.batPct, 86)
        XCTAssertEqual(telemetry.indWeatherValid, 1)
        XCTAssertEqual(telemetry.weatherFlag, 1)
        XCTAssertGreaterThan(telemetry.powerW, 0)
    }

    func testGearMappingAllElevenGears() {
        func make(_ gear: ThemeSimulatorGear, speed: Double = 30) -> ThemeSimulatorState {
            ThemeSimulatorState(speedKmh: speed, gear: gear)
        }
        XCTAssertEqual(ThemeSimulatorGear.pickerOrder.map(\.rawValue),
                       ["P", "R", "H", "A", "E", "C", "F", "D", "S", "X1", "X2"])
        XCTAssertEqual(ThemeSimulatorGear.allCases, ThemeSimulatorGear.pickerOrder)

        let p = ThemeSimulatorBridge.telemetry(for: make(.p))
        XCTAssertEqual(p.gearId, 0); XCTAssertEqual(p.ready, 0); XCTAssertEqual(p.speed, 0)

        let a = ThemeSimulatorBridge.telemetry(for: make(.a))
        XCTAssertEqual(a.gearId, 1); XCTAssertEqual(a.ready, 1); XCTAssertEqual(a.speed, 30)
        XCTAssertEqual(a.powerW, 0, "A neutral has no drive power")
        XCTAssertEqual(a.nitroAct, 0)

        let e = ThemeSimulatorBridge.telemetry(for: make(.e))
        XCTAssertEqual(e.gearId, 2); XCTAssertEqual(e.ready, 1); XCTAssertEqual(e.reverseState, 0)

        let c = ThemeSimulatorBridge.telemetry(for: make(.c))
        XCTAssertEqual(c.gearId, 3, "MMAX2 C （滑行） maps to firmware GEAR_ID 3")
        XCTAssertEqual(c.ready, 1); XCTAssertEqual(c.reverseState, 0); XCTAssertEqual(c.nitroAct, 0)

        let f = ThemeSimulatorBridge.telemetry(for: make(.f))
        XCTAssertEqual(f.gearId, 4, "MMAX2 F （激烈） maps to firmware GEAR_ID 4")
        XCTAssertEqual(f.ready, 1); XCTAssertEqual(f.reverseState, 0); XCTAssertEqual(f.nitroAct, 0)
        XCTAssertGreaterThan(f.powerW, c.powerW, "F out-powers C at same speed")

        let d = ThemeSimulatorBridge.telemetry(for: make(.d))
        XCTAssertEqual(d.gearId, 3); XCTAssertEqual(d.ready, 1); XCTAssertEqual(d.reverseState, 0)

        let r = ThemeSimulatorBridge.telemetry(for: make(.r, speed: 20))
        XCTAssertEqual(r.gearId, 3, "MiOS 1.6.1 reverse keeps GEAR_ID=D")
        XCTAssertEqual(r.ready, 1)
        XCTAssertEqual(r.reverseState, 1)
        XCTAssertEqual(r.speed, 8, "reverse speed clamped to low-speed range")

        let h = ThemeSimulatorBridge.telemetry(for: make(.h))
        XCTAssertEqual(h.gearId, 0); XCTAssertEqual(h.ready, 0); XCTAssertEqual(h.hillHold, 1); XCTAssertEqual(h.speed, 0)

        let s = ThemeSimulatorBridge.telemetry(for: make(.s))
        XCTAssertEqual(s.gearId, 4); XCTAssertEqual(s.ready, 1)

        let x1 = ThemeSimulatorBridge.telemetry(for: make(.x1))
        XCTAssertEqual(x1.gearId, 5); XCTAssertEqual(x1.ready, 1)
        XCTAssertEqual(x1.nosPct, 100); XCTAssertEqual(x1.nitroAct, 0)

        let x2 = ThemeSimulatorBridge.telemetry(for: make(.x2))
        XCTAssertEqual(x2.gearId, 6); XCTAssertEqual(x2.ready, 1); XCTAssertEqual(x2.nitroAct, 1)
        XCTAssertEqual(x2.nosPct, 100)

        // Per-gear power: A neutral = 0, E low < D normal < S high < X2 nitro.
        let speed = 42.0
        let pe = ThemeSimulatorBridge.telemetry(for: make(.e, speed: speed)).powerW
        let pd = ThemeSimulatorBridge.telemetry(for: make(.d, speed: speed)).powerW
        let ps = ThemeSimulatorBridge.telemetry(for: make(.s, speed: speed)).powerW
        let px1 = ThemeSimulatorBridge.telemetry(for: make(.x1, speed: speed)).powerW
        let px2 = ThemeSimulatorBridge.telemetry(for: make(.x2, speed: speed)).powerW
        XCTAssertGreaterThan(pe, 0)
        XCTAssertLessThan(pe, pd)
        XCTAssertGreaterThan(ps, pd)
        XCTAssertGreaterThan(px1, pd)
        XCTAssertGreaterThan(px2, px1)
    }

    func testPowerStateAndBootOptionEncoding() throws {
        var off = ThemeSimulatorState.cockpitDefault
        off.powerState = .off
        off.charging = true
        XCTAssertFalse(off.effectiveCharging)
        let offTelemetry = ThemeSimulatorBridge.telemetry(for: off)
        XCTAssertEqual(offTelemetry.charging, 0)
        let offOptions = ThemeSimulatorBridge.renderOptions(for: off)
        XCTAssertEqual(offOptions.standby, false)
        XCTAssertEqual(offOptions.powerOn, false)
        XCTAssertEqual(offOptions.powerOff, true)
        let offDecoded = decode(ThemeSimulatorBridge.encodeOptions(offOptions))
        XCTAssertEqual(offDecoded["powerOff"] as? Bool, true)
        XCTAssertEqual(offDecoded["powerOn"] as? Bool, false)

        var standby = ThemeSimulatorState.cockpitDefault
        standby.powerState = .standbyCharge
        XCTAssertTrue(standby.effectiveCharging)
        let standbyTelemetry = ThemeSimulatorBridge.telemetry(for: standby)
        XCTAssertEqual(standbyTelemetry.charging, 1)
        XCTAssertEqual(standbyTelemetry.standbyCharging, 1)
        let standbyOptions = ThemeSimulatorBridge.renderOptions(for: standby)
        XCTAssertEqual(standbyOptions.standby, true)
        XCTAssertEqual(standbyOptions.powerOn, true)
        let standbyDecoded = decode(ThemeSimulatorBridge.encodeOptions(standbyOptions))
        XCTAssertEqual(standbyDecoded["standby"] as? Bool, true)
        XCTAssertEqual(standbyDecoded["powerOn"] as? Bool, true)
        XCTAssertNil(standbyDecoded["powerOff"])
        let telemetryDecoded = decode(ThemeSimulatorBridge.encodeTelemetry(standbyTelemetry))
        XCTAssertEqual(telemetryDecoded["standby_charging"] as? Int, 1)

        var on = ThemeSimulatorState.cockpitDefault
        on.bootRequest = 3
        on.bootSkip = 2
        on.sendSettingsEditPulse()
        let decoded = decode(ThemeSimulatorBridge.encodeOptions(ThemeSimulatorBridge.renderOptions(for: on)))
        XCTAssertEqual(decoded["bootRequest"] as? Int, 3)
        XCTAssertEqual(decoded["bootSkip"] as? Int, 2)
        XCTAssertEqual(decoded["setEditPulse"] as? Int, 1)
        XCTAssertEqual(decoded["setEdit"] as? Int, 0)
        XCTAssertEqual(decoded["powerOn"] as? Bool, true)
        XCTAssertNil(decoded["powerOff"])
    }

    func testSettingsCatalogMatchesSharedJSON() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot.appendingPathComponent("App/Resources/Simulator/settings_defs.json")
        let data = try Data(contentsOf: url)
        let decoded = try ThemeSimulatorSettingsCatalog.decode(data)
        XCTAssertEqual(ThemeSimulatorSettingsCatalog.categories, decoded.categories)
        XCTAssertEqual(ThemeSimulatorSettingsCatalog.definitions, decoded.definitions)
        XCTAssertEqual(decoded.categories.map(\.title), ["车辆控制", "声光与屏幕", "设备信息", "仪表设置"])
        XCTAssertEqual(decoded.categories.map(\.firstRow), [0, 9, 0, 14])
        XCTAssertEqual(decoded.categories.map(\.rowCount), [9, 5, 0, 6])
        XCTAssertEqual(decoded.definitions.count, 20)
        XCTAssertEqual(decoded.definitions.map(\.index), Array(0..<20))
        // Firmware cat3 row semantics: 主题风格=row0, 氮气触发延时=row2, 背景风格=row3, 退出设置=last.
        XCTAssertEqual(decoded.definitions[14].title, "主题风格")
        XCTAssertEqual(decoded.definitions[16].title, "氮气触发延时")
        XCTAssertEqual(decoded.definitions[17].title, "背景风格")
        XCTAssertEqual(decoded.definitions[19].title, "退出设置")
        for definition in decoded.definitions {
            XCTAssertFalse(definition.semantic.isEmpty, "row \(definition.index) needs a semantic hint")
        }
        var settings = ThemeSimulatorSettingsState()
        settings.selectCategory(3)
        let rows = (0..<settings.rowCount).map { index -> Int in
            settings.selectRow(index)
            return settings.globalRow
        }
        XCTAssertEqual(rows, [14, 15, 16, 17, 18, 19])
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .settings
        state.settings = settings
        state.settings.selectRow(3) // 背景风格 → cat3 rowInCategory 3, global row 17
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.setCat, 3)
        XCTAssertEqual(options.setRow, 17)
        XCTAssertEqual(options.setRow, 14 + options.setRow! - 14)
    }

    func testSignalsBeamChargingAndMusicEncoding() {
        var state = ThemeSimulatorState(speedKmh: 42, gear: .d, batteryPercent: 86)
        state.turnLeft = true
        state.beamOn = true
        state.charging = true
        state.musicPlaying = false
        let t = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(t.turnL, 1); XCTAssertEqual(t.turnR, 0); XCTAssertEqual(t.hazard, 0)
        XCTAssertEqual(t.beamOn, 1); XCTAssertEqual(t.indBeamMode, 1); XCTAssertEqual(t.indPosLight, 0)
        XCTAssertEqual(t.charging, 1); XCTAssertGreaterThan(t.chargeRemMin, 0)
        XCTAssertEqual(t.musicPlay, 0)

        state.hazard = true
        let hz = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(hz.hazard, 1)
        XCTAssertEqual(hz.turnL, 0)
        XCTAssertEqual(hz.turnR, 0)
    }

    func testWeatherVolumeNaviAndCallTriggers() {
        var state = ThemeSimulatorState(speedKmh: 42, gear: .d)
        state.weatherType = 12
        state.weatherFlag = 0
        state.volumePercent = 70
        state.volumeTrigger = 3
        state.volumeDirection = 1
        state.naviMode = true
        state.incomingCall = true
        let telemetry = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(telemetry.weatherType, 12)
        XCTAssertEqual(telemetry.weatherFlag, 0)
        XCTAssertEqual(telemetry.volumePct, 70)
        XCTAssertEqual(telemetry.volumeTrig, 3)
        XCTAssertEqual(telemetry.volumeDir, 1)
        XCTAssertEqual(telemetry.popupActive, 1)
        XCTAssertEqual(telemetry.popupMix, 1)
        XCTAssertEqual(telemetry.popupSrc, 6)
        XCTAssertEqual(telemetry.popupTitle, "蓝牙来电")

        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.modal, ThemeSimulatorBridge.naviModalProgram)
        state.naviMode = false
        XCTAssertNil(ThemeSimulatorBridge.renderOptions(for: state).modal)
    }

    func testEncodedJSONUsesVMKeys() {
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(.cockpitDefault)
        let t = decode(telemetryJSON)
        XCTAssertEqual(t["gear_id"] as? Int, 3)
        XCTAssertEqual(t["ready"] as? Double ?? (t["ready"] as? Int).map(Double.init), 1)
        XCTAssertEqual(t["bat_pct"] as? Double, 86)
        XCTAssertEqual(t["weather_flag"] as? Int, 1)
        XCTAssertEqual(t["ind_weather_valid"] as? Int, 1)
        XCTAssertNotNil(t["popup_active"])
        XCTAssertNotNil(t["music_play"])
        XCTAssertNotNil(t["reverse_state"])
        let o = decode(optionsJSON)
        XCTAssertEqual(o["dock"] as? Int, 2)
        XCTAssertEqual(o["standby"] as? Bool, false)
        XCTAssertNil(o["modal"], "非导航模式不传 modal")
        var navi = ThemeSimulatorState.cockpitDefault
        navi.naviMode = true
        let naviOptions = decode(ThemeSimulatorBridge.encodeState(navi).optionsJSON)
        XCTAssertEqual(naviOptions["modal"] as? Int, ThemeSimulatorBridge.naviModalProgram)
    }

    func testCallStateAndElapsedEncodeForExt285And286() {
        var state = ThemeSimulatorState(speedKmh: 42, gear: .d)
        state.callState = 1
        state.callContact = "驾驶员 (138****8888)"
        let ringing = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(ringing.callState, 1)
        XCTAssertEqual(ringing.callElapsedS, 0)
        XCTAssertEqual(ringing.callContact, "驾驶员 (138****8888)")

        state.callState = 2
        state.callElapsedSeconds = 65
        let inCall = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(inCall.callState, 2)
        XCTAssertEqual(inCall.callElapsedS, 65)
        let decoded = decode(ThemeSimulatorBridge.encodeTelemetry(inCall))
        XCTAssertEqual(decoded["call_state"] as? Int, 2)
        XCTAssertEqual(decoded["call_elapsed_s"] as? Double, 65)
        XCTAssertEqual(decoded["call_contact"] as? String, "驾驶员 (138****8888)")

        state.callState = 9
        state.callElapsedSeconds = -3
        let clamped = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(clamped.callState, 2)
        XCTAssertEqual(clamped.callElapsedS, 0)
    }

    func testScriptsAreInjectionSafe() {
        XCTAssertNotNil(ThemeSimulatorBridge.loadThemeScript(base64: "QUJD+/8="))
        XCTAssertNil(ThemeSimulatorBridge.loadThemeScript(base64: "QUJD'); alert(1);//"))
        XCTAssertNil(ThemeSimulatorBridge.loadThemeScript(base64: ""))
        let literal = ThemeSimulatorBridge.jsStringLiteral("a\"b\\c\nd\u{01}")
        XCTAssertEqual(literal, "\"a\\\"b\\\\c\\nd\\u0001\"")
        let script = ThemeSimulatorBridge.applyStateScript(telemetryJSON: "{\"a\":1}", optionsJSON: "{}")
        XCTAssertTrue(script.hasPrefix("NTMSim.applyState("))
        let capture = ThemeSimulatorBridge.captureScript(telemetryJSON: "{}", optionsJSON: "{}", frames: 0, dt: 0.05)
        XCTAssertTrue(capture.contains(", 1, 0.05, "), "frames clamped to >= 1")
    }

    func testDockPageMapsToModalProgramAndDockCursor() {
        let expected: [(ThemeSimulatorDockPage, Int, Int?)] = [
            (.home, 2, nil),
            (.navigation, 0, 7),
            (.music, 1, 4),
            (.settings, 2, 9),
            (.battery, 3, 3),
            (.phone, 4, nil)
        ]
        for (page, dock, modal) in expected {
            var state = ThemeSimulatorState.cockpitDefault
            state.dockPage = page
            let options = ThemeSimulatorBridge.renderOptions(for: state)
            XCTAssertEqual(options.dock, dock, "\(page) dock")
            XCTAssertEqual(options.modal, modal, "\(page) modal")
            let decoded = decode(ThemeSimulatorBridge.encodeOptions(options))
            XCTAssertEqual(decoded["dock"] as? Int, dock)
            XCTAssertEqual(decoded["modal"] as? Int, modal)
            XCTAssertEqual(page.dockIndex, dock)
            XCTAssertEqual(page.modalProgram, modal)
        }
        XCTAssertEqual(ThemeSimulatorBridge.naviModalProgram, 7)
        XCTAssertEqual(ThemeSimulatorBridge.musicModalProgram, 4)
        XCTAssertEqual(ThemeSimulatorBridge.settingsModalProgram, 9)
        XCTAssertEqual(ThemeSimulatorBridge.batteryModalProgram, 3)
        XCTAssertTrue(ThemeSimulatorDockPage.phone.usesCallPopup)
    }

    func testDockPageEncodesPopAndPhoneUsesCallPopup() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .phone
        state.menuPopT = 1.0
        state.callState = 1
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.dock, 4)
        XCTAssertNil(options.modal)
        XCTAssertEqual(options.pop, 1.0, accuracy: 0.0001)
        let decoded = decode(ThemeSimulatorBridge.encodeOptions(options))
        XCTAssertEqual(decoded["pop"] as? Double, 1.0)
        XCTAssertNil(decoded["modal"])

        let telemetry = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(telemetry.popupActive, 1)
        XCTAssertEqual(telemetry.popupSrc, 6)
        XCTAssertEqual(telemetry.callState, 1)
        XCTAssertEqual(telemetry.callContact, ThemeSimulatorBridge.defaultCallContact)

        state.callState = 2
        state.callElapsedSeconds = 33
        let inCall = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(inCall.callState, 2)
        XCTAssertEqual(inCall.callElapsedS, 33)

        var home = ThemeSimulatorState.cockpitDefault
        home.incomingCall = false
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: home).popupActive, 0,
                       "非电话页且无来电时不显示来电弹窗")
        home.naviMode = true
        XCTAssertEqual(home.effectiveDockPage, .navigation, "旧导航开关仍映射到导航页")
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: home).modal,
                       ThemeSimulatorBridge.naviModalProgram)
        home.naviMode = false
        home.dockPage = .settings
        XCTAssertEqual(home.effectiveDockPage, .settings)
    }

    func testSettingsStateClampsPerCategory() {
        var settings = ThemeSimulatorSettingsState()
        XCTAssertEqual(settings.category, 0)
        XCTAssertEqual(settings.rowCount, 9)
        XCTAssertEqual(settings.globalRow, 0)
        settings.moveRow(by: -5)
        XCTAssertEqual(settings.rowInCategory, 0)
        settings.moveRow(by: 100)
        XCTAssertEqual(settings.rowInCategory, 8)
        XCTAssertEqual(settings.globalRow, 8)

        settings.selectCategory(1)
        XCTAssertEqual(settings.rowInCategory, 0)
        XCTAssertEqual(settings.globalRow, 9)
        settings.moveRow(by: 100)
        XCTAssertEqual(settings.rowInCategory, 4)
        XCTAssertEqual(settings.globalRow, 13)

        settings.toggleEditing()
        XCTAssertTrue(settings.editing)
        settings.moveRow(by: -1)
        XCTAssertEqual(settings.rowInCategory, 3)
        XCTAssertFalse(settings.editing)

        settings.selectCategory(2)
        XCTAssertEqual(settings.rowCount, 0)
        XCTAssertEqual(settings.globalRow, 0)
        XCTAssertNil(settings.currentDefinition)
        settings.toggleEditing()
        XCTAssertFalse(settings.editing, "设备信息分类不可编辑")
        settings.moveRow(by: 2)
        XCTAssertEqual(settings.rowInCategory, 0)

        settings.selectCategory(3)
        XCTAssertEqual(settings.firstRow, 14)
        XCTAssertEqual(settings.rowCount, 6)
        settings.moveRow(by: 99)
        XCTAssertEqual(settings.rowInCategory, 5)
        XCTAssertEqual(settings.globalRow, 19)
        settings.selectCategory(99)
        XCTAssertEqual(settings.category, 3)
        XCTAssertEqual(settings.rowInCategory, 0)
        XCTAssertEqual(settings.globalRow, 14)
        settings.selectCategory(-4)
        XCTAssertEqual(settings.category, 0)

        let clampedInit = ThemeSimulatorSettingsState(category: 1, rowInCategory: 99, editing: true)
        XCTAssertEqual(clampedInit.rowInCategory, 4)
        XCTAssertEqual(clampedInit.globalRow, 13)
    }

    func testSettingsValueCyclingPerKind() {
        var settings = ThemeSimulatorSettingsState()
        // toggle (kind 0): 新国标 25 码 关闭/开启
        XCTAssertEqual(settings.value(forRow: 0), 0)
        settings.selectRow(0)
        settings.cycleCurrentValue(by: 1)
        XCTAssertEqual(settings.currentValue, 1)
        XCTAssertEqual(settings.values[0], 1)
        settings.cycleCurrentValue(by: 1)
        XCTAssertEqual(settings.currentValue, 0)
        XCTAssertNil(settings.values[0], "回到默认值后不再保留覆盖")

        // segmented (kind 1): 能量回收 关闭/弱/标准
        settings.selectRow(1)
        XCTAssertEqual(settings.currentValue, 1)
        settings.cycleCurrentValue(by: 1)
        XCTAssertEqual(settings.currentValue, 2)
        settings.cycleCurrentValue(by: 1)
        XCTAssertEqual(settings.currentValue, 0)
        settings.cycleCurrentValue(by: -1)
        XCTAssertEqual(settings.currentValue, 2)
        settings.cycleCurrentValue(by: -1)
        XCTAssertEqual(settings.currentValue, 1)

        // stepper (kind 2): 自动关机 6 options
        settings.selectRow(5)
        XCTAssertEqual(settings.currentOptionCount, 6)
        for _ in 0..<5 { settings.cycleCurrentValue(by: 1) }
        XCTAssertEqual(settings.currentValue, 1)
        settings.cycleCurrentValue(by: -1)
        XCTAssertEqual(settings.currentValue, 0)

        // TCS / ABS toggles and brightness
        settings.setValue(0, forRow: 4)
        XCTAssertEqual(settings.value(forRow: 4), 0)
        settings.setValue(0, forRow: 7)
        XCTAssertEqual(settings.value(forRow: 7), 0)
        XCTAssertEqual(settings.values[4], 0)
        XCTAssertEqual(settings.values[7], 0)
        settings.setValue(9, forRow: 9)
        XCTAssertEqual(settings.value(forRow: 9), 4, "brightness wraps modulo option count")

        // stepper row 18 (external theme, 2 options) and action rows
        settings.selectCategory(3)
        settings.selectRow(4) // row 18
        XCTAssertEqual(settings.globalRow, 18)
        XCTAssertEqual(settings.currentOptionCount, 2)
        settings.cycleCurrentValue(by: 1)
        XCTAssertEqual(settings.currentValue, 0)
        settings.selectRow(5) // row 19 退出设置 (single option)
        XCTAssertEqual(settings.currentOptionCount, 1)
        settings.cycleCurrentValue(by: 1)
        XCTAssertEqual(settings.currentValue, 0)
        settings.selectRow(-100) // clamp inside category
        XCTAssertEqual(settings.rowInCategory, 0)
        XCTAssertEqual(settings.globalRow, 14)
        // action kind with 12 options (row 8 自定义按键) still cycles via host table
        settings.selectCategory(0)
        settings.selectRow(8)
        XCTAssertEqual(ThemeSimulatorSettingsCatalog.definitions[8].kind, .action)
        XCTAssertEqual(settings.currentOptionCount, 12)
        XCTAssertEqual(settings.currentValue, 1)
        settings.cycleCurrentValue(by: 1)
        XCTAssertEqual(settings.currentValue, 2)
        XCTAssertEqual(ThemeSimulatorSettingsCatalog.cycledValue(row: 8, current: 11, by: 1), 0)
    }

    func testSettingsStateEncodesIntoOptions() {
        var state = ThemeSimulatorState.cockpitDefault
        state.dockPage = .settings
        state.settings.selectRow(1)
        state.settings.setCurrentValue(2)
        state.settings.toggleEditing()
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.modal, ThemeSimulatorBridge.settingsModalProgram)
        XCTAssertEqual(options.setCat, 0)
        XCTAssertEqual(options.setRow, 1)
        XCTAssertEqual(options.setEdit, 1)
        XCTAssertEqual(options.setVals, [1: 2])
        let decoded = decode(ThemeSimulatorBridge.encodeOptions(options))
        XCTAssertEqual(decoded["setCat"] as? Int, 0)
        XCTAssertEqual(decoded["setRow"] as? Int, 1)
        XCTAssertEqual(decoded["setEdit"] as? Int, 1)
        let vals = decoded["setVals"] as? [String: Any]
        XCTAssertEqual(vals?["1"] as? Int, 2)

        var plain = ThemeSimulatorState.cockpitDefault
        plain.settings.selectCategory(1)
        plain.settings.selectRow(2)
        let plainDecoded = decode(ThemeSimulatorBridge.encodeOptions(ThemeSimulatorBridge.renderOptions(for: plain)))
        XCTAssertEqual(plainDecoded["setCat"] as? Int, 1)
        XCTAssertEqual(plainDecoded["setRow"] as? Int, 11)
        XCTAssertEqual(plainDecoded["setEdit"] as? Int, 0)
        XCTAssertNotNil(plainDecoded["setVals"])
    }

    func testMusicProgressAndClamping() {
        var state = ThemeSimulatorState.cockpitDefault
        state.musicProgressSeconds = 119
        let telemetry = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(telemetry.musicProg, 119)
        XCTAssertEqual(telemetry.musicDur, 238)
        XCTAssertEqual(telemetry.musicRatio, 0.5, accuracy: 0.0001)

        state.musicProgressSeconds = 999
        let clampedHigh = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(clampedHigh.musicProg, 238)
        XCTAssertEqual(clampedHigh.musicRatio, 1, accuracy: 0.0001)

        state.musicProgressSeconds = -5
        let clampedLow = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(clampedLow.musicProg, 0)
        XCTAssertEqual(clampedLow.musicRatio, 0, accuracy: 0.0001)
    }
}
