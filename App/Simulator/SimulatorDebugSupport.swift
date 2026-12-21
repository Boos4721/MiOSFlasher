#if DEBUG
import Foundation
import MiOSFlasherCore

/// DEBUG-only hook: render fixed NTM scenes through the bundled WKWebView VM and
/// write PNG frames + the exact telemetry/options manifest to Documents/simcapture.
/// Used for parity checks against the Python toolchain renderer and for screenshots.
///
/// Includes:
/// - stateless fixed scenes (cockpit/night/navi/call/volume/settings/music/battery/phone/gears A,E,S)
/// - stateful boot sequence (PROG_BOOT timing → cockpit handoff, and skip)
/// - stateful settings edit-pulse sequence (rows 14/16/17/19 before/pulse/after)
/// - stateful tour keyframes (reverse / boost / gear progression / volume steps)
@MainActor
final class SimulatorDebugCapture {
    static let shared = SimulatorDebugCapture()
    private var engine: ThemeSimulatorEngine?
    private var didRun = false

    private init() {}

    func runIfRequested() {
        guard !didRun else { return }
        guard let spec = ProcessInfo.processInfo.environment["MIOS_SIM_CAPTURE"], !spec.isEmpty else { return }
        didRun = true
        run(spec: spec)
    }

    private func run(spec: String) {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let outDir = docs.appendingPathComponent("simcapture", isDirectory: true)
        try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        let doneURL = outDir.appendingPathComponent("status.json")

        let themeURL: URL?
        if spec.hasPrefix("builtin:") {
            let name = String(spec.dropFirst("builtin:".count))
            themeURL = BuiltinTheme(rawValue: name).flatMap { AppModel.effectiveBuiltinThemeURL(for: $0) }
        } else if spec.hasPrefix("doc:") {
            let name = String(spec.dropFirst("doc:".count))
            themeURL = docs.appendingPathComponent(name)
        } else {
            themeURL = URL(fileURLWithPath: spec)
        }
        guard let url = themeURL, let data = try? Data(contentsOf: url) else {
            writeStatus(doneURL, ["ok": false, "error": "无法读取主题文件: \(spec)"])
            return
        }

        let engine = ThemeSimulatorEngine()
        self.engine = engine
        engine.loadTheme(data: data, title: spec) { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.writeStatus(doneURL, ["ok": false, "error": engine.errorMessage ?? "主题加载失败"])
                return
            }
            self.captureScenes(engine: engine, outDir: outDir, doneURL: doneURL, theme: spec)
        }
    }

    private struct Scene {
        let name: String
        let state: ThemeSimulatorState
        let frames: Int
    }

    private struct CaptureStep {
        let name: String?
        let state: ThemeSimulatorState
        let frames: Int
        let dt: Double
        var note: String? = nil
    }

    private struct Sequence {
        let name: String
        let steps: [CaptureStep]
    }

    private func captureScenes(engine: ThemeSimulatorEngine, outDir: URL, doneURL: URL, theme: String) {
        var night = ThemeSimulatorState.cockpitDefault
        night.weatherFlag = 0
        night.weatherType = 12
        var navi = ThemeSimulatorState.cockpitDefault
        navi.naviMode = true
        var call = ThemeSimulatorState.cockpitDefault
        call.incomingCall = true
        var volume = ThemeSimulatorState.cockpitDefault
        volume.volumePercent = 70
        volume.volumeTrigger = 3
        volume.volumeDirection = 1

        var settings = ThemeSimulatorState.cockpitDefault
        settings.dockPage = .settings
        var settingsEdit = settings
        settingsEdit.settings.moveRow(by: 2)
        settingsEdit.settings.setEditing(true)
        settingsEdit.settings.cycleCurrentValue(by: 1)
        var music = ThemeSimulatorState.cockpitDefault
        music.dockPage = .music
        var battery = ThemeSimulatorState.cockpitDefault
        battery.dockPage = .battery
        battery.charging = true
        var phone = ThemeSimulatorState.cockpitDefault
        phone.dockPage = .phone
        phone.callState = 2
        phone.callElapsedSeconds = 65
        phone.incomingCall = true
        phone.callContact = PreviewTour.callContact
        var gearA = ThemeSimulatorState.cockpitDefault
        gearA.gear = .a
        var gearE = ThemeSimulatorState.cockpitDefault
        gearE.gear = .e
        var gearS = ThemeSimulatorState.cockpitDefault
        gearS.gear = .s
        var gearC = ThemeSimulatorState.cockpitDefault
        gearC.gear = .c
        var gearF = ThemeSimulatorState.cockpitDefault
        gearF.gear = .f
        var powerOff = ThemeSimulatorState.cockpitDefault
        powerOff.powerState = .off
        var standbyCharge = ThemeSimulatorState.cockpitDefault
        standbyCharge.powerState = .standbyCharge
        standbyCharge.gear = .p
        standbyCharge.speedKmh = 0
        var chargingOn = ThemeSimulatorState.cockpitDefault
        chargingOn.powerState = .on
        chargingOn.charging = true
        chargingOn.gear = .p
        chargingOn.speedKmh = 0

        var scenes = [
            Scene(name: "cockpit_day", state: .cockpitDefault, frames: 6),
            Scene(name: "cockpit_night_rain", state: night, frames: 6),
            Scene(name: "navi_day", state: navi, frames: 6),
            Scene(name: "call_day", state: call, frames: 6),
            Scene(name: "volume_day", state: volume, frames: 6),
            Scene(name: "settings_day", state: settings, frames: 8),
            Scene(name: "settings_edit", state: settingsEdit, frames: 8),
            Scene(name: "music_day", state: music, frames: 8),
            Scene(name: "battery_day", state: battery, frames: 8),
            Scene(name: "phone_incall", state: phone, frames: 8),
            Scene(name: "gear_A", state: gearA, frames: 6),
            Scene(name: "gear_E", state: gearE, frames: 6),
            Scene(name: "gear_S", state: gearS, frames: 6),
            Scene(name: "gear_C", state: gearC, frames: 6),
            Scene(name: "gear_F", state: gearF, frames: 6),
            Scene(name: "power_off", state: powerOff, frames: 4),
            Scene(name: "standby_charge", state: standbyCharge, frames: 8),
            Scene(name: "charging_on", state: chargingOn, frames: 8)
        ]
        for preset in SimulatorPresetStore.builtInPresets {
            let applied = preset.applied(to: .cockpitDefault)
            scenes.append(Scene(name: SimulatorDebugCapture.presetSlug(preset), state: applied, frames: 6))
        }
        scenes.append(contentsOf: dockProbeScenes(engine: engine))
        capture(index: 0, scenes: scenes, engine: engine, outDir: outDir, manifest: []) { [weak self] manifest in
            guard let self else { return }
            self.runLivePanelProbe(engine: engine, outDir: outDir) { self.runSequences(engine: engine,
                              outDir: outDir,
                              doneURL: doneURL,
                              theme: theme,
                              manifest: manifest)
            }
        }
    }

    // Live-path probe: drive the REAL engine.apply -> applyState -> rAF loop
    // (not the capture session VM) and snapshot the live canvas.
    private func runLivePanelProbe(engine: ThemeSimulatorEngine, outDir: URL, completion: @escaping () -> Void) {
        let layout = engine.themeInfo?.dockLayout
            ?? ThemeSimulatorDockProbe.probe(programs: [], flags: 0)
        var base = ThemeSimulatorState.cockpitDefault
        base.applyDockLayout(layout)
        base.weatherFlag = 1
        base.weatherType = 1
        if let entry = base.dockEntries.first(where: { $0.kind == .settings }) {
            base.openDockEntry(id: entry.id)
        } else {
            base.dockPage = .settings
        }
        base.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 0, editing: false, values: [:])
        var pulse = base
        pulse.sendSettingsEditPulse()
        var chip = pulse
        chip.setCurrentSettingsValue(1)
        var row17 = chip
        row17.settings.selectRow(3)
        var row17chip = row17
        row17chip.setCurrentSettingsValue(1)
        var row16 = row17chip
        row16.settings.selectRow(2)
        var row16edit = row16
        row16edit.settings.setEditing(true)
        row16edit.sendSettingsEditPulse()
        var row16tick = row16edit
        row16tick.cycleCurrentSettingsValue(by: 1)
        let steps: [(String, ThemeSimulatorState)] = [
            ("live_before", base),
            ("live_pulse_row14", pulse),
            ("live_chip_row14", chip),
            ("live_row17", row17),
            ("live_chip_row17", row17chip),
            ("live_row16edit", row16edit),
            ("live_row16tick", row16tick),
        ]
        func run(_ i: Int) {
            guard i < steps.count else { completion(); return }
            engine.apply(steps[i].1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { completion(); return }
                engine.liveSnapshot { dataURL in
                    if let dataURL, let png = SimulatorDebugCapture.decodeDataURL(dataURL) {
                        try? png.write(to: outDir.appendingPathComponent("\(steps[i].0).png"))
                    }
                    run(i + 1)
                }
            }
        }
        run(0)
    }

    private func capture(index: Int,
                         scenes: [Scene],
                         engine: ThemeSimulatorEngine,
                         outDir: URL,
                         manifest: [[String: Any]],
                         completion: @escaping ([[String: Any]]) -> Void) {
        guard index < scenes.count else {
            completion(manifest)
            return
        }
        let scene = scenes[index]
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(scene.state)
        engine.captureFrame(telemetryJSON: telemetryJSON,
                            optionsJSON: optionsJSON,
                            frames: scene.frames,
                            dt: ThemeSimulatorBridge.defaultFrameInterval) { [weak self] dataURL in
            guard let self else { return }
            guard let dataURL = dataURL, let png = SimulatorDebugCapture.decodeDataURL(dataURL) else {
                completion(manifest)
                return
            }
            let fileURL = outDir.appendingPathComponent("\(scene.name).png")
            do {
                try png.write(to: fileURL)
            } catch {
                completion(manifest)
                return
            }
            var next = manifest
            next.append([
                "name": scene.name,
                "file": "\(scene.name).png",
                "telemetry": telemetryJSON,
                "options": optionsJSON,
                "frames": scene.frames,
                "dt": ThemeSimulatorBridge.defaultFrameInterval,
                "kind": "stateless"
            ])
            self.capture(index: index + 1, scenes: scenes, engine: engine, outDir: outDir,
                         manifest: next, completion: completion)
        }
    }

    // MARK: - Stateful sequences

    private func runSequences(engine: ThemeSimulatorEngine,
                              outDir: URL,
                              doneURL: URL,
                              theme: String,
                              manifest: [[String: Any]]) {
        let sequences = buildSequences(engine: engine)
        runSequence(index: 0, sequences: sequences, engine: engine, outDir: outDir, manifest: manifest) { [weak self] finalManifest in
            guard let self else { return }
            let info = engine.themeInfo
            let layout = info?.dockLayout
                ?? ThemeSimulatorDockProbe.probe(programs: [], flags: 0)
            let dockManifest: [[String: Any]] = layout.entries.map { entry in
                [
                    "id": entry.id,
                    "title": entry.title,
                    "kind": entry.kind.rawValue,
                    "program": entry.program ?? NSNull(),
                    "slot": entry.slot
                ]
            }
            self.writeStatus(doneURL, [
                "ok": true,
                "theme": theme,
                "title": info?.title ?? "",
                "slug": info?.slug ?? "",
                "size": info?.size ?? 0,
                "flags": info?.flags ?? 0,
                "programs": Array(info?.programs ?? []).sorted(),
                "dock": dockManifest,
                "callPopup": layout.hasCallPopupPage,
                "scenes": finalManifest
            ])
        }
    }

    private func runSequence(index: Int,
                             sequences: [Sequence],
                             engine: ThemeSimulatorEngine,
                             outDir: URL,
                             manifest: [[String: Any]],
                             completion: @escaping ([[String: Any]]) -> Void) {
        guard index < sequences.count else {
            completion(manifest)
            return
        }
        let sequence = sequences[index]
        engine.resetCaptureSession { [weak self] _ in
            guard let self else { return }
            self.runStep(sequence: sequence,
                         stepIndex: 0,
                         engine: engine,
                         outDir: outDir,
                         manifest: manifest) { next in
                self.runSequence(index: index + 1, sequences: sequences, engine: engine,
                                 outDir: outDir, manifest: next, completion: completion)
            }
        }
    }

    private func runStep(sequence: Sequence,
                         stepIndex: Int,
                         engine: ThemeSimulatorEngine,
                         outDir: URL,
                         manifest: [[String: Any]],
                         completion: @escaping ([[String: Any]]) -> Void) {
        guard stepIndex < sequence.steps.count else {
            completion(manifest)
            return
        }
        let step = sequence.steps[stepIndex]
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(step.state)
        let dt = step.dt > 0 ? step.dt : ThemeSimulatorBridge.defaultFrameInterval
        engine.captureSessionStep(telemetryJSON: telemetryJSON,
                                  optionsJSON: optionsJSON,
                                  frames: step.frames,
                                  dt: dt) { [weak self] dataURL in
            guard let self else { return }
            var next = manifest
            if let name = step.name,
               let dataURL = dataURL,
               let png = SimulatorDebugCapture.decodeDataURL(dataURL) {
                let fileURL = outDir.appendingPathComponent("\(name).png")
                if (try? png.write(to: fileURL)) != nil {
                    var entry: [String: Any] = [
                        "name": name,
                        "file": "\(name).png",
                        "telemetry": telemetryJSON,
                        "options": optionsJSON,
                        "frames": step.frames,
                        "dt": dt,
                        "kind": "sequence",
                        "sequence": sequence.name
                    ]
                    if let note = step.note { entry["note"] = note }
                    next.append(entry)
                }
            }
            self.runStep(sequence: sequence,
                         stepIndex: stepIndex + 1,
                         engine: engine,
                         outDir: outDir,
                         manifest: next,
                         completion: completion)
        }
    }

    private func buildSequences(engine: ThemeSimulatorEngine) -> [Sequence] {
        var sequences: [Sequence] = []
        let info = engine.themeInfo
        let supportsBoot = (info?.flags ?? 0) & 1 != 0 && (info?.hasProgram(0) ?? true)

        if supportsBoot {
            sequences.append(bootPlaySequence())
            sequences.append(bootSkipSequence())
            sequences.append(bootControlSequence())
        }
        sequences.append(contentsOf: settingsPulseSequences())
        sequences.append(contentsOf: dockControlSequences(engine: engine))
        sequences.append(tourReverseSequence())
        sequences.append(tourBoostSequence())
        sequences.append(tourGearSequence())
        sequences.append(tourVolumeSequence())
        return sequences
    }

    private static func presetSlug(_ preset: SimulatorPreset) -> String {
        switch preset.name {
        case "夜间通勤": return "preset_night_commute"
        case "高速巡航": return "preset_highway_cruise"
        case "充电中": return "preset_charging"
        case "来电响铃": return "preset_incoming_call"
        default: return "preset_\(preset.id.uuidString.prefix(8))"
        }
    }

    private static func dockSlug(_ entry: ThemeSimulatorDockEntry) -> String {
        let raw = entry.program.map { "p\($0)" } ?? entry.kind.rawValue
        return "dock_\(raw)"
    }

    private func dockProbeScenes(engine: ThemeSimulatorEngine) -> [Scene] {
        let layout = engine.themeInfo?.dockLayout
            ?? ThemeSimulatorDockProbe.probe(programs: [], flags: 0)
        var base = ThemeSimulatorState.cockpitDefault
        base.applyDockLayout(layout)
        var scenes: [Scene] = [
            Scene(name: "dock_cockpit_home", state: base, frames: 6)
        ]
        for (index, entry) in layout.entries.enumerated() where !entry.isHome {
            var cursor = base
            cursor.dockCursor = index
            scenes.append(Scene(name: "\(SimulatorDebugCapture.dockSlug(entry))_cursor", state: cursor, frames: 5))
            var opened = base
            opened.openDockEntry(id: entry.id)
            opened.menuPopT = 1
            if entry.kind == .music { opened.musicPlaying = true }
            scenes.append(Scene(name: "\(SimulatorDebugCapture.dockSlug(entry))_page", state: opened, frames: 8))
        }
        // Dynamic tour dock scenes (open each probed page briefly at t=1.0s).
        let tourSteps = PreviewTour.buildSteps(baseState: base)
        for (index, step) in tourSteps.enumerated() {
            guard let entry = step.dockEntry else { continue }
            var tour = PreviewTour(baseState: base)
            tour.start(atStepIndex: index, elapsed: 1.0)
            if let snapshot = tour.currentState {
                scenes.append(Scene(name: "tour_\(SimulatorDebugCapture.dockSlug(entry))",
                                    state: snapshot,
                                    frames: 8))
            }
        }
        return scenes
    }

    private func dockControlSequences(engine: ThemeSimulatorEngine) -> [Sequence] {
        let layout = engine.themeInfo?.dockLayout
            ?? ThemeSimulatorDockProbe.probe(programs: [], flags: 0)
        guard layout.entries.count > 1 else { return [] }
        var base = ThemeSimulatorState.cockpitDefault
        base.applyDockLayout(layout)
        let dt = 1.0 / 30.0

        func register(_ state: inout ThemeSimulatorState, event: SimulatorInputEvent) {
            state.inputEvent = event.code
            state.inputEventCount += 1
            state.inputEventLast = event.code
        }
        func eventState(_ state: ThemeSimulatorState, _ event: SimulatorInputEvent) -> ThemeSimulatorState {
            var next = SimulatorInputInjector.inject(event, into: state).state
            register(&next, event: event)
            return next
        }

        // Wheel down → cursor moves; confirm → opens page; back → cockpit.
        let moved = eventState(base, .wheelDown)
        let opened = eventState(moved, .confirm)
        let back = eventState(opened, .back)
        let wheelSequence = Sequence(name: "dock_wheel_confirm_back", steps: [
            CaptureStep(name: "dock_wheel_0_cockpit", state: base, frames: 4, dt: dt,
                        note: "cursor=\(base.dockCursorEntry?.title ?? "")"),
            CaptureStep(name: "dock_wheel_1_moved", state: moved, frames: 4, dt: dt,
                        note: "cursor=\(moved.dockCursorEntry?.title ?? "")"),
            CaptureStep(name: "dock_wheel_2_opened", state: opened, frames: 6, dt: dt,
                        note: "active=\(opened.activeDockEntry?.title ?? "") modal=\(ThemeSimulatorBridge.renderOptions(for: opened).modal.map(String.init) ?? "nil")"),
            CaptureStep(name: "dock_wheel_3_back", state: back, frames: 4, dt: dt,
                        note: "active=\(back.activeDockEntry?.title ?? "home") cursor=\(back.dockCursorEntry?.title ?? "")")
        ])

        // Canvas swipe left (wheel down) moves cursor; release confirm opens page.
        let swipeMove = eventState(base, SimulatorInputInjector.dockSwipeEvent(direction: -1))
        let swipeOpened = eventState(swipeMove, .confirm)
        let swipeSequence = Sequence(name: "dock_swipe_open", steps: [
            CaptureStep(name: "dock_swipe_0_cockpit", state: base, frames: 4, dt: dt,
                        note: "swipe left = wheel_down"),
            CaptureStep(name: "dock_swipe_1_moved", state: swipeMove, frames: 4, dt: dt,
                        note: "cursor=\(swipeMove.dockCursorEntry?.title ?? "")"),
            CaptureStep(name: "dock_swipe_2_opened", state: swipeOpened, frames: 6, dt: dt,
                        note: "release confirm active=\(swipeOpened.activeDockEntry?.title ?? "")")
        ])
        return [wheelSequence, swipeSequence]
    }

    private func bootPlaySequence() -> Sequence {
        var state = ThemeSimulatorState.cockpitDefault
        state.powerState = .on
        state.bootRequest = 1
        let dt = 1.0 / 30.0
        let captureFrames: [Int: String] = [
            15: "boot_t0_5",
            42: "boot_t1_4",
            63: "boot_t2_1",
            80: "boot_t2_67",
            90: "boot_t3_0_cockpit",
            102: "boot_t3_4_cockpit"
        ]
        var steps: [CaptureStep] = []
        for frame in 1...102 {
            steps.append(CaptureStep(name: captureFrames[frame], state: state, frames: 1, dt: dt,
                                     note: String(format: "t=%.3fs", Double(frame) * dt)))
        }
        return Sequence(name: "boot_play", steps: steps)
    }

    private func bootSkipSequence() -> Sequence {
        var booting = ThemeSimulatorState.cockpitDefault
        booting.powerState = .on
        booting.bootRequest = 1
        var skipped = booting
        skipped.bootSkip = 1
        let dt = 1.0 / 30.0
        return Sequence(name: "boot_skip", steps: [
            CaptureStep(name: "boot_skip_before", state: booting, frames: 6, dt: dt, note: "0.2s into boot"),
            CaptureStep(name: "boot_skip_after", state: skipped, frames: 1, dt: dt, note: "skip token → immediate cockpit"),
            CaptureStep(name: "boot_skip_settled", state: skipped, frames: 6, dt: dt, note: "no boot residue"),
        ])
    }

    /// Same frame count / elapsed time as the boot sequences but without PROG_BOOT,
    /// so cockpit frames after handoff/skip can be diffed against a clean reference.
    private func bootControlSequence() -> Sequence {
        var state = ThemeSimulatorState.cockpitDefault
        state.powerState = .on
        let dt = 1.0 / 30.0
        let captureFrames: [Int: String] = [
            1: "control_f1",
            6: "control_f6",
            7: "control_f7",
            13: "control_f13",
            90: "control_t3_0_cockpit",
            102: "control_t3_4_cockpit"
        ]
        var steps: [CaptureStep] = []
        for frame in 1...102 {
            steps.append(CaptureStep(name: captureFrames[frame], state: state, frames: 1, dt: dt,
                                     note: String(format: "control frame %d t=%.3fs", frame, Double(frame) * dt)))
        }
        return Sequence(name: "boot_control", steps: steps)
    }

    private func settingsPulseSequences() -> [Sequence] {
        // cat3 rows: 0=主题风格(global 14), 2=氮气触发延时(16), 3=背景风格(17), last=退出设置(19)
        let rows: [(row: Int, tag: String)] = [
            (14, "theme_style"),
            (16, "nitro_delay"),
            (17, "background_style"),
            (19, "exit_settings")
        ]
        let dt = 1.0 / 30.0
        var sequences = rows.map { item in
            let indexInCategory = item.row - 14
            var base = ThemeSimulatorState.cockpitDefault
            // 夜间配色（EXT281=0）下 主题风格→外观 切换才有明显明暗切换。
            base.weatherFlag = 0
            base.weatherType = 1
            base.dockPage = .settings
            base.settings = ThemeSimulatorSettingsState(category: 3,
                                                        rowInCategory: indexInCategory,
                                                        editing: false,
                                                        values: [:])
            var pulsing = base
            pulsing.sendSettingsEditPulse()
            let prefix = "settings_\(item.tag)_row\(item.row)"
            var baseCockpit = base
            baseCockpit.dockPage = .home
            var afterCockpit = pulsing
            afterCockpit.dockPage = .home
            return Sequence(name: "settings_\(item.tag)", steps: [
                CaptureStep(name: "\(prefix)_cockpit_before", state: baseCockpit, frames: 5, dt: dt),
                CaptureStep(name: "\(prefix)_before", state: base, frames: 6, dt: dt),
                CaptureStep(name: "\(prefix)_pulse", state: pulsing, frames: 1, dt: dt,
                            note: "setEditPulse=\(pulsing.settingsEditPulse) one frame"),
                CaptureStep(name: "\(prefix)_after", state: pulsing, frames: 5, dt: dt),
                CaptureStep(name: "\(prefix)_cockpit_after", state: afterCockpit, frames: 5, dt: dt),
            ])
        }
        // Regression: panel tap while canvas is on cockpit (pulse queued
        // until the settings modal opens), then open settings.
        var panelBase = ThemeSimulatorState.cockpitDefault
        panelBase.weatherFlag = 0
        panelBase.weatherType = 1
        panelBase.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 0, editing: false, values: [:])
        var panelTap = panelBase
        panelTap.setCurrentSettingsValue(1)
        var panelOpen = panelTap
        panelOpen.dockPage = .settings
        sequences.append(Sequence(name: "settings_panel_from_cockpit", steps: [
            CaptureStep(name: "settings_panel_cockpit_before", state: panelBase, frames: 5, dt: dt),
            CaptureStep(name: "settings_panel_tap_cockpit", state: panelTap, frames: 3, dt: dt,
                        note: "value+pulse while modal closed"),
            CaptureStep(name: "settings_panel_open_after", state: panelOpen, frames: 6, dt: dt,
                        note: "queued pulse fires on modal open"),
        ]))
        // Regression: wheel ticks inside an edit session step once per tick.
        var editBase = ThemeSimulatorState.cockpitDefault
        editBase.weatherFlag = 0
        editBase.weatherType = 1
        editBase.dockPage = .settings
        editBase.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 3, editing: false, values: [:])
        var editEnter = editBase
        editEnter.settings.setEditing(true)
        editEnter.sendSettingsEditPulse()
        var editTick1 = editEnter
        editTick1.cycleCurrentSettingsValue(by: 1)
        var editTick2 = editTick1
        editTick2.cycleCurrentSettingsValue(by: 1)
        sequences.append(Sequence(name: "settings_edit_session_wheel", steps: [
            CaptureStep(name: "settings_edit_before", state: editBase, frames: 6, dt: dt),
            CaptureStep(name: "settings_edit_enter", state: editEnter, frames: 4, dt: dt),
            CaptureStep(name: "settings_edit_tick1", state: editTick1, frames: 4, dt: dt),
            CaptureStep(name: "settings_edit_tick2", state: editTick2, frames: 4, dt: dt),
        ]))
        return sequences
    }

    private func tourSteps(scene: PreviewTourScene,
                           captures: [(elapsed: Double, name: String)]) -> [CaptureStep] {
        let dt = 1.0 / 30.0
        var tour = PreviewTour(baseState: .cockpitDefault)
        tour.start(at: scene)
        let maxElapsed = captures.map(\.elapsed).max() ?? 0
        let maxFrame = max(1, Int((maxElapsed * 30).rounded()))
        var namesByFrame: [Int: String] = [:]
        for capture in captures {
            let frame = max(1, Int((capture.elapsed * 30).rounded()))
            namesByFrame[frame] = capture.name
        }
        var steps: [CaptureStep] = []
        for frame in 1...maxFrame {
            guard let state = tour.tick(dt: dt) else { break }
            steps.append(CaptureStep(name: namesByFrame[frame], state: state, frames: 1, dt: dt,
                                     note: String(format: "scene=%@ t=%.3fs", scene.title, Double(frame) * dt)))
        }
        return steps
    }

    private func tourReverseSequence() -> Sequence {
        Sequence(name: "tour_reverse", steps: tourSteps(scene: .reverse, captures: [
            (0.3, "tour_reverse_stationary"),
            (1.2, "tour_reverse_creep"),
            (2.5, "tour_reverse_hold"),
            (3.8, "tour_reverse_stopped")
        ]))
    }

    private func tourBoostSequence() -> Sequence {
        Sequence(name: "tour_boost", steps: tourSteps(scene: .boost, captures: [
            (0.5, "tour_boost_start"),
            (2.5, "tour_boost_peak")
        ]))
    }

    private func tourGearSequence() -> Sequence {
        Sequence(name: "tour_gear_progression", steps: tourSteps(scene: .shift, captures: [
            (0.15, "tour_gear_A"),
            (0.5, "tour_gear_E"),
            (0.85, "tour_gear_D"),
            (1.2, "tour_gear_S"),
            (1.55, "tour_gear_X1"),
            (1.85, "tour_gear_X2"),
            (2.5, "tour_gear_decel_D")
        ]))
    }

    private func tourVolumeSequence() -> Sequence {
        Sequence(name: "tour_volume", steps: tourSteps(scene: .volumeHUD, captures: [
            (0.1, "tour_volume_start_40"),
            (0.4, "tour_volume_step1_50"),
            (1.0, "tour_volume_step2_60"),
            (1.6, "tour_volume_step3_70"),
            (2.4, "tour_volume_step4_down_60"),
            (2.9, "tour_volume_hold")
        ]))
    }

    private static func decodeDataURL(_ dataURL: String) -> Data? {
        guard let range = dataURL.range(of: "base64,") else { return nil }
        let base64 = String(dataURL[range.upperBound...])
        return Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
    }

    private func writeStatus(_ url: URL, _ object: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
#endif
