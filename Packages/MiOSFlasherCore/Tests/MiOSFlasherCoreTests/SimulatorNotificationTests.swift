import XCTest
@testable import MiOSFlasherCore

final class SimulatorNotificationTests: XCTestCase {
    private func telemetry(_ notifications: Set<ThemeSimulatorNotification>,
                           callState: Int = 0,
                           incomingCall: Bool = false) -> ThemeSimulatorTelemetry {
        var state = ThemeSimulatorState.cockpitDefault
        state.activeNotifications = notifications
        state.callState = callState
        state.incomingCall = incomingCall
        return ThemeSimulatorBridge.telemetry(for: state)
    }

    func testNoNotificationsMeansEmptyMessageMaskAndNoPopup() {
        let t = telemetry([])
        XCTAssertEqual(t.msgVisible, 0)
        XCTAssertEqual(t.popupActive, 0)
        XCTAssertEqual(t.popupSrc, 0)
        XCTAssertEqual(t.indTpErr, 0)
        XCTAssertEqual(t.indObdFault, 0)
        XCTAssertEqual(t.indAbsState, 1)
        XCTAssertEqual(t.fTpBar, 2.4, accuracy: 0.001)
        XCTAssertEqual(t.batPct, 86, accuracy: 0.001)
    }

    func testTirePressureMapsToTpmsPopupIndicatorAndLowPressure() {
        let t = telemetry([.tirePressure])
        XCTAssertEqual(t.indTpErr, 1, "EXT186")
        XCTAssertEqual(t.fTpBar, 1.8, accuracy: 0.001, "NR_F_TP_BAR low")
        XCTAssertEqual(t.msgVisible & (1 << 0), 1 << 0, "MSG kind 0 visible")
        XCTAssertEqual(t.msgLevels[0], 2)
        XCTAssertEqual(t.popupActive, 1)
        XCTAssertEqual(t.popupSrc, 4, "EXT_POPUP_SRC TPMS")
        XCTAssertEqual(t.popupLevel, 2)
        XCTAssertEqual(t.popupTitle, "胎压异常预警")
    }

    func testBatteryOverheatMapsToFaultMessageAndVcuPopup() {
        let t = telemetry([.batteryOverheat])
        XCTAssertEqual(t.msgVisible & (1 << 1), 1 << 1, "MSG kind 1 fault")
        XCTAssertEqual(t.msgLevels[1], 2)
        XCTAssertEqual(t.msgTitles[1], "电池温度过高")
        XCTAssertEqual(t.popupSrc, 2, "OBD/VCU")
        XCTAssertEqual(t.popupLevel, 2)
    }

    func testMotorOverheatMapsToMcuPopup() {
        let t = telemetry([.motorOverheat])
        XCTAssertEqual(t.popupSrc, 3, "MCU")
        XCTAssertEqual(t.popupTitle, "电机温度过高")
        XCTAssertEqual(t.msgLevels[1], 2)
    }

    func testAbsFaultSetsRedAbsState() {
        let t = telemetry([.absFault])
        XCTAssertEqual(t.indAbsState, 4, "EXT189 red fault")
        XCTAssertEqual(t.popupTitle, "ABS 系统故障")
    }

    func testObdFaultSetsIndicator() {
        let t = telemetry([.obdFault])
        XCTAssertEqual(t.indObdFault, 1, "EXT187")
        XCTAssertEqual(t.popupTitle, "整车故障码")
    }

    func testLowBatteryDropsBatteryPercent() {
        let t = telemetry([.lowBattery])
        XCTAssertEqual(t.batPct, 8, accuracy: 0.001)
        XCTAssertEqual(t.bat1Pct, 8, accuracy: 0.001)
        XCTAssertEqual(t.popupLevel, 1)
        XCTAssertEqual(t.popupSrc, 5, "system")
        XCTAssertEqual(t.msgLevels[1], 1)
    }

    func testMaintenanceIsNoticeLevel() {
        let t = telemetry([.maintenance])
        XCTAssertEqual(t.popupLevel, 0)
        XCTAssertEqual(t.msgLevels[1], 0)
        XCTAssertEqual(t.popupTitle, "保养提醒")
    }

    func testSideStandAndHeadLockIndicators() {
        let t = telemetry([.sideStand, .headLock])
        XCTAssertEqual(t.indSideStand, 1, "EXT184")
        XCTAssertEqual(t.indHeadLock, 1, "EXT185")
        XCTAssertEqual(t.msgVisible & (1 << 3), 1 << 3)
        XCTAssertEqual(t.msgVisible & (1 << 4), 1 << 4)
        XCTAssertEqual(t.msgLevels[3], 1)
        XCTAssertEqual(t.msgLevels[4], 0)
    }

    func testPopupArbitrationPicksHighestLevelThenPriority() {
        let t = telemetry([.maintenance, .lowBattery, .motorOverheat, .tirePressure])
        XCTAssertEqual(t.popupTitle, "胎压异常预警", "level 2, priority 0 wins")
        let t2 = telemetry([.maintenance, .lowBattery])
        XCTAssertEqual(t2.popupTitle, "电量不足", "level 1 beats level 0")
        XCTAssertEqual(t2.msgLevels[1], 1, "kind-1 slot takes max level")
        XCTAssertEqual(t2.msgTitles[1], "电量不足")
    }

    func testCallPopupWinsOverAlertsAndSetsCallMessageBit() {
        let t = telemetry([.tirePressure], callState: 1, incomingCall: true)
        XCTAssertEqual(t.popupSrc, 6, "BT call wins the popup")
        XCTAssertEqual(t.popupTitle, "蓝牙来电")
        XCTAssertEqual(t.msgVisible & (1 << 2), 1 << 2, "call message kind visible")
        XCTAssertEqual(t.msgVisible & (1 << 0), 1 << 0, "tire message still listed")
        XCTAssertEqual(t.indTpErr, 1, "tire indicator stays on during call")
    }

    func testTourNotificationScenesDriveState() {
        var tour = PreviewTour(baseState: .cockpitDefault)
        tour.start(at: .tireAlert)
        XCTAssertEqual(tour.currentState?.activeNotifications, [.tirePressure])
        tour.start(at: .overheatAlert)
        XCTAssertEqual(tour.currentState?.activeNotifications, [.batteryOverheat])
        _ = tour.tick(dt: 1.6)
        XCTAssertEqual(tour.currentState?.activeNotifications, [.motorOverheat])
        tour.start(at: .faultAlert)
        XCTAssertEqual(tour.currentState?.activeNotifications, [.absFault, .obdFault])
        tour.start(at: .noticeAlert)
        XCTAssertEqual(tour.currentState?.activeNotifications, [.lowBattery, .maintenance])
        XCTAssertEqual(tour.currentState?.batteryPercent, 8)
        tour.start(at: .cruise)
        XCTAssertEqual(tour.currentState?.activeNotifications, [], "non-alert scenes clear notifications")
    }

    // MARK: build49 胎压可调 + 模拟通知

    func testTpmsSlidersDriveRegistersAndLowPressureAlarm() {
        var state = ThemeSimulatorState.cockpitDefault
        state.frontTirePressureBar = 1.6
        state.rearTirePressureBar = 2.9
        state.frontTireTempC = 41
        state.rearTireTempC = 12
        let t = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(t.fTpBar, 1.6, accuracy: 0.001)
        XCTAssertEqual(t.rTpBar, 2.9, accuracy: 0.001)
        XCTAssertEqual(t.fTpTemp, 41, accuracy: 0.001)
        XCTAssertEqual(t.rTpTemp, 12, accuracy: 0.001)
        XCTAssertEqual(t.indTpErr, 1, "below 1.8 bar auto-raises EXT186")
        state.frontTirePressureBar = 2.0
        XCTAssertEqual(ThemeSimulatorBridge.telemetry(for: state).indTpErr, 0,
                       "2.0 bar is low-ish but not an error")
    }

    func testTpmsNoDataZeroesRegistersAndClearsError() {
        var state = ThemeSimulatorState.cockpitDefault
        state.tpmsHasData = false
        state.frontTirePressureBar = 1.2
        let t = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(t.fTpBar, 0, accuracy: 0.001)
        XCTAssertEqual(t.rTpBar, 0, accuracy: 0.001)
        XCTAssertEqual(t.fTpTemp, 0, accuracy: 0.001)
        XCTAssertEqual(t.rTpTemp, 0, accuracy: 0.001)
        XCTAssertEqual(t.indTpErr, 0, "no TPMS hardware means no TP error")
    }

    func testSimulatedNotificationTypeAndLevelReachMsgSlotAndPopup() {
        var state = ThemeSimulatorState.cockpitDefault
        state.simulatedNotification = ThemeSimulatorSimulatedNotification(type: .maintenance, level: 1)
        let t = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(t.msgVisible & (1 << 1), 1 << 1)
        XCTAssertEqual(t.msgLevels[1], 1, "chosen level, not the preset default")
        XCTAssertEqual(t.msgTitles[1], "保养提醒")
        XCTAssertEqual(t.popupActive, 1)
        XCTAssertEqual(t.popupLevel, 1)
        XCTAssertEqual(t.popupSrc, 5)
        XCTAssertEqual(t.popupTitle, "保养提醒")
    }

    func testSimulatedNotificationArbitrationAndCallPriority() {
        var state = ThemeSimulatorState.cockpitDefault
        state.activeNotifications = [.tirePressure]
        state.simulatedNotification = ThemeSimulatorSimulatedNotification(type: .fault, level: 0)
        var t = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(t.popupTitle, "胎压异常预警", "critical alert beats notice-level simulated")
        XCTAssertEqual(t.msgLevels[1], 0, "simulated still listed in its slot")
        state.simulatedNotification = ThemeSimulatorSimulatedNotification(type: .fault, level: 2)
        t = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(t.popupTitle, "整车故障码", "same level: simulated wins")
        state.incomingCall = true
        state.callState = 1
        t = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(t.popupSrc, 6, "call still wins over simulated")
    }

    func testNotificationTelemetryEncodesMsgKeys() throws {
        let t = telemetry([.tirePressure, .maintenance])
        let json = ThemeSimulatorBridge.encodeTelemetry(t)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(object["msg_visible"] as? Int, (1 << 0) | (1 << 1))
        XCTAssertEqual((object["msg_levels"] as? [Int])?.count, 5)
        XCTAssertEqual((object["msg_titles"] as? [String])?[0], "胎压异常预警")
        XCTAssertEqual(object["popup_src"] as? Int, 4)
    }
}
