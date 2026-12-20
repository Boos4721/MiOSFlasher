import Foundation
import MiOSFlasherCore

/// F6 + W1 + W2 AppModel 集成：只读遥测录制、录制列表、回放与副仪表打开入口。
extension AppModel {

    // MARK: - Recording session (BLE read-only)

    /// Start a read-only telemetry recording against the currently authenticated vehicle.
    /// `sessionStart` is the shared zero for telemetry `t` and GPS `t`.
    func startTelemetryRecording(sessionStart: Date = Date()) {
        guard authenticated else {
            telemetryNotice = "请先连接并认证车辆后再开始录制（录制全程只读，不会写入任何寄存器）。"
            log("[WARN] 遥测录制未启动: 车辆未完成认证")
            return
        }
        guard telemetryPipeline.mode == .idle else {
            log("[WARN] 遥测录制已在进行中")
            return
        }
        configureTelemetryPipelineHandlers()
        let session = LiveRegisterReader(session: telemetryVehicleSession)
        telemetryPipeline.start(mode: .recording,
                                vehicleSN: identity?.serial,
                                reader: { board, register, length, timeout in
                                    try await session.readRegister(board: board,
                                                                   register: register,
                                                                   length: length,
                                                                   timeout: timeout)
                                },
                                sessionStart: sessionStart,
                                headroomProvider: { [weak self] in
                                    guard let self else { return 0 }
                                    return await self.telemetryVehicleSession.encryptionCounterHeadroom()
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
        configureTelemetryPipelineHandlers()
        let session = LiveRegisterReader(session: telemetryVehicleSession)
        telemetryPipeline.start(mode: .live,
                                vehicleSN: identity?.serial,
                                reader: { board, register, length, timeout in
                                    try await session.readRegister(board: board,
                                                                   register: register,
                                                                   length: length,
                                                                   timeout: timeout)
                                },
                                headroomProvider: { [weak self] in
                                    guard let self else { return 0 }
                                    return await self.telemetryVehicleSession.encryptionCounterHeadroom()
                                })
        liveCoPilotActive = true
        log("副仪表（驻车演示）启动: 只读 BLE 遥测驱动当前主题")
    }

    func stopLiveCoPilot() {
        _ = telemetryPipeline.stop(vehicleSN: identity?.serial)
        liveCoPilotActive = false
        log("副仪表已关闭")
    }

    /// Wire pipeline checkpoints/auto-stop to the recording store. Checkpoints
    /// reuse the session id so they overwrite the same file.
    private func configureTelemetryPipelineHandlers() {
        telemetryPipeline.checkpointHandler = { [weak self] recording in
            guard let self else { return }
            do {
                _ = try self.telemetryStore.save(recording)
            } catch {
                self.log("[ERR] 遥测断点保存失败: \(error.localizedDescription)")
            }
        }
        telemetryPipeline.autoStopHandler = { [weak self] reason in
            guard let self else { return }
            if let recording = self.telemetryPipeline.stop(vehicleSN: self.identity?.serial) {
                do {
                    _ = try self.telemetryStore.save(recording)
                    self.log("遥测录制已自动保存: \(recording.name) · \(recording.samples.count) 个采样")
                } catch {
                    self.log("[ERR] 自动保存遥测录制失败: \(error.localizedDescription)")
                }
            }
            self.refreshTelemetryRecordings()
            self.telemetryNotice = reason
            self.log("[WARN] 遥测录制自动停止: \(reason)")
        }
    }

    // MARK: - Discovery scan (read-only register change finder)

    /// Start pass 1 of the read-only discovery scan (3 boards x 256 registers).
    func startTelemetryDiscoveryScan() {
        guard authenticated else {
            telemetryNotice = "请先连接并认证车辆后再进行寄存器扫描（只读，不写入）。"
            log("[WARN] 遥测扫描未启动: 车辆未完成认证")
            return
        }
        guard telemetryPipeline.mode == .idle else {
            telemetryNotice = "录制或实时副仪表进行中，请先停止后再扫描寄存器。"
            return
        }
        let session = LiveRegisterReader(session: telemetryVehicleSession)
        Task { [weak self] in
            guard let self else { return }
            await self.telemetryPipeline.startDiscoveryScan(reader: { board, register, length, timeout in
                try await session.readRegister(board: board, register: register, length: length, timeout: timeout)
            })
            let pipeline = self.telemetryPipeline
            guard pipeline.scanPhase == .awaitingSecondPass else {
                self.log("[遥测扫描] 第一遍未完成: \(pipeline.scanStatusText)")
                return
            }
            let skipped = pipeline.scanSkippedBoards
            self.log("[遥测扫描] 第一遍基线完成（只读）" + (skipped.isEmpty ? "" : "；连续超时已跳过板: \(skipped.joined(separator: ", "))"))
        }
    }

    /// Start pass 2 after the user shifted gear / spun the wheel; diffs and logs changes.
    func runTelemetryDiscoverySecondPass() {
        Task { [weak self] in
            guard let self else { return }
            await self.telemetryPipeline.runDiscoverySecondPass()
            let pipeline = self.telemetryPipeline
            guard pipeline.scanPhase == .completed else { return }
            let changed = pipeline.scanChangedRegisters
            if changed.isEmpty {
                self.log("[遥测扫描] 第二遍完成: 未发现变化的寄存器")
            } else {
                for entry in changed {
                    self.log("[遥测扫描] \(entry.board) \(String(format: "0x%02X", entry.register)): \(entry.beforeHex ?? "—") -> \(entry.afterHex)")
                }
                self.log("[遥测扫描] 第二遍完成: 发现 \(changed.count) 个变化寄存器")
            }
            if !pipeline.scanSkippedBoards.isEmpty {
                self.log("[遥测扫描] 连续超时已跳过板: \(pipeline.scanSkippedBoards.joined(separator: ", "))")
            }
        }
    }

    func cancelTelemetryDiscoveryScan() {
        telemetryPipeline.cancelDiscoveryScan()
        log("遥测扫描已取消（未写入任何寄存器）")
    }

    // MARK: - Recordings list

    /// Decode recordings on a detached task (file I/O + JSON) and publish on main.
    func refreshTelemetryRecordings() {
        let store = telemetryStore
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> (list: [TelemetryRecording], corrupt: [String]) in
                let listed = store.listWithDiagnostics()
                var list = listed.recordings
                if let sample = TelemetryRecordingStore.loadBundledSample() {
                    list.append(sample)
                }
                return (list, listed.corruptFiles)
            }.value
            guard let self else { return }
            self.telemetryRecordings = result.list
            if !result.corrupt.isEmpty {
                self.log("[WARN] 发现 \(result.corrupt.count) 个损坏的遥测录制文件，已跳过: \(result.corrupt.joined(separator: ", "))")
                self.telemetryNotice = "有 \(result.corrupt.count) 个损坏的遥测录制文件无法读取，已跳过（详情见运行日志）。"
            }
        }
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
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            notice = "内置 \(theme.title) 主题缺失，无法回放。"
            return
        }
        openReplayRequest(recording: recording, themeName: theme.title, dataURL: url)
    }

    private func openReplayRequest(recording: TelemetryRecording, themeName: String, dataURL: URL) {
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: dataURL) }.value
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
                    AppModel.effectiveBuiltinThemeURL(for: builtin).flatMap { try? Data(contentsOf: $0) }
                }.value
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
