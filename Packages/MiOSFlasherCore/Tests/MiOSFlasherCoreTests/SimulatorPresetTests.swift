import XCTest
@testable import MiOSFlasherCore

final class SimulatorPresetTests: XCTestCase {
    private func makeTempStore() -> (SimulatorPresetStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mios-preset-tests-\(UUID().uuidString)", isDirectory: true)
        return (SimulatorPresetStore(directory: dir), dir)
    }

    private func dirtyState() -> ThemeSimulatorState {
        var settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 3, editing: true,
                                                   values: [14: 1, 17: 1, 7: 0])
        settings.setEditing(true)
        var state = ThemeSimulatorState(speedKmh: 88,
                                        gear: .s,
                                        batteryPercent: 33,
                                        odoKm: 12345.5,
                                        tripKm: 67.8,
                                        batVoltV: 52.4,
                                        clockHour: 21,
                                        clockMinute: 45,
                                        charging: true,
                                        turnLeft: true,
                                        turnRight: false,
                                        hazard: true,
                                        beamOn: true,
                                        musicPlaying: false,
                                        incomingCall: true,
                                        callState: 2,
                                        callElapsedSeconds: 65,
                                        callContact: "测试联系人",
                                        volumePercent: 72,
                                        volumeTrigger: 5,
                                        volumeDirection: 1,
                                        weatherType: 12,
                                        weatherValid: false,
                                        weatherFlag: 0,
                                        naviMode: true,
                                        animationPlaying: false,
                                        timeSeconds: 9,
                                        dockPage: .settings,
                                        dockEntries: [],
                                        dockCursor: 3,
                                        activeDockEntryID: "program:9",
                                        hasCallPopupPage: true,
                                        menuPopT: 0.75,
                                        settings: settings,
                                        musicProgressSeconds: 123,
                                        inputEvent: 2,
                                        inputEventCount: 7,
                                        inputEventLast: 2,
                                        powerState: .standbyCharge,
                                        bootRequest: 4,
                                        bootSkip: 2,
                                        settingsEditPulse: 6,
                                        readyOverride: false,
                                        frontTirePressureBar: 2.1,
                                        rearTirePressureBar: 2.3,
                                        frontTireTempC: 31,
                                        rearTireTempC: 34)
        state.gear = .s
        return state
    }

    // MARK: Codec round-trip

    func testPresetEncodeDecodeRoundTripPreservesAllSnapshotFields() throws {
        let state = dirtyState()
        let date = Date(timeIntervalSince1970: 1_750_000_000.123)
        let preset = SimulatorPreset(name: "我的场景", createdAt: date, isBuiltIn: false, simulatorState: state)
        let data = try SimulatorPresetCodec.encode(preset)
        let decoded = try SimulatorPresetCodec.decode(data)

        XCTAssertEqual(decoded, preset)
        XCTAssertEqual(decoded.id, preset.id)
        XCTAssertEqual(decoded.name, "我的场景")
        XCTAssertEqual(decoded.createdAt, date)
        XCTAssertFalse(decoded.isBuiltIn)
        XCTAssertEqual(decoded.state.speedKmh, 88)
        XCTAssertEqual(decoded.state.gear, .s)
        XCTAssertEqual(decoded.state.batteryPercent, 33)
        XCTAssertEqual(decoded.state.weatherType, 12)
        XCTAssertEqual(decoded.state.weatherFlag, 0)
        XCTAssertEqual(decoded.state.callState, 2)
        XCTAssertEqual(decoded.state.callElapsedSeconds, 65)
        XCTAssertEqual(decoded.state.callContact, "测试联系人")
        XCTAssertEqual(decoded.state.dockPage, .settings)
        XCTAssertEqual(decoded.state.dockCursor, 3)
        XCTAssertEqual(decoded.state.activeDockEntryID, "program:9")
        XCTAssertEqual(decoded.state.settingsCategory, 3)
        XCTAssertEqual(decoded.state.settingsRowInCategory, 3)
        XCTAssertTrue(decoded.state.settingsEditing)
        XCTAssertEqual(decoded.state.settingsValues, [14: 1, 17: 1, 7: 0])
        XCTAssertEqual(decoded.state.musicPlaying, false)
        XCTAssertEqual(decoded.state.musicProgressSeconds, 123)
        XCTAssertEqual(decoded.state.volumePercent, 72)
        XCTAssertEqual(decoded.state.volumeTrigger, 5)
        XCTAssertEqual(decoded.state.volumeDirection, 1)
        XCTAssertEqual(decoded.state.powerState, .standbyCharge)
        XCTAssertEqual(decoded.state.readyOverride, false)
        XCTAssertEqual(decoded.state.frontTirePressureBar, 2.1)
        XCTAssertEqual(decoded.state.rearTirePressureBar, 2.3)
        XCTAssertEqual(decoded.state.frontTireTempC, 31)
        XCTAssertEqual(decoded.state.rearTireTempC, 34)
        XCTAssertEqual(decoded.summary, preset.summary)

        // Settings values are encoded as a JSON object keyed by row index.
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let snapshot = try XCTUnwrap(json["state"] as? [String: Any])
        let values = try XCTUnwrap(snapshot["settingsValues"] as? [String: Any])
        XCTAssertEqual(values["14"] as? Int, 1)
        XCTAssertEqual(values["17"] as? Int, 1)
        XCTAssertEqual(values["7"] as? Int, 0)
    }

    // MARK: Built-ins

    func testBuiltInPresetsAlwaysPresentAndProtected() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let loaded = store.load()
        XCTAssertEqual(loaded.filter(\.isBuiltIn).map(\.name), ["夜间通勤", "高速巡航", "充电中", "来电响铃", "动能回收"])
        XCTAssertTrue(loaded.prefix(5).allSatisfy(\.isBuiltIn))
        XCTAssertTrue(loaded.dropFirst(5).allSatisfy { !$0.isBuiltIn })

        let night = try XCTUnwrap(loaded.first { $0.name == "夜间通勤" })
        XCTAssertEqual(night.state.gear, .d)
        XCTAssertEqual(night.state.speedKmh, 42)
        XCTAssertEqual(night.state.batteryPercent, 64)
        XCTAssertEqual(night.state.weatherType, 2)
        XCTAssertEqual(night.state.weatherFlag, 0)

        let cruise = try XCTUnwrap(loaded.first { $0.name == "高速巡航" })
        XCTAssertEqual(cruise.state.gear, .x2)
        XCTAssertEqual(cruise.state.speedKmh, 104)
        XCTAssertEqual(cruise.state.batteryPercent, 78)

        let charging = try XCTUnwrap(loaded.first { $0.name == "充电中" })
        XCTAssertTrue(charging.state.charging)
        XCTAssertEqual(charging.state.speedKmh, 0)
        XCTAssertEqual(charging.state.batteryPercent, 45)

        let call = try XCTUnwrap(loaded.first { $0.name == "来电响铃" })
        XCTAssertEqual(call.state.callState, 1)
        XCTAssertTrue(call.state.incomingCall)

        for builtIn in loaded where builtIn.isBuiltIn {
            XCTAssertThrowsError(try store.delete(id: builtIn.id)) { error in
                XCTAssertEqual(error as? SimulatorPresetError, .builtInProtected)
            }
            XCTAssertThrowsError(try store.rename(id: builtIn.id, to: "改名")) { error in
                XCTAssertEqual(error as? SimulatorPresetError, .builtInProtected)
            }
        }
        XCTAssertEqual(store.load().count, 5, "protected built-ins stay intact")
    }

    func testStoreLoadMergesBuiltInsWithUserPresetsAndDeduplicates() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        // A tampered file: one built-in id/flag, one valid user preset, one invalid name, duplicate id.
        let builtIn = SimulatorPresetStore.builtInPresets[0]
        let forged = SimulatorPreset(id: builtIn.id, name: "伪造内置", isBuiltIn: true,
                                     simulatorState: .cockpitDefault)
        let user = SimulatorPreset(name: "用户场景", simulatorState: .cockpitDefault)
        let dup = SimulatorPreset(id: user.id, name: "重复", simulatorState: .cockpitDefault)
        let invalid = SimulatorPreset(name: "   ", simulatorState: .cockpitDefault)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try SimulatorPresetCodec.encodeList([forged, user, dup, invalid])
        try data.write(to: store.storageURL)

        let loaded = store.load()
        XCTAssertEqual(loaded.count, 6)
        XCTAssertEqual(loaded.prefix(5).map(\.name), ["夜间通勤", "高速巡航", "充电中", "来电响铃", "动能回收"])
        XCTAssertTrue(loaded.prefix(5).allSatisfy(\.isBuiltIn))
        XCTAssertEqual(loaded.suffix(1).map(\.name), ["用户场景"])
        XCTAssertFalse(loaded.last?.isBuiltIn ?? true)
    }

    // MARK: Custom preset (build65)

    /// build65：新建自定义预设走 addCustom / saveCurrent 后，落盘的文件里
    /// 读回来是非内置（isBuiltIn=false）的用户预设，字段完整。
    func testAddCustomPresetPersistsAsNonBuiltInAndReloads() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let draft = SimulatorCustomPresetDraft(name: "  我的夜班通勤  ",
                                               batteryPercent: 38,
                                               weatherType: 11, // 小雨
                                               isDay: false,
                                               regenActive: true,
                                               regenLevel: 0.75,
                                               musicPlaying: false)
        let saved = try store.addCustom(draft)
        XCTAssertEqual(saved.name, "我的夜班通勤")
        XCTAssertFalse(saved.isBuiltIn, "自定义预设必须是非内置用户预设")

        // 快照字段真正进了存档（不是只存了个名字）。
        XCTAssertEqual(saved.state.batteryPercent, 38, accuracy: 0.001)
        XCTAssertEqual(saved.state.weatherType, 11)
        XCTAssertEqual(saved.state.weatherName, "小雨")
        XCTAssertEqual(saved.state.weatherFlag, 0, "夜间 = EXT281 0")
        XCTAssertEqual(saved.state.regenActive, true)
        XCTAssertEqual(try XCTUnwrap(saved.state.regenLevel), 0.75, accuracy: 0.001)
        XCTAssertFalse(saved.state.musicPlaying)

        // 换一个 store 实例从磁盘读回：内置 5 个 + 这 1 个自定义。
        let reloaded = SimulatorPresetStore(directory: dir)
        let loaded = reloaded.load()
        XCTAssertEqual(loaded.count, 6)
        XCTAssertEqual(loaded.prefix(5).map(\.name),
                       ["夜间通勤", "高速巡航", "充电中", "来电响铃", "动能回收"])
        XCTAssertTrue(loaded.prefix(5).allSatisfy(\.isBuiltIn))
        let custom = try XCTUnwrap(loaded.first { !$0.isBuiltIn })
        XCTAssertEqual(custom.id, saved.id)
        XCTAssertEqual(custom.name, "我的夜班通勤")
        XCTAssertEqual(custom.state.batteryPercent, 38, accuracy: 0.001)
        XCTAssertEqual(custom.state.weatherType, 11)
        XCTAssertEqual(custom.state.weatherFlag, 0)
        XCTAssertEqual(custom.state.regenActive, true)
        XCTAssertEqual(try XCTUnwrap(custom.state.regenLevel), 0.75, accuracy: 0.001)
        XCTAssertFalse(custom.state.musicPlaying)
        XCTAssertEqual(reloaded.preset(id: custom.id)?.name, "我的夜班通勤")

        // 快照能当演示基底用：套到驾驶舱默认上，字段保留。
        let base = custom.applied(to: .cockpitDefault)
        XCTAssertEqual(base.batteryPercent, 38, accuracy: 0.001)
        XCTAssertEqual(base.weatherFlag, 0)
        XCTAssertTrue(base.regenActive)
        XCTAssertEqual(base.regenLevel, 0.75, accuracy: 0.001, "regenLevel 在 state 上是非可选")
        XCTAssertFalse(base.musicPlaying)

        // 名称校验：空名/超长直接拒绝，不落盘。
        XCTAssertThrowsError(try reloaded.addCustom(SimulatorCustomPresetDraft(name: "   "))) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .invalidName)
        }
        XCTAssertThrowsError(try reloaded.addCustom(
            SimulatorCustomPresetDraft(name: String(repeating: "长", count: 33)))) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .invalidName)
        }
        XCTAssertEqual(SimulatorPresetStore(directory: dir).load().count, 6)
    }

    /// build65：saveCurrent 保存的当前场景同样是可读回的非内置预设，
    /// 与 addCustom 走同一条用户预设存储路径。
    func testSaveCurrentReloadsAsNonBuiltInPreset() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let saved = try store.saveCurrent(name: "当前场景快照", from: dirtyState())
        XCTAssertFalse(saved.isBuiltIn)

        let loaded = SimulatorPresetStore(directory: dir).load()
        XCTAssertEqual(loaded.count, 6)
        let custom = try XCTUnwrap(loaded.last)
        XCTAssertFalse(custom.isBuiltIn)
        XCTAssertEqual(custom.id, saved.id)
        XCTAssertEqual(custom.name, "当前场景快照")
        XCTAssertEqual(custom.state.speedKmh, 88, accuracy: 0.001)
        XCTAssertEqual(custom.state.gear, .s)
        XCTAssertEqual(custom.state.batteryPercent, 33, accuracy: 0.001)
        XCTAssertEqual(custom.state.weatherType, 12)
        XCTAssertEqual(loaded.filter { !$0.isBuiltIn }.count, 1)
    }

    // MARK: Store persistence

    func testStoreSaveRenameDeletePersistsAcrossInstances() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let saved = try store.saveCurrent(name: "  我的通勤  ", from: dirtyState())
        XCTAssertEqual(saved.name, "我的通勤")
        XCTAssertFalse(saved.isBuiltIn)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.storageURL.path))

        let reloaded = SimulatorPresetStore(directory: dir)
        let loaded = reloaded.load()
        XCTAssertEqual(loaded.count, 6)
        let stored = try XCTUnwrap(loaded.last)
        XCTAssertEqual(stored.id, saved.id)
        XCTAssertEqual(stored.name, "我的通勤")
        XCTAssertEqual(stored.state.speedKmh, 88)
        XCTAssertEqual(stored.state.gear, .s)
        XCTAssertEqual(stored.state.settingsValues, [14: 1, 17: 1, 7: 0])
        XCTAssertEqual(stored.state.frontTirePressureBar, 2.1)

        let renamed = try reloaded.rename(id: saved.id, to: "改名后的场景")
        XCTAssertEqual(renamed.name, "改名后的场景")
        XCTAssertEqual(SimulatorPresetStore(directory: dir).load().last?.name, "改名后的场景")

        let remaining = try reloaded.delete(id: saved.id)
        XCTAssertEqual(remaining.count, 5)
        XCTAssertTrue(remaining.allSatisfy(\.isBuiltIn))
        XCTAssertEqual(SimulatorPresetStore(directory: dir).load().count, 5)

        XCTAssertThrowsError(try reloaded.delete(id: saved.id)) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .notFound)
        }
        XCTAssertThrowsError(try reloaded.rename(id: UUID(), to: "不存在")) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .notFound)
        }
        XCTAssertThrowsError(try reloaded.saveCurrent(name: "   ", from: .cockpitDefault)) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .invalidName)
        }
        XCTAssertThrowsError(try reloaded.saveCurrent(name: String(repeating: "长", count: 33),
                                                      from: .cockpitDefault)) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .invalidName)
        }
    }

    func testStoreFallsBackToBuiltInsWhenFileIsCorrupt() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: store.storageURL)
        XCTAssertEqual(store.load().map(\.name), ["夜间通勤", "高速巡航", "充电中", "来电响铃", "动能回收"])
        // Saving after corruption recovers cleanly.
        let saved = try store.saveCurrent(name: "恢复", from: .cockpitDefault)
        XCTAssertEqual(store.load().last?.id, saved.id)
    }

    // MARK: Apply → bridge telemetry

    func testApplyBuiltInsProducesExpectedBridgeTelemetry() {
        let base = dirtyState()

        let night = SimulatorPresetStore.builtInPresets[0].applied(to: base)
        let nightTelemetry = ThemeSimulatorBridge.telemetry(for: night)
        XCTAssertEqual(nightTelemetry.gearId, 3)
        XCTAssertEqual(nightTelemetry.speed, 42)
        XCTAssertEqual(nightTelemetry.batPct, 64)
        XCTAssertEqual(nightTelemetry.weatherType, 2)
        XCTAssertEqual(nightTelemetry.weatherFlag, 0)
        XCTAssertEqual(nightTelemetry.charging, 0)
        XCTAssertEqual(nightTelemetry.callState, 0)
        XCTAssertEqual(nightTelemetry.popupActive, 0)
        XCTAssertEqual(nightTelemetry.hazard, 0)
        XCTAssertEqual(nightTelemetry.turnL, 0)
        XCTAssertEqual(nightTelemetry.beamOn, 0)
        XCTAssertEqual(night.powerState, .on)
        XCTAssertEqual(night.settings.values, [:])
        XCTAssertEqual(night.dockPage, .home)

        let cruise = SimulatorPresetStore.builtInPresets[1].applied(to: base)
        let cruiseTelemetry = ThemeSimulatorBridge.telemetry(for: cruise)
        XCTAssertEqual(cruiseTelemetry.gearId, 6)
        XCTAssertEqual(cruiseTelemetry.speed, 104)
        XCTAssertEqual(cruiseTelemetry.batPct, 78)
        XCTAssertEqual(cruiseTelemetry.nitroAct, 1)
        XCTAssertEqual(cruiseTelemetry.ready, 1)

        let charging = SimulatorPresetStore.builtInPresets[2].applied(to: base)
        let chargingTelemetry = ThemeSimulatorBridge.telemetry(for: charging)
        XCTAssertEqual(chargingTelemetry.speed, 0)
        XCTAssertEqual(chargingTelemetry.batPct, 45)
        XCTAssertEqual(chargingTelemetry.charging, 1)
        XCTAssertGreaterThan(chargingTelemetry.chargeRemMin, 0)
        XCTAssertEqual(charging.gear, .p)

        let call = SimulatorPresetStore.builtInPresets[3].applied(to: base)
        let callTelemetry = ThemeSimulatorBridge.telemetry(for: call)
        XCTAssertEqual(callTelemetry.callState, 1)
        XCTAssertEqual(callTelemetry.popupActive, 1)
        XCTAssertEqual(callTelemetry.popupSrc, 6)
        XCTAssertEqual(callTelemetry.callContact, PreviewTour.callContact)
        XCTAssertEqual(callTelemetry.callElapsedS, 0)
    }

    func testApplyIsAtomicReplacementAndPreservesThemeAndTransientTokens() {
        let layout = ThemeSimulatorDockProbe.probe(programs: [0, 1, 3, 4, 7, 9, 10], flags: 0x1fff)
        var current = ThemeSimulatorState.cockpitDefault
        current.applyDockLayout(layout)
        current.bootRequest = 7
        current.bootSkip = 3
        current.settingsEditPulse = 9
        current.inputEvent = 2
        current.inputEventCount = 4
        current.inputEventLast = 2
        current.timeSeconds = 12.5

        var saved = ThemeSimulatorState.cockpitDefault
        saved.dockPage = .settings
        saved.activeDockEntryID = "program:9"
        saved.dockCursor = 5
        saved.menuPopT = 1
        saved.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 3, editing: true,
                                                     values: [17: 1, 14: 1])
        saved.turnLeft = true
        saved.hazard = true
        saved.callState = 2
        saved.callElapsedSeconds = 42
        saved.callContact = "Alice"
        saved.volumePercent = 66
        saved.volumeTrigger = 2
        saved.volumeDirection = 1
        saved.musicPlaying = false
        saved.musicProgressSeconds = 155
        saved.readyOverride = false
        saved.frontTirePressureBar = 2.2
        saved.rearTirePressureBar = 2.6
        saved.frontTireTempC = 33
        saved.rearTireTempC = 35
        saved.powerState = .on
        saved.animationPlaying = false
        let preset = SimulatorPreset(name: "设置页场景", simulatorState: saved)

        var next = current
        preset.apply(to: &next)

        XCTAssertEqual(next.dockEntries, layout.entries, "theme dock layout is preserved")
        XCTAssertEqual(next.hasCallPopupPage, layout.hasCallPopupPage)
        XCTAssertEqual(next.bootRequest, 7)
        XCTAssertEqual(next.bootSkip, 3)
        XCTAssertEqual(next.settingsEditPulse, 9)
        XCTAssertEqual(next.inputEvent, 2)
        XCTAssertEqual(next.inputEventCount, 4)
        XCTAssertEqual(next.inputEventLast, 2)
        XCTAssertEqual(next.timeSeconds, 12.5)

        XCTAssertEqual(next.activeDockEntryID, "program:9")
        XCTAssertEqual(next.dockPage, .settings)
        XCTAssertEqual(next.menuPopT, 1)
        XCTAssertEqual(next.settings.category, 3)
        XCTAssertEqual(next.settings.rowInCategory, 3)
        XCTAssertTrue(next.settings.editing)
        XCTAssertEqual(next.settings.values, [17: 1, 14: 1])
        XCTAssertEqual(next.turnLeft, true)
        XCTAssertEqual(next.hazard, true)
        XCTAssertEqual(next.callState, 2)
        XCTAssertEqual(next.callElapsedSeconds, 42)
        XCTAssertEqual(next.callContact, "Alice")
        XCTAssertEqual(next.volumePercent, 66)
        XCTAssertEqual(next.volumeTrigger, 2)
        XCTAssertEqual(next.volumeDirection, 1)
        XCTAssertEqual(next.musicPlaying, false)
        XCTAssertEqual(next.musicProgressSeconds, 155)
        XCTAssertEqual(next.readyOverride, false)
        XCTAssertEqual(next.animationPlaying, false)

        let options = ThemeSimulatorBridge.renderOptions(for: next)
        XCTAssertEqual(options.modal, ThemeSimulatorBridge.settingsModalProgram)
        XCTAssertEqual(options.setCat, 3)
        XCTAssertEqual(options.setRow, 17)
        XCTAssertEqual(options.setVals, [17: 1, 14: 1])
        XCTAssertEqual(options.pop, 1)

        let telemetry = ThemeSimulatorBridge.telemetry(for: next)
        XCTAssertEqual(telemetry.callState, 2)
        XCTAssertEqual(telemetry.callElapsedS, 42)
        XCTAssertEqual(telemetry.callContact, "Alice")
        XCTAssertEqual(telemetry.volumePct, 66)
        XCTAssertEqual(telemetry.volumeTrig, 2)
        XCTAssertEqual(telemetry.volumeDir, 1)
        XCTAssertEqual(telemetry.musicPlay, 0)
        XCTAssertEqual(telemetry.musicProg, 155)
        XCTAssertEqual(telemetry.fTpBar, 2.2)
        XCTAssertEqual(telemetry.rTpBar, 2.6)
        XCTAssertEqual(telemetry.fTpTemp, 33)
        XCTAssertEqual(telemetry.rTpTemp, 35)
    }

    func testApplyDropsDockEntryMissingFromCurrentThemeAndClampsValues() {
        let layout = ThemeSimulatorDockProbe.probe(programs: [0, 1, 4], flags: 0x40)
        var current = ThemeSimulatorState.cockpitDefault
        current.applyDockLayout(layout)

        var saved = ThemeSimulatorState.cockpitDefault
        saved.activeDockEntryID = "program:9" // not present in current theme
        saved.dockPage = .settings
        saved.dockCursor = 99
        saved.weatherType = 99
        saved.weatherFlag = -5
        saved.callState = 9
        saved.callElapsedSeconds = -10
        saved.volumePercent = 150
        saved.musicProgressSeconds = 9999
        saved.menuPopT = 3
        let preset = SimulatorPreset(name: "越界", simulatorState: saved)
        let next = preset.applied(to: current)

        XCTAssertNil(next.activeDockEntryID)
        XCTAssertEqual(next.dockPage, .settings)
        XCTAssertEqual(next.dockCursor, 99 % layout.entries.count)
        XCTAssertEqual(next.weatherType, 17)
        XCTAssertEqual(next.weatherFlag, 1)
        XCTAssertEqual(next.callState, 2)
        XCTAssertEqual(next.callElapsedSeconds, 0)
        XCTAssertEqual(next.volumePercent, 100)
        XCTAssertEqual(next.musicProgressSeconds, ThemeSimulatorBridge.musicDurationSeconds)
        XCTAssertEqual(next.menuPopT, 1)
        XCTAssertEqual(next.dockEntries, layout.entries)
    }

    // MARK: Import / export

    func testImportRejectsMalformedJSON() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let malformedInputs: [Data] = [
            Data("not json at all".utf8),
            Data("{}".utf8),
            Data("[]".utf8),
            Data("{\"id\":\"not-a-uuid\",\"name\":\"x\",\"createdAt\":0,\"isBuiltIn\":false}".utf8),
            Data("{\"id\":\"B3500000-0000-4000-8000-000000000001\",\"name\":\"缺字段\",\"createdAt\":0,\"isBuiltIn\":false}".utf8),
            Data("[{\"id\":\"B3500000-0000-4000-8000-000000000001\"}]".utf8)
        ]
        for data in malformedInputs {
            XCTAssertThrowsError(try store.importData(data), "should reject \(String(decoding: data, as: UTF8.self))") { error in
                XCTAssertEqual(error as? SimulatorPresetError, .malformedJSON)
            }
        }
        XCTAssertThrowsError(try SimulatorPresetCodec.decode(Data("[]".utf8))) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .malformedJSON)
        }
        XCTAssertEqual(store.load().count, 5, "failed imports never persist")
    }

    func testImportRejectsEmptyNameAndNormalizesBuiltInFlagsAndIDs() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let builtIn = SimulatorPresetStore.builtInPresets[0]
        let exported = try store.exportData(for: builtIn)
        let imported = try store.importData(exported)
        XCTAssertEqual(imported.count, 1)
        let copy = try XCTUnwrap(imported.first)
        XCTAssertFalse(copy.isBuiltIn, "imported preset can never become built-in")
        XCTAssertNotEqual(copy.id, builtIn.id, "built-in id collision gets a fresh id")
        XCTAssertEqual(copy.name, builtIn.name)
        XCTAssertEqual(copy.state, builtIn.state)

        let loaded = store.load()
        XCTAssertEqual(loaded.count, 6)
        XCTAssertEqual(loaded.filter(\.isBuiltIn).count, 5)

        // Export → import round-trip preserves state and metadata for user presets.
        let saved = try store.saveCurrent(name: "导出测试", from: dirtyState())
        let data = try store.exportData(for: saved)
        let decoded = try SimulatorPresetCodec.decode(data)
        XCTAssertEqual(decoded.id, saved.id)
        XCTAssertEqual(decoded.name, saved.name)
        XCTAssertEqual(decoded.createdAt, saved.createdAt)
        XCTAssertEqual(decoded.state, saved.state)

        var blankName = builtIn
        blankName.name = "   "
        let blankData = try JSONEncoder().encode(blankName)
        XCTAssertThrowsError(try store.importData(blankData)) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .invalidName)
        }
        XCTAssertEqual(store.load().count, 7, "invalid-name import is rejected atomically")
    }

    func testImportAcceptsArrayExport() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = SimulatorPreset(name: "A", simulatorState: .cockpitDefault)
        var s = ThemeSimulatorState.cockpitDefault
        s.gear = .x2
        s.speedKmh = 104
        let b = SimulatorPreset(name: "B", simulatorState: s)
        let data = try SimulatorPresetCodec.encodeList([a, b])
        let imported = try store.importData(data)
        XCTAssertEqual(imported.map(\.name), ["A", "B"])
        XCTAssertEqual(store.load().count, 7)
    }
}
