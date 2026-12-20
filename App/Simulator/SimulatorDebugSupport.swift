#if DEBUG
import Foundation
import MiOSFlasherCore

/// DEBUG-only hook: render fixed NTM scenes through the bundled WKWebView VM and
/// write PNG frames + the exact telemetry/options manifest to Documents/simcapture.
/// Used for parity checks against the Python toolchain renderer and for screenshots.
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
            themeURL = AppModel.bundledURL(name, "ntm")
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

        let scenes = [
            Scene(name: "cockpit_day", state: .cockpitDefault, frames: 6),
            Scene(name: "cockpit_night_rain", state: night, frames: 6),
            Scene(name: "navi_day", state: navi, frames: 6),
            Scene(name: "call_day", state: call, frames: 6),
            Scene(name: "volume_day", state: volume, frames: 6),
            Scene(name: "settings_day", state: settings, frames: 8),
            Scene(name: "settings_edit", state: settingsEdit, frames: 8),
            Scene(name: "music_day", state: music, frames: 8),
            Scene(name: "battery_day", state: battery, frames: 8),
            Scene(name: "phone_incall", state: phone, frames: 8)
        ]
        capture(index: 0, scenes: scenes, engine: engine, outDir: outDir, doneURL: doneURL, theme: theme, manifest: [])
    }

    private func capture(index: Int,
                         scenes: [Scene],
                         engine: ThemeSimulatorEngine,
                         outDir: URL,
                         doneURL: URL,
                         theme: String,
                         manifest: [[String: Any]]) {
        guard index < scenes.count else {
            let info = engine.themeInfo
            writeStatus(doneURL, [
                "ok": true,
                "theme": theme,
                "title": info?.title ?? "",
                "slug": info?.slug ?? "",
                "size": info?.size ?? 0,
                "flags": info?.flags ?? 0,
                "scenes": manifest
            ])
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
                self.writeStatus(doneURL, ["ok": false, "error": "场景 \(scene.name) 帧捕获失败"])
                return
            }
            let fileURL = outDir.appendingPathComponent("\(scene.name).png")
            do {
                try png.write(to: fileURL)
            } catch {
                self.writeStatus(doneURL, ["ok": false, "error": "写入失败: \(error.localizedDescription)"])
                return
            }
            var next = manifest
            next.append([
                "name": scene.name,
                "file": "\(scene.name).png",
                "telemetry": telemetryJSON,
                "options": optionsJSON,
                "frames": scene.frames,
                "dt": ThemeSimulatorBridge.defaultFrameInterval
            ])
            self.capture(index: index + 1, scenes: scenes, engine: engine, outDir: outDir,
                         doneURL: doneURL, theme: theme, manifest: next)
        }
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
