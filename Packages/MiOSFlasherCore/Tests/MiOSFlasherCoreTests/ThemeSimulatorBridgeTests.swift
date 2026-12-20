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

    func testGearMappingAllSevenGears() {
        func make(_ gear: ThemeSimulatorGear, speed: Double = 30) -> ThemeSimulatorState {
            ThemeSimulatorState(speedKmh: speed, gear: gear)
        }
        let p = ThemeSimulatorBridge.telemetry(for: make(.p))
        XCTAssertEqual(p.gearId, 0); XCTAssertEqual(p.ready, 0); XCTAssertEqual(p.speed, 0)

        let n = ThemeSimulatorBridge.telemetry(for: make(.n))
        XCTAssertEqual(n.gearId, 0); XCTAssertEqual(n.ready, 1); XCTAssertEqual(n.speed, 30)

        let d = ThemeSimulatorBridge.telemetry(for: make(.d))
        XCTAssertEqual(d.gearId, 3); XCTAssertEqual(d.ready, 1); XCTAssertEqual(d.reverseState, 0)

        let r = ThemeSimulatorBridge.telemetry(for: make(.r, speed: 20))
        XCTAssertEqual(r.gearId, 3, "MiOS 1.6.1 reverse keeps GEAR_ID=D")
        XCTAssertEqual(r.ready, 1)
        XCTAssertEqual(r.reverseState, 1)
        XCTAssertEqual(r.speed, 8, "reverse speed clamped to low-speed range")

        let h = ThemeSimulatorBridge.telemetry(for: make(.h))
        XCTAssertEqual(h.gearId, 0); XCTAssertEqual(h.ready, 0); XCTAssertEqual(h.hillHold, 1); XCTAssertEqual(h.speed, 0)

        let x1 = ThemeSimulatorBridge.telemetry(for: make(.x1))
        XCTAssertEqual(x1.gearId, 5); XCTAssertEqual(x1.ready, 1)

        let x2 = ThemeSimulatorBridge.telemetry(for: make(.x2))
        XCTAssertEqual(x2.gearId, 6); XCTAssertEqual(x2.ready, 1); XCTAssertEqual(x2.nitroAct, 1)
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
}
