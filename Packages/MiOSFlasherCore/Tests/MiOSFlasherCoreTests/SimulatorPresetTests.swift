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
                                               regenActive: true,
                                               regenLevel: 0.75,
                                               weatherType: 11, // 小雨
                                               isDay: false,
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

    // MARK: Full custom preset draft (build66)

    /// build66：草稿覆盖快照全部可编辑字段，makeState 后逐字段 round-trip 一致，
    /// 且表单未暴露的高级字段（settingsValues / dockCursor / activeDockEntryID /
    /// menuPopT / volumeTrigger / volumeDirection）从 base 保留而非清零。
    func testCustomDraftFullFieldRoundTripAndPreservesAdvancedFields() throws {
        let base = dirtyState()
        let draft = SimulatorCustomPresetDraft(name: "全字段场景",
                                               speedKmh: 77,
                                               gear: .f,
                                               batteryPercent: 41,
                                               odoKm: 1234.5,
                                               tripKm: 67.5,
                                               batVoltV: 51.2,
                                               clockHour: 22,
                                               clockMinute: 5,
                                               readyOverride: true,
                                               powerState: .standbyCharge,
                                               charging: true,
                                               regenActive: true,
                                               regenLevel: 0.35,
                                               turnLeft: true,
                                               turnRight: true,
                                               hazard: true,
                                               lightMode: .auto,
                                               weatherType: 14,
                                               weatherValid: false,
                                               isDay: false,
                                               callState: 2,
                                               callContact: "夜班联系人",
                                               callElapsedSeconds: 125,
                                               dockPage: .music,
                                               naviMode: true,
                                               settingsCategory: 3,
                                               settingsRowInCategory: 1,
                                               settingsEditing: true,
                                               musicPlaying: false,
                                               musicProgressSeconds: 150,
                                               volumePercent: 84,
                                               animationPlaying: false,
                                               tpmsHasData: false,
                                               frontTirePressureBar: 1.7,
                                               rearTirePressureBar: 2.2,
                                               frontTireTempC: 44,
                                               rearTireTempC: 52)

        let state = draft.makeState(base: base)

        // 行驶
        XCTAssertEqual(state.speedKmh, 77, accuracy: 0.001)
        XCTAssertEqual(state.gear, .f)
        XCTAssertEqual(state.batteryPercent, 41, accuracy: 0.001)
        XCTAssertEqual(state.odoKm, 1234.5, accuracy: 0.001)
        XCTAssertEqual(state.tripKm, 67.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(state.batVoltV), 51.2, accuracy: 0.001)
        XCTAssertEqual(state.clockHour, 22)
        XCTAssertEqual(state.clockMinute, 5)
        XCTAssertEqual(state.readyOverride, true)
        // 电源 / 回收
        XCTAssertEqual(state.powerState, .standbyCharge)
        XCTAssertTrue(state.charging)
        XCTAssertTrue(state.regenActive)
        XCTAssertEqual(state.regenLevel, 0.35, accuracy: 0.001)
        // 灯光信号
        XCTAssertTrue(state.turnLeft)
        XCTAssertTrue(state.turnRight)
        XCTAssertTrue(state.hazard)
        XCTAssertEqual(state.lightMode, .auto)
        XCTAssertTrue(state.beamOn)
        // 天气日夜
        XCTAssertEqual(state.weatherType, 14)
        XCTAssertEqual(state.weatherValid, false)
        XCTAssertEqual(state.weatherFlag, 0)
        // 来电
        XCTAssertEqual(state.callState, 2)
        XCTAssertTrue(state.incomingCall)
        XCTAssertEqual(state.callContact, "夜班联系人")
        XCTAssertEqual(state.callElapsedSeconds, 125, accuracy: 0.001)
        // 页面 / 设置定位
        XCTAssertEqual(state.dockPage, .music)
        XCTAssertTrue(state.naviMode)
        XCTAssertEqual(state.settings.category, 3)
        XCTAssertEqual(state.settings.rowInCategory, 1)
        XCTAssertTrue(state.settings.editing)
        // 音乐音量
        XCTAssertFalse(state.musicPlaying)
        XCTAssertEqual(state.musicProgressSeconds, 150, accuracy: 0.001)
        XCTAssertEqual(state.volumePercent, 84, accuracy: 0.001)
        // 动画 / 胎压
        XCTAssertFalse(state.animationPlaying)
        XCTAssertFalse(state.tpmsHasData)
        XCTAssertEqual(state.frontTirePressureBar, 1.7, accuracy: 0.001)
        XCTAssertEqual(state.rearTirePressureBar, 2.2, accuracy: 0.001)
        XCTAssertEqual(state.frontTireTempC, 44, accuracy: 0.001)
        XCTAssertEqual(state.rearTireTempC, 52, accuracy: 0.001)

        // 未在表单暴露的高级字段必须从 base 保留。
        XCTAssertEqual(state.settings.values, [14: 1, 17: 1, 7: 0], "settingsValues 不得清零")
        XCTAssertEqual(state.dockCursor, base.dockCursor)
        XCTAssertEqual(state.activeDockEntryID, base.activeDockEntryID)
        XCTAssertEqual(state.menuPopT, base.menuPopT, accuracy: 0.001)
        XCTAssertEqual(state.volumeTrigger, base.volumeTrigger)
        XCTAssertEqual(state.volumeDirection, base.volumeDirection)
        XCTAssertEqual(state.dockEntries, base.dockEntries)

        // 回填：init(state:) / init(snapshot:) / init(preset:) 与原字段一致。
        let fromState = SimulatorCustomPresetDraft(name: "回填", state: state)
        XCTAssertEqual(fromState.name, "回填")
        XCTAssertEqual(fromState.speedKmh, draft.speedKmh)
        XCTAssertEqual(fromState.gear, draft.gear)
        XCTAssertEqual(fromState.batteryPercent, draft.batteryPercent)
        XCTAssertEqual(fromState.batVoltV, draft.batVoltV)
        XCTAssertEqual(fromState.clockHour, draft.clockHour)
        XCTAssertEqual(fromState.clockMinute, draft.clockMinute)
        XCTAssertEqual(fromState.readyOverride, draft.readyOverride)
        XCTAssertEqual(fromState.powerState, draft.powerState)
        XCTAssertEqual(fromState.regenLevel, draft.regenLevel)
        XCTAssertEqual(fromState.lightMode, draft.lightMode)
        XCTAssertEqual(fromState.weatherType, draft.weatherType)
        XCTAssertEqual(fromState.isDay, draft.isDay)
        XCTAssertEqual(fromState.callState, draft.callState)
        XCTAssertEqual(fromState.callContact, draft.callContact)
        XCTAssertEqual(fromState.callElapsedSeconds, draft.callElapsedSeconds)
        XCTAssertEqual(fromState.dockPage, draft.dockPage)
        XCTAssertEqual(fromState.naviMode, draft.naviMode)
        XCTAssertEqual(fromState.settingsCategory, draft.settingsCategory)
        XCTAssertEqual(fromState.settingsRowInCategory, draft.settingsRowInCategory)
        XCTAssertEqual(fromState.settingsEditing, draft.settingsEditing)
        XCTAssertEqual(fromState.musicPlaying, draft.musicPlaying)
        XCTAssertEqual(fromState.musicProgressSeconds, draft.musicProgressSeconds)
        XCTAssertEqual(fromState.volumePercent, draft.volumePercent)
        XCTAssertEqual(fromState.animationPlaying, draft.animationPlaying)
        XCTAssertEqual(fromState.tpmsHasData, draft.tpmsHasData)
        XCTAssertEqual(fromState.frontTirePressureBar, draft.frontTirePressureBar)
        XCTAssertEqual(fromState.rearTirePressureBar, draft.rearTirePressureBar)
        XCTAssertEqual(fromState.frontTireTempC, draft.frontTireTempC)
        XCTAssertEqual(fromState.rearTireTempC, draft.rearTireTempC)

        let snapshot = SimulatorSceneSnapshot(state: state)
        let fromSnapshot = SimulatorCustomPresetDraft(name: "快照回填", snapshot: snapshot)
        XCTAssertEqual(fromSnapshot.speedKmh, draft.speedKmh)
        XCTAssertEqual(fromSnapshot.batVoltV, draft.batVoltV)
        XCTAssertEqual(fromSnapshot.isDay, draft.isDay)
        XCTAssertEqual(fromSnapshot.dockPage, draft.dockPage)

        // 默认 base = cockpitDefault 时也能得到全部字段。
        let standalone = draft.makeState()
        XCTAssertEqual(standalone.speedKmh, 77, accuracy: 0.001)
        XCTAssertEqual(standalone.gear, .f)
        XCTAssertEqual(standalone.callState, 2)
        XCTAssertEqual(standalone.dockPage, .music)
        XCTAssertEqual(standalone.frontTirePressureBar, 1.7, accuracy: 0.001)
        XCTAssertFalse(standalone.tpmsHasData)
        XCTAssertEqual(standalone.settings.values, ThemeSimulatorState.cockpitDefault.settings.values)
    }

    /// build66：所有数值字段都钳制到模拟器既有范围。
    func testCustomDraftClampsAllNumericFieldsToSimulatorRanges() {
        let over = SimulatorCustomPresetDraft(name: "超限",
                                              speedKmh: 999,
                                              batteryPercent: 250,
                                              odoKm: -50,
                                              tripKm: 999_999,
                                              batVoltV: 900,
                                              clockHour: 99,
                                              clockMinute: -5,
                                              regenLevel: 8,
                                              weatherType: 77,
                                              callState: 9,
                                              callElapsedSeconds: 12_345,
                                              musicProgressSeconds: 9_999,
                                              volumePercent: -30,
                                              frontTirePressureBar: 99,
                                              rearTirePressureBar: -3,
                                              frontTireTempC: 500,
                                              rearTireTempC: -200)
        let state = over.makeState()
        XCTAssertEqual(state.speedKmh, 120, accuracy: 0.001)
        XCTAssertEqual(state.batteryPercent, 100, accuracy: 0.001)
        XCTAssertEqual(state.odoKm, 0, accuracy: 0.001)
        XCTAssertEqual(state.tripKm, 9_999, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(state.batVoltV), 120, accuracy: 0.001)
        XCTAssertEqual(state.clockHour, 23)
        XCTAssertEqual(state.clockMinute, 0)
        XCTAssertEqual(state.regenLevel, 1, accuracy: 0.001)
        XCTAssertEqual(state.weatherType, 17)
        XCTAssertEqual(state.callState, 2)
        XCTAssertEqual(state.callElapsedSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(state.musicProgressSeconds, ThemeSimulatorBridge.musicDurationSeconds, accuracy: 0.001)
        XCTAssertEqual(state.volumePercent, 0, accuracy: 0.001)
        XCTAssertEqual(state.frontTirePressureBar, 4.0, accuracy: 0.001)
        XCTAssertEqual(state.rearTirePressureBar, 0, accuracy: 0.001)
        XCTAssertEqual(state.frontTireTempC, 70, accuracy: 0.001)
        XCTAssertEqual(state.rearTireTempC, -10, accuracy: 0.001)

        let under = SimulatorCustomPresetDraft(name: "低于下限",
                                               speedKmh: -10,
                                               batteryPercent: -1,
                                               clockHour: -2,
                                               regenLevel: -1,
                                               weatherType: -4,
                                               callState: -1,
                                               callElapsedSeconds: -30,
                                               musicProgressSeconds: -5,
                                               volumePercent: 500,
                                               frontTirePressureBar: 5,
                                               frontTireTempC: -80)
        let clamped = under.makeState()
        XCTAssertEqual(clamped.speedKmh, 0, accuracy: 0.001)
        XCTAssertEqual(clamped.batteryPercent, 0, accuracy: 0.001)
        XCTAssertEqual(clamped.clockHour, 0)
        XCTAssertEqual(clamped.regenLevel, 0, accuracy: 0.001)
        XCTAssertEqual(clamped.weatherType, 0)
        XCTAssertEqual(clamped.callState, 0)
        XCTAssertEqual(clamped.callElapsedSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(clamped.musicProgressSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(clamped.volumePercent, 100, accuracy: 0.001)
        XCTAssertEqual(clamped.frontTirePressureBar, 4.0, accuracy: 0.001)
        XCTAssertEqual(clamped.frontTireTempC, -10, accuracy: 0.001)

        // 无来电时不留下联系人/时长。
        XCTAssertEqual(clamped.callContact, "")
        XCTAssertFalse(clamped.incomingCall)
        // batVoltV 无数据时保持 nil。
        XCTAssertNil(clamped.batVoltV)
    }

    /// build66：update 原地更新——保留 id 与 createdAt，isBuiltIn=false，
    /// 换 store 实例 load() 能读回新值。
    func testUpdateCustomPresetInPlaceKeepsIDAndCreatedAtAndReloadsNewValues() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let created = Date(timeIntervalSince1970: 1_750_000_000)
        let saved = try store.addCustom(SimulatorCustomPresetDraft(name: "原名称", batteryPercent: 20), at: created)
        XCTAssertFalse(saved.isBuiltIn)

        var edited = SimulatorCustomPresetDraft(preset: saved)
        edited.name = "  改后的名称  "
        edited.speedKmh = 96
        edited.gear = .x2
        edited.batteryPercent = 88
        edited.lightMode = .highBeam
        edited.callState = 1
        edited.callContact = "更新联系人"
        edited.dockPage = .settings
        edited.musicProgressSeconds = 42
        edited.volumePercent = 77
        edited.frontTirePressureBar = 1.8
        edited.tpmsHasData = true
        edited.animationPlaying = false

        let updated = try store.update(id: saved.id, draft: edited)
        XCTAssertEqual(updated.id, saved.id, "update 必须保留 id")
        XCTAssertEqual(updated.createdAt, created, "update 必须保留 createdAt")
        XCTAssertFalse(updated.isBuiltIn)
        XCTAssertEqual(updated.name, "改后的名称")
        XCTAssertEqual(updated.state.speedKmh, 96, accuracy: 0.001)
        XCTAssertEqual(updated.state.gear, .x2)
        XCTAssertEqual(updated.state.batteryPercent, 88, accuracy: 0.001)
        XCTAssertEqual(updated.state.lightMode, .highBeam)
        XCTAssertEqual(updated.state.callState, 1)
        XCTAssertEqual(updated.state.callContact, "更新联系人")
        XCTAssertEqual(updated.state.dockPage, .settings)
        XCTAssertEqual(updated.state.musicProgressSeconds, 42, accuracy: 0.001)
        XCTAssertEqual(updated.state.volumePercent, 77, accuracy: 0.001)
        XCTAssertEqual(updated.state.frontTirePressureBar, 1.8, accuracy: 0.001)
        XCTAssertFalse(updated.state.animationPlaying)

        // 换实例读回：仍是 6 个（内置 5 + 这 1 个自定义），不是多出一条。
        let loaded = SimulatorPresetStore(directory: dir).load()
        XCTAssertEqual(loaded.count, 6)
        let stored = try XCTUnwrap(loaded.first { !$0.isBuiltIn })
        XCTAssertEqual(stored.id, saved.id)
        XCTAssertEqual(stored.createdAt, created)
        XCTAssertEqual(stored.name, "改后的名称")
        XCTAssertEqual(stored.state.speedKmh, 96, accuracy: 0.001)
        XCTAssertEqual(stored.state.gear, .x2)
        XCTAssertEqual(stored.state.volumePercent, 77, accuracy: 0.001)
        XCTAssertEqual(stored.state.callContact, "更新联系人")

        // 空名/超长名拒绝，且不改动已存内容。
        XCTAssertThrowsError(try store.update(id: saved.id,
                                             draft: SimulatorCustomPresetDraft(name: "  "))) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .invalidName)
        }
        XCTAssertEqual(SimulatorPresetStore(directory: dir).load().first { !$0.isBuiltIn }?.name, "改后的名称")

        // 不存在的 id -> notFound。
        XCTAssertThrowsError(try store.update(id: UUID(),
                                             draft: SimulatorCustomPresetDraft(name: "无主"))) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .notFound)
        }
    }

    /// build66：内置预设的 update 一律被拒并抛 builtInProtected，内容不变。
    func testUpdateBuiltInPresetRejectedWithBuiltInProtected() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let builtIn = SimulatorPresetStore.builtInPresets[0]
        let before = store.load()

        XCTAssertThrowsError(try store.update(id: builtIn.id,
                                             draft: SimulatorCustomPresetDraft(name: "篡改内置"))) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .builtInProtected)
        }
        XCTAssertThrowsError(try store.update(id: builtIn.id,
                                             name: "篡改内置",
                                             from: dirtyState())) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .builtInProtected)
        }
        let after = store.load()
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        XCTAssertEqual(after.map(\.name), before.map(\.name))
        XCTAssertEqual(after.map(\.state), before.map(\.state), "内置预设内容不得被修改")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.storageURL.path),
                       "内置预设被拒时不应写出用户预设文件")
    }

    /// build66：编辑回填——init(preset:) 得到的草稿再把 makeState 套回原状态，
    /// 与原预设快照逐字段一致（除表单未暴露/由 base 保留的字段）。
    func testDraftFromPresetRoundTripsSnapshot() throws {
        let source = SimulatorPresetStore.builtInPresets[0]
        let draft = SimulatorCustomPresetDraft(preset: source)
        XCTAssertEqual(draft.name, source.name)
        XCTAssertEqual(draft.speedKmh, source.state.speedKmh)
        XCTAssertEqual(draft.gear, source.state.gear)
        XCTAssertEqual(draft.batteryPercent, source.state.batteryPercent)
        XCTAssertEqual(draft.odoKm, source.state.odoKm)
        XCTAssertEqual(draft.tripKm, source.state.tripKm)
        XCTAssertEqual(draft.batVoltV, source.state.batVoltV)
        XCTAssertEqual(draft.clockHour, source.state.clockHour)
        XCTAssertEqual(draft.clockMinute, source.state.clockMinute)
        XCTAssertEqual(draft.readyOverride, source.state.readyOverride)
        XCTAssertEqual(draft.powerState, source.state.powerState)
        XCTAssertEqual(draft.charging, source.state.charging)
        XCTAssertEqual(draft.regenActive, source.state.regenActive ?? false)
        XCTAssertEqual(draft.regenLevel, source.state.regenLevel ?? 0.6, accuracy: 0.001)
        XCTAssertEqual(draft.turnLeft, source.state.turnLeft)
        XCTAssertEqual(draft.turnRight, source.state.turnRight)
        XCTAssertEqual(draft.hazard, source.state.hazard)
        XCTAssertEqual(draft.lightMode, source.state.lightMode ?? (source.state.beamOn ? .highBeam : .off))
        XCTAssertEqual(draft.weatherType, source.state.weatherType)
        XCTAssertEqual(draft.weatherValid, source.state.weatherValid)
        XCTAssertEqual(draft.isDay, source.state.weatherFlag != 0)
        XCTAssertEqual(draft.callState, source.state.callState)
        XCTAssertEqual(draft.callContact, source.state.callState == 0 ? "" : source.state.callContact)
        XCTAssertEqual(draft.callElapsedSeconds, source.state.callElapsedSeconds)
        XCTAssertEqual(draft.dockPage, source.state.dockPage)
        XCTAssertEqual(draft.naviMode, source.state.naviMode)
        XCTAssertEqual(draft.settingsCategory, source.state.settingsCategory)
        XCTAssertEqual(draft.settingsRowInCategory, source.state.settingsRowInCategory)
        XCTAssertEqual(draft.settingsEditing, source.state.settingsEditing)
        XCTAssertEqual(draft.musicPlaying, source.state.musicPlaying)
        XCTAssertEqual(draft.musicProgressSeconds, source.state.musicProgressSeconds)
        XCTAssertEqual(draft.volumePercent, source.state.volumePercent)
        XCTAssertEqual(draft.animationPlaying, source.state.animationPlaying)
        XCTAssertEqual(draft.tpmsHasData, source.state.tpmsHasData ?? true)
        XCTAssertEqual(draft.frontTirePressureBar, source.state.frontTirePressureBar)
        XCTAssertEqual(draft.rearTirePressureBar, source.state.rearTirePressureBar)
        XCTAssertEqual(draft.frontTireTempC, source.state.frontTireTempC)
        XCTAssertEqual(draft.rearTireTempC, source.state.rearTireTempC)

        // 套回原状态：完整快照一致（含高级字段）。
        let base = source.state.applied(to: .cockpitDefault)
        let state = draft.makeState(base: base)
        let snapshot = SimulatorSceneSnapshot(state: state)
        XCTAssertEqual(snapshot.speedKmh, source.state.speedKmh, accuracy: 0.001)
        XCTAssertEqual(snapshot.gear, source.state.gear)
        XCTAssertEqual(snapshot.batteryPercent, source.state.batteryPercent, accuracy: 0.001)
        XCTAssertEqual(snapshot.weatherFlag, source.state.weatherFlag)
        XCTAssertEqual(snapshot.callState, source.state.callState)
        XCTAssertEqual(snapshot.callContact, source.state.callState == 0 ? "" : source.state.callContact)
        XCTAssertEqual(snapshot.dockPage, source.state.dockPage)
        XCTAssertEqual(snapshot.settingsValues, source.state.settingsValues)
        XCTAssertEqual(snapshot.volumePercent, source.state.volumePercent, accuracy: 0.001)
        XCTAssertEqual(snapshot.tpmsHasData, source.state.tpmsHasData)
        XCTAssertEqual(snapshot.frontTirePressureBar, source.state.frontTirePressureBar, accuracy: 0.001)

        // 自定义预设编辑回填同样一致。
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let saved = try store.addCustom(SimulatorCustomPresetDraft(name: "回填验证",
                                                                   speedKmh: 63,
                                                                   gear: .c,
                                                                   batteryPercent: 55,
                                                                   callState: 2,
                                                                   callContact: "甲",
                                                                   callElapsedSeconds: 30,
                                                                   dockPage: .trip,
                                                                   volumePercent: 66))
        let draft2 = SimulatorCustomPresetDraft(preset: saved)
        XCTAssertEqual(draft2.name, "回填验证")
        let state2 = draft2.makeState(base: saved.state.applied(to: .cockpitDefault))
        XCTAssertEqual(state2.speedKmh, 63, accuracy: 0.001)
        XCTAssertEqual(state2.gear, .c)
        XCTAssertEqual(state2.callState, 2)
        XCTAssertEqual(state2.callContact, "甲")
        XCTAssertEqual(state2.dockPage, .trip)
        XCTAssertEqual(state2.volumePercent, 66, accuracy: 0.001)
    }

    /// build66：复制为自定义预设——内置/自定义都可复制，新 id、名称去重、isBuiltIn=false。
    func testDuplicatePresetCreatesNonBuiltInCopyWithUniqueName() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let builtIn = SimulatorPresetStore.builtInPresets[1]
        let copy = try store.duplicate(id: builtIn.id)
        XCTAssertNotEqual(copy.id, builtIn.id)
        XCTAssertFalse(copy.isBuiltIn)
        XCTAssertEqual(copy.state, builtIn.state)
        XCTAssertNotEqual(copy.name, builtIn.name)
        XCTAssertTrue(copy.name.hasPrefix(builtIn.name))
        XCTAssertLessThanOrEqual(copy.name.count, SimulatorPreset.maxNameLength)

        let second = try store.duplicate(id: builtIn.id)
        XCTAssertNotEqual(second.name, copy.name, "重复复制要生成不同名称")
        XCTAssertEqual(Set(store.load().map(\.name)).count, store.load().count, "名称不重复")
        XCTAssertEqual(store.load().count, 7)

        // 自定义预设也可复制。
        let customCopy = try store.duplicate(id: copy.id)
        XCTAssertNotEqual(customCopy.id, copy.id)
        XCTAssertFalse(customCopy.isBuiltIn)
        XCTAssertEqual(customCopy.state, copy.state)
        XCTAssertEqual(store.load().count, 8)

        XCTAssertThrowsError(try store.duplicate(id: UUID())) { error in
            XCTAssertEqual(error as? SimulatorPresetError, .notFound)
        }
    }
}
