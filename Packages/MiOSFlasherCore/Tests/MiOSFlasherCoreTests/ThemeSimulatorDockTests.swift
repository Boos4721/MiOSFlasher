import XCTest
@testable import MiOSFlasherCore

final class ThemeSimulatorDockTests: XCTestCase {
    private let evaPrograms: Set<Int> = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    private let minimalPrograms: Set<Int> = [0, 1, 3, 4, 6, 7, 9, 10]

    private func evaProbe() -> ThemeSimulatorDockProbeResult {
        ThemeSimulatorDockProbe.probe(
            programs: evaPrograms,
            flags: 0x1dff,
            probedOrder: [6, 7, 3, 4, 5, 9],
            labels: [6: "消息", 7: "导航", 3: "同步率", 4: "音乐", 5: "行程", 9: "设置"]
        )
    }

    private func minimalProbe() -> ThemeSimulatorDockProbeResult {
        ThemeSimulatorDockProbe.probe(
            programs: minimalPrograms,
            flags: 0x1ded,
            probedOrder: [6, 7, 4, 9, 3],
            labels: [6: "消息", 7: "导航", 4: "音乐", 9: "设置", 3: "电量"]
        )
    }

    // MARK: Program probe → dock entries

    func testEVALikeProbeMatchesThemeDockOrderAndLabels() {
        let result = evaProbe()
        XCTAssertEqual(result.entries.map(\.title), ["仪表", "消息", "导航", "同步率", "音乐", "行程", "设置"])
        XCTAssertEqual(result.entries.map(\.program), [nil, 6, 7, 3, 4, 5, 9])
        XCTAssertEqual(result.entries.map(\.kind), [.home, .messages, .navigation, .battery, .music, .trip, .settings])
        XCTAssertEqual(result.entries.dropFirst().map(\.slot), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(result.entries.first?.slot, -1, "home owns no NR_DOCK_CURSOR slot")
        XCTAssertEqual(result.entries.first, .home())
        XCTAssertTrue(result.hasCallPopupPage)
        XCTAssertFalse(result.entries.contains { $0.kind == .phone })
    }

    func testMinimalLikeProbeMatchesThemeDockOrderWithoutPhoneOrTrip() {
        let result = minimalProbe()
        XCTAssertEqual(result.entries.map(\.title), ["仪表", "消息", "导航", "音乐", "设置", "电量"])
        XCTAssertEqual(result.entries.map(\.program), [nil, 6, 7, 4, 9, 3])
        XCTAssertEqual(result.entries.dropFirst().map(\.slot), [0, 1, 2, 3, 4])
        XCTAssertFalse(result.entries.contains { $0.kind == .phone })
        XCTAssertFalse(result.entries.contains { $0.kind == .trip })
        XCTAssertTrue(result.hasCallPopupPage)
    }

    func testMinimalSubsetFallsBackToCanonicalABIOrderAndNeverFakesPages() {
        let result = ThemeSimulatorDockProbe.probe(programs: [1, 6, 7], flags: 0x40)
        XCTAssertEqual(result.entries.map(\.title), ["仪表", "消息", "导航"])
        XCTAssertEqual(result.entries.map(\.program), [nil, 6, 7])
        XCTAssertEqual(result.entries.dropFirst().map(\.slot), [0, 1])
        XCTAssertEqual(result.entries.first?.slot, -1)
        XCTAssertFalse(result.hasCallPopupPage)

        // Only home when no modal program exists at all.
        let empty = ThemeSimulatorDockProbe.probe(programs: [0, 1, 8], flags: 0x1ff)
        XCTAssertEqual(empty.entries, [.home()])
        XCTAssertFalse(empty.hasCallPopupPage)
    }

    func testCanonicalOrderForAllKnownModalsWhenProbeOrderMissing() {
        let result = ThemeSimulatorDockProbe.probe(programs: evaPrograms, flags: 0x15ff)
        XCTAssertEqual(result.entries.map(\.program), [nil, 6, 7, 3, 4, 5, 9])
        // 同步率 label is only known when supplied; default semantic is 电量.
        XCTAssertEqual(result.entries.map(\.title), ["仪表", "消息", "导航", "电量", "音乐", "行程", "设置"])
    }

    func testUnknownProgramIDGetsGenericLabelAndOpensThatModal() {
        let result = ThemeSimulatorDockProbe.probe(programs: [1, 6, 15], flags: 0)
        XCTAssertEqual(result.entries.map(\.title), ["仪表", "消息", "程序 15"])
        let unknown = result.entries.last!
        XCTAssertEqual(unknown.kind, .custom)
        XCTAssertEqual(unknown.program, 15)
        XCTAssertEqual(unknown.id, "program:15")
        XCTAssertEqual(unknown.slot, 1)

        var state = ThemeSimulatorState.cockpitDefault
        state.applyDockLayout(result)
        XCTAssertTrue(state.openDockEntry(id: "program:15"))
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.modal, 15)
        XCTAssertEqual(options.dock, 1)
        XCTAssertEqual(state.effectiveDockPage, .custom)
    }

    func testCallPopupRequiresBothProgramAndFlag() {
        let missingFlag = ThemeSimulatorDockProbe.probe(programs: [1, 6, 10], flags: 0)
        XCTAssertFalse(missingFlag.hasCallPopupPage)
        let missingProgram = ThemeSimulatorDockProbe.probe(programs: [1, 6], flags: 0x400)
        XCTAssertFalse(missingProgram.hasCallPopupPage)
        let present = ThemeSimulatorDockProbe.probe(programs: [1, 6, 10], flags: 0x400)
        XCTAssertTrue(present.hasCallPopupPage)
    }

    // MARK: Cursor / confirm / back state machine

    func testCursorWrapsAcrossProbedEntriesAndConfirmOpensPage() {
        let result = minimalProbe()
        var state = ThemeSimulatorState.cockpitDefault
        state.applyDockLayout(result)
        // Cursor starts on the first modal entry; home owns no cursor slot.
        XCTAssertEqual(state.dockCursorEntry?.title, "消息")
        XCTAssertEqual(state.reportedDockSlot, 0)

        // Wheel up wraps to the last modal entry (电量), never landing on home.
        let wrapBack = SimulatorInputInjector.inject(.wheelUp, into: state)
        XCTAssertTrue(wrapBack.handled)
        XCTAssertEqual(wrapBack.state.dockCursorEntry?.title, "电量")
        XCTAssertEqual(wrapBack.state.dockCursorEntry?.slot, 4)
        XCTAssertNil(wrapBack.state.activeDockEntryID, "moving cursor on cockpit must not open a page")

        // Wheel down wraps back to the first modal entry (消息), skipping home.
        let wrapForward = SimulatorInputInjector.inject(.wheelDown, into: wrapBack.state)
        XCTAssertEqual(wrapForward.state.dockCursorEntry?.title, "消息")

        // Confirm opens 消息.
        let toMsg = wrapForward
        let opened = SimulatorInputInjector.inject(.confirm, into: toMsg.state)
        XCTAssertTrue(opened.handled)
        XCTAssertEqual(opened.state.activeDockEntryID, "program:6")
        XCTAssertEqual(opened.state.effectiveDockPage, .messages)
        let options = ThemeSimulatorBridge.renderOptions(for: opened.state)
        XCTAssertEqual(options.modal, 6, "消息 opens PROG_MODAL_MSG")
        XCTAssertEqual(options.dock, 0)

        // Back returns to cockpit; the modal cursor is preserved (home owns
        // no slot), so the reported cursor stays on 消息 instead of jumping
        // to the power page (build36 home-cursor regression).
        let back = SimulatorInputInjector.inject(.back, into: opened.state)
        XCTAssertTrue(back.handled)
        XCTAssertNil(back.state.activeDockEntryID)
        XCTAssertEqual(back.state.effectiveDockPage, .home)
        XCTAssertEqual(back.state.dockCursorEntry?.title, "消息")
        let cockpitOptions = ThemeSimulatorBridge.renderOptions(for: back.state)
        XCTAssertNil(cockpitOptions.modal)
        XCTAssertEqual(cockpitOptions.dock, 0)
    }

    func testHomeEntryNeverShiftsCursorOntoPowerPage() {
        // Six-slot EVA-like dock: 消息0 导航1 同步率2 音乐3 行程4 设置5.
        var state = ThemeSimulatorState.cockpitDefault
        state.applyDockLayout(evaProbe())
        for entry in state.dockEntries where !entry.isHome {
            XCTAssertTrue(state.openDockEntry(id: entry.id))
            var options = ThemeSimulatorBridge.renderOptions(for: state)
            XCTAssertEqual(options.modal, entry.program, "\(entry.title) opens its own page")
            XCTAssertEqual(options.dock, entry.slot, "\(entry.title) slot")
            // Home returns to cockpit without opening/shifting to power.
            XCTAssertFalse(state.openDockEntry(id: ThemeSimulatorDockEntry.homeID))
            options = ThemeSimulatorBridge.renderOptions(for: state)
            XCTAssertNil(options.modal, "home must not open a modal page")
            XCTAssertEqual(options.dock, entry.slot, "home preserves the \(entry.title) cursor slot")
            XCTAssertEqual(state.effectiveDockPage, .home)
        }
        // Minimal dock: selecting 仪表 after 电量 must not reopen 电量.
        var minimal = ThemeSimulatorState.cockpitDefault
        minimal.applyDockLayout(minimalProbe())
        XCTAssertTrue(minimal.openDockEntry(id: "program:3"))
        XCTAssertFalse(minimal.openDockEntry(id: ThemeSimulatorDockEntry.homeID))
        let options = ThemeSimulatorBridge.renderOptions(for: minimal)
        XCTAssertNil(options.modal)
        XCTAssertEqual(options.dock, 4)
    }

    func testCockpitCursorHighlightsSlotWithoutOpeningModal() {
        let result = evaProbe()
        var state = ThemeSimulatorState.cockpitDefault
        state.applyDockLayout(result)
        // Cursor starts on 消息 (slot 0); home contributes no slot.
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: state).dock, 0)
        XCTAssertNil(ThemeSimulatorBridge.renderOptions(for: state).modal)

        state.dockCursor = 4 // 音乐: entries are home, 消息(0), 导航(1), 同步率(2), 音乐(3), ...
        let entry = state.dockCursorEntry!
        XCTAssertEqual(entry.title, "音乐")
        XCTAssertEqual(entry.slot, 3)
        let options = ThemeSimulatorBridge.renderOptions(for: state)
        XCTAssertEqual(options.dock, 3)
        XCTAssertNil(options.modal)
    }

    func testProbedEntrySlotsDriveBridgeOptions() {
        let result = minimalProbe()
        var state = ThemeSimulatorState.cockpitDefault
        state.applyDockLayout(result)
        for entry in result.entries where !entry.isHome {
            XCTAssertTrue(state.openDockEntry(id: entry.id))
            let options = ThemeSimulatorBridge.renderOptions(for: state)
            XCTAssertEqual(options.modal, entry.program, "\(entry.title) modal")
            XCTAssertEqual(options.dock, entry.slot, "\(entry.title) dock slot")
        }
        // Music sits at slot 2 in pure_minimal (messages/navi/music/settings/power).
        XCTAssertTrue(state.openDockEntry(id: "program:4"))
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: state).dock, 2)
        XCTAssertTrue(state.openDockEntry(id: "program:3"))
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: state).dock, 4)
    }

    func testSwipeEventsMoveCursorAndReleaseConfirmOpensPage() {
        XCTAssertEqual(SimulatorInputInjector.dockSwipeEvent(direction: 1), .wheelUp)
        XCTAssertEqual(SimulatorInputInjector.dockSwipeEvent(direction: -1), .wheelDown)
        var state = ThemeSimulatorState.cockpitDefault
        state.applyDockLayout(minimalProbe())
        // Cursor starts on 消息; swipe left (next) lands on 导航, release opens it.
        XCTAssertEqual(state.dockCursorEntry?.title, "消息")
        let moved = SimulatorInputInjector.inject(.wheelDown, into: state)
        XCTAssertEqual(moved.state.dockCursorEntry?.title, "导航")
        let confirmed = SimulatorInputInjector.inject(.confirm, into: moved.state)
        XCTAssertEqual(confirmed.state.activeDockEntryID, "program:7")
        // Swipe right wraps from 消息 to 电量 and release opens PROG_MODAL_PWR.
        state = .cockpitDefault
        state.applyDockLayout(minimalProbe())
        let movedPrev = SimulatorInputInjector.inject(
            SimulatorInputInjector.dockSwipeEvent(direction: 1), into: state)
        XCTAssertEqual(movedPrev.state.dockCursorEntry?.title, "电量")
        let openedLast = SimulatorInputInjector.inject(.confirm, into: movedPrev.state)
        XCTAssertEqual(openedLast.state.activeDockEntryID, "program:3")
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: openedLast.state).modal, 3)
    }

    func testSettingsAndMusicPageSemanticsStillTakePriorityWithProbedDock() {
        var state = ThemeSimulatorState.cockpitDefault
        state.applyDockLayout(evaProbe())
        XCTAssertTrue(state.openDockEntry(id: "program:9"))
        let down = SimulatorInputInjector.inject(.wheelDown, into: state)
        XCTAssertEqual(down.state.settings.globalRow, 1, "settings wheel moves row, not dock cursor")
        let edit = SimulatorInputInjector.inject(.confirm, into: state)
        XCTAssertTrue(edit.state.settings.editing)
        let back = SimulatorInputInjector.inject(.back, into: state)
        XCTAssertEqual(back.state.effectiveDockPage, .home)
    }

    // MARK: Dynamic tour dock sequence

    func testTourDockScenesFollowProbedOrderAndSettingsFlipsValue() {
        var base = ThemeSimulatorState.cockpitDefault
        base.applyDockLayout(evaProbe())
        let tour = PreviewTour(baseState: base)
        let titles = tour.steps.map(\.title)
        XCTAssertEqual(titles, [
            "开机动画", "驾驶舱巡航", "全屏加速", "换挡", "倒车", "充电",
            "来电响铃", "通话中", "音量 HUD", "转向/双闪", "灯光/自动大灯", "胎压监测", "胎压报警", "高温报警", "故障报警", "提醒通知",
            "消息页", "导航投屏", "同步率页", "音乐页", "行程页", "设置页",
            "夜间模式", "回到驾驶舱"
        ])
        let dockEntries = tour.steps.compactMap(\.dockEntry)
        XCTAssertEqual(dockEntries.map(\.program), [6, 7, 3, 4, 5, 9])

        // Settings dock step keeps the value-flip behaviour.
        var settingsTour = PreviewTour(baseState: base)
        settingsTour.start(at: .settingsPage)
        XCTAssertEqual(settingsTour.currentStep?.dockEntry?.program, 9)
        let start = settingsTour.currentState!
        XCTAssertEqual(start.activeDockEntryID, "program:9")
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: start).modal, 9)
        XCTAssertEqual(ThemeSimulatorBridge.renderOptions(for: start).dock, 5)
        let flipped = settingsTour.tick(dt: 1.9)!
        XCTAssertTrue(flipped.settings.editing)
        XCTAssertEqual(flipped.settings.value(forRow: 1), 2)
        let confirmed = settingsTour.tick(dt: 0.7)!
        XCTAssertFalse(confirmed.settings.editing)
    }

    func testMinimalTourDockScenesFollowMinimalOrderAndCallScenesGatedByPopup() {
        var base = ThemeSimulatorState.cockpitDefault
        base.applyDockLayout(minimalProbe())
        let tour = PreviewTour(baseState: base)
        let dockEntries = tour.steps.compactMap(\.dockEntry)
        XCTAssertEqual(dockEntries.map(\.title), ["消息", "导航", "音乐", "设置", "电量"])
        XCTAssertEqual(dockEntries.map(\.program), [6, 7, 4, 9, 3])
        XCTAssertEqual(tour.steps.map(\.title), [
            "开机动画", "驾驶舱巡航", "全屏加速", "换挡", "倒车", "充电",
            "来电响铃", "通话中", "音量 HUD", "转向/双闪", "灯光/自动大灯", "胎压监测", "胎压报警", "高温报警", "故障报警", "提醒通知",
            "消息页", "导航投屏", "音乐页", "设置页", "电量页",
            "夜间模式", "回到驾驶舱"
        ])

        // A theme without PROG_POPUP/FLAG_HAS_POPUP has no call/phone scenes.
        let noCall = ThemeSimulatorDockProbe.probe(programs: [1, 6, 7], flags: 0)
        var noCallBase = ThemeSimulatorState.cockpitDefault
        noCallBase.applyDockLayout(noCall)
        let noCallTour = PreviewTour(baseState: noCallBase)
        XCTAssertFalse(noCallTour.steps.contains { $0.scene == .incomingCall })
        XCTAssertFalse(noCallTour.steps.contains { $0.scene == .inCall })
        XCTAssertFalse(noCallTour.steps.contains { $0.scene == .phonePage })
        XCTAssertEqual(noCallTour.steps.compactMap(\.dockEntry).map(\.title), ["消息", "导航"])
    }

    func testLegacyTourWithoutProbeKeepsFixedSceneSequence() {
        let tour = PreviewTour(baseState: .cockpitDefault)
        let expected = PreviewTourScene.allCases.filter { $0 != .phonePage }
        XCTAssertEqual(tour.sceneCount, expected.count)
        XCTAssertEqual(tour.steps.map(\.title), expected.map(\.title))
    }
}
