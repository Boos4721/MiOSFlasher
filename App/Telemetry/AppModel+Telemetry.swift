import Foundation
import MiOSFlasherCore

/// F6 + W1 + W2 AppModel 集成：只读遥测录制、录制列表、回放与副仪表打开入口。
extension AppModel {

    // MARK: - Recording session (BLE read-only)

    /// Start a read-only telemetry recording against the currently authenticated vehicle.
    func startTelemetryRecording() {
        guard authenticated else {
            telemetryNotice = "请先连接并认证车辆后再开始录制（录制全程只读，不会写入任何寄存器）。"
            log("[WARN] 遥测录制未启动: 车辆未完成认证")
            return
        }
        guard telemetryPipeline.mode == .idle else {
            log("[WARN] 遥测录制已在进行中")
            return
        }
        let session = LiveRegisterReader(session: telemetryVehicleSession)
        telemetryPipeline.start(mode: .recording,
                                vehicleSN: identity?.serial,
                                reader: { board, register, length, timeout in
                                    try await session.readRegister(board: board,
                                                                   register: register,
                                                                   length: length,
                                                                   timeout: timeout)
                                })
        log("遥测录制开始: 仅探测并读取候选寄存器（只读，绝不写入）")
    }

    func stopTelemetryRecording() {
        guard let recording = telemetryPipeline.stop(vehicleSN: identity?.serial) else {
            log("[WARN] 遥测录制停止: 没有可用采样")
            return
        }
        do {
            _ = try telemetryStore.save(recording)
            refreshTelemetryRecordings()
            log("遥测录制已保存: \(recording.name) · \(recording.samples.count) 个采样 · 验证寄存器 \(recording.manifest.count) 个")
        } catch {
            log("[ERR] 保存遥测录制失败: \(error.localizedDescription)")
        }
    }

    func cancelTelemetryRecording() {
        telemetryPipeline.cancel()
        log("遥测录制已取消")
    }

    /// Live co-pilot (副仪表) uses the same read-only pipeline in `.live` mode.
    func startLiveCoPilot() {
        guard authenticated else {
            telemetryNotice = "请先连接并认证车辆后再打开副仪表（只读遥测）。"
            log("[WARN] 副仪表未启动: 车辆未完成认证")
            return
        }
        let session = LiveRegisterReader(session: telemetryVehicleSession)
        telemetryPipeline.start(mode: .live,
                                vehicleSN: identity?.serial,
                                reader: { board, register, length, timeout in
                                    try await session.readRegister(board: board,
                                                                   register: register,
                                                                   length: length,
                                                                   timeout: timeout)
                                })
        liveCoPilotActive = true
        log("副仪表（驻车演示）启动: 只读 BLE 遥测驱动当前主题")
    }

    func stopLiveCoPilot() {
        _ = telemetryPipeline.stop(vehicleSN: identity?.serial)
        liveCoPilotActive = false
        log("副仪表已关闭")
    }

    // MARK: - Recordings list

    func refreshTelemetryRecordings() {
        var list = telemetryStore.list()
        if let sample = TelemetryRecordingStore.loadBundledSample() {
            list.append(sample)
        }
        telemetryRecordings = list
    }

    func deleteTelemetryRecording(_ recording: TelemetryRecording) {
        guard !recording.isSynthetic else { return }
        telemetryStore.delete(recording)
        refreshTelemetryRecordings()
        log("已删除遥测录制: \(recording.name)")
    }

    // MARK: - Open simulator in replay mode

    func openSimulatorReplay(recording: TelemetryRecording,
                             file entry: ThemeFileEntry) {
        openReplayRequest(recording: recording,
                          themeName: entry.displayName,
                          dataURL: entry.url)
    }

    func openSimulatorReplay(recording: TelemetryRecording,
                             builtinTheme theme: BuiltinTheme) {
        guard let url = AppModel.bundledURL(theme.rawValue, "ntm") else {
            notice = "内置 \(theme.title) 主题缺失，无法回放。"
            return
        }
        openReplayRequest(recording: recording, themeName: theme.title, dataURL: url)
    }

    private func openReplayRequest(recording: TelemetryRecording, themeName: String, dataURL: URL) {
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: dataURL) }.value
            self.openSimulatorPath = dataURL.standardizedFileURL.path
            self.simulatorReload = nil
            self.simulatorRequest = ThemeSimulatorRequest(
                themeName: themeName,
                data: data,
                failureMessage: data == nil ? "无法读取主题文件。" : nil,
                autoPlayTour: false,
                replayRecording: recording,
                liveCoPilot: false,
                themeFileURL: dataURL
            )
            self.log("打开遥测回放: \(recording.name) → \(themeName)（1x/2x/4x + 拖动 + 循环）")
        }
    }

    func openLiveCoPilotSimulator() {
        guard let theme = currentThemeForCoPilot() else {
            telemetryNotice = "没有可用的主题用于副仪表；请先导入或确认内置主题。"
            return
        }
        switch theme {
        case .builtin(let builtin):
            Task {
                let data = await Task.detached(priority: .userInitiated) {
                    AppModel.bundledURL(builtin.rawValue, "ntm").flatMap { try? Data(contentsOf: $0) }
                }.value
                self.openSimulatorPath = nil
                self.simulatorRequest = ThemeSimulatorRequest(
                    themeName: builtin.title,
                    data: data,
                    failureMessage: data == nil ? "无法读取内置主题。" : nil,
                    autoPlayTour: false,
                    replayRecording: nil,
                    liveCoPilot: true,
                    themeFileURL: nil
                )
            }
        case .file(let entry):
            let data = try? Data(contentsOf: entry.url)
            openSimulatorPath = entry.url.standardizedFileURL.path
            simulatorRequest = ThemeSimulatorRequest(
                themeName: entry.displayName,
                data: data,
                failureMessage: data == nil ? "无法读取主题文件。" : nil,
                autoPlayTour: false,
                replayRecording: nil,
                liveCoPilot: true,
                themeFileURL: entry.url
            )
        }
    }

    private func currentThemeForCoPilot() -> CoPilotThemeChoice? {
        if let entry = localThemeFiles.first(where: { $0.isValid }) {
            return .file(entry)
        }
        if let builtin = AppModel.availableBuiltinThemes.first {
            return .builtin(builtin)
        }
        return nil
    }
}

enum CoPilotThemeChoice {
    case builtin(BuiltinTheme)
    case file(ThemeFileEntry)
}

/// Sendable adapter around `VehicleSession.readRegister` for the telemetry pipeline.
struct LiveRegisterReader: Sendable {
    let session: VehicleSession
    func readRegister(board: UInt8, register: UInt8, length: Int, timeout: TimeInterval) async throws -> [UInt8] {
        try await session.readRegister(board: board, register: register, length: length, timeout: timeout)
    }
}
