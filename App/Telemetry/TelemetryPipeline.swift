import Foundation
import MiOSFlasherCore

/// 只读 BLE 遥测流水线（F6 / W1）：先「探测」候选寄存器，只轮询应答的寄存器；
/// 录制与实时副仪表模式，**绝不写入任何寄存器**。
@MainActor
final class TelemetryPipeline: ObservableObject {
    typealias RegisterReader = (UInt8, UInt8, Int, TimeInterval) async throws -> [UInt8]

    enum Mode: Equatable {
        case idle
        case probing
        case recording
        case live
    }

    /// Two-pass discovery scan state (read-only register change finder).
    enum DiscoveryScanPhase: Equatable {
        case idle
        case baseline
        case awaitingSecondPass
        case secondPass
        case completed
        case cancelled
    }

    // Auto-stop / safety thresholds.
    static let autoStopEmptyPollLimit = 15
    static let checkpointSampleInterval = 300
    static let headroomCheckPollInterval = 50
    static let minimumCounterHeadroom = 1500
    static let headroomAutoStopReason = "加密计数接近上限，已自动保存；请断开重连车辆后继续录制"
    static let emptyPollsAutoStopReason = "连续 \(autoStopEmptyPollLimit) 次轮询未返回遥测数据，已自动保存并停止"
    static let maxSamplesAutoStopReason = "采样数已达上限，已自动保存并停止"
    static let probeTimeout: TimeInterval = 0.8
    /// BMS/BFG meter board (0x10) answers slower than DIS/TFT (NinebotDebug
    /// allows 4 s per BFG read); a short window made the charge register
    /// miss probing and fall back to wrong data. Probe it patiently.
    static let bmsProbeTimeout: TimeInterval = 3.0
    static let probeRetryDelay: TimeInterval = 0.12
    static let pollReadTimeout: TimeInterval = 0.6
    static let discoveryReadTimeout: TimeInterval = 0.2

    @Published private(set) var mode: Mode = .idle
    @Published private(set) var probeResult: TelemetryProbeResult?
    @Published private(set) var latestSample: TelemetrySample?
    @Published private(set) var verifiedCandidates: [TelemetryRegisterCandidate] = []
    @Published private(set) var statusText = "未开始"
    @Published private(set) var recordedSampleCount = 0
    @Published private(set) var errorMessage: String?
    /// Wall-clock time of the last poll that produced values (drives stale badge).
    @Published private(set) var lastSampleAt: Date?
    /// Consecutive polls that failed to decode any value.
    @Published private(set) var consecutiveFailures = 0
    /// Stable recording id for one `start(...)` session (checkpoint overwrite key).
    @Published private(set) var sessionID = UUID()

    // MARK: Discovery scan (read-only, never writes registers)

    @Published private(set) var scanProgress: Double = 0
    @Published private(set) var scanPhase: DiscoveryScanPhase = .idle
    @Published private(set) var scanChangedRegisters: [TelemetryDiscoveryScan.ChangedRegister] = []
    @Published private(set) var scanSkippedBoards: [String] = []
    @Published private(set) var scanStatusText = ""

    /// Called every `checkpointSampleInterval` samples (and once on auto-stop)
    /// with a snapshot that keeps the stable `sessionID` (same-id overwrite).
    var checkpointHandler: ((TelemetryRecording) -> Void)?
    /// Called on auto-stop with the human-readable reason.
    var autoStopHandler: ((String) -> Void)?

    private var reader: RegisterReader?
    private var pollTask: Task<Void, Never>?
    /// Session zero: set synchronously in `start` before probing so telemetry
    /// `t` and GPS `t` share the same origin.
    private var sessionStartedAt: Date?
    private var startedAt: Date?
    private var sessionName = ""
    private var sessionVehicleSN: String?
    private var headroomProvider: (() async -> Int)?
    private var samples: [TelemetrySample] = []
    private var gps: TelemetryGPSTrack?
    private var hasFinishedSession = false
    private var consecutiveEmptyPolls = 0
    private var pollCount = 0
    private let sampleInterval: TimeInterval = 0.2

    private var scanReader: RegisterReader?
    private var scanBaseline: TelemetryDiscoveryScan.ScanResult?
    private var scanCancelled = false

    var isDiscoveryScanActive: Bool {
        scanPhase == .baseline || scanPhase == .awaitingSecondPass || scanPhase == .secondPass
    }

    /// Start a probe + recording session. Returns the recording when stopped.
    func start(mode: Mode,
               vehicleSN: String?,
               reader: @escaping RegisterReader,
               gpsTrack: TelemetryGPSTrack? = nil,
               sessionStart: Date? = nil,
               headroomProvider: (() async -> Int)? = nil) {
        guard self.mode == .idle || self.mode == .recording || self.mode == .live else { return }
        stopPolling()
        // Session zero is fixed synchronously before the probe so telemetry t
        // and GPS t share the same origin.
        let startDate = sessionStart ?? Date()
        self.sessionStartedAt = startDate
        self.startedAt = startDate
        self.reader = reader
        self.gps = gpsTrack
        self.headroomProvider = headroomProvider
        self.mode = .probing
        self.samples = []
        self.recordedSampleCount = 0
        self.errorMessage = nil
        self.probeResult = nil
        self.latestSample = nil
        self.lastSampleAt = nil
        self.consecutiveFailures = 0
        self.consecutiveEmptyPolls = 0
        self.pollCount = 0
        self.hasFinishedSession = false
        self.sessionID = UUID()
        self.sessionName = "遥测录制 \(Int(startDate.timeIntervalSince1970))"
        self.sessionVehicleSN = vehicleSN
        let targetMode = mode
        statusText = "正在探测候选遥测寄存器（只读）…"
        pollTask = Task { [weak self] in
            guard let self else { return }
            await self.probe()
            guard !Task.isCancelled,
                  let probe = self.probeResult,
                  !probe.verified.isEmpty else {
                if !Task.isCancelled, self.probeResult?.verified.isEmpty == true {
                    // Never enter recording/live when nothing answered the probe.
                    self.mode = .idle
                }
                return
            }
            self.mode = targetMode
            let interval = self.sampleInterval
            var schedule = TelemetryPollSchedule(start: self.startedAt ?? startDate, interval: interval)
            while !Task.isCancelled {
                let sleep = schedule.nextSleep()
                if sleep > 0 {
                    do {
                        try await Task.sleep(nanoseconds: UInt64(sleep * 1_000_000_000))
                    } catch {
                        break
                    }
                }
                if Task.isCancelled { break }
                await self.pollOnce()
                if self.mode == .idle || Task.isCancelled { break }
            }
        }
    }

    /// Update the GPS track while recording (filled by the location recorder).
    func updateGPSTrack(_ track: TelemetryGPSTrack?) {
        gps = track
    }

    /// Stop polling and return the completed recording (nil if nothing recorded).
    /// Still returns the recording after an auto-stop (mode already `.idle`).
    @discardableResult
    func stop(name: String? = nil, vehicleSN: String? = nil) -> TelemetryRecording? {
        stopPolling()
        let wasActive = mode == .recording || mode == .live || mode == .probing
        guard wasActive || hasFinishedSession else { return nil }
        let finishedByAutoStop = hasFinishedSession
        mode = .idle
        hasFinishedSession = false
        if !finishedByAutoStop { statusText = "已停止" }
        guard !samples.isEmpty else {
            if errorMessage == nil {
                errorMessage = "没有采集到任何采样（未探测到可用寄存器或立即停止）。"
            }
            return nil
        }
        return makeRecording(name: name ?? sessionName,
                             vehicleSN: vehicleSN ?? sessionVehicleSN)
    }

    func cancel() {
        stopPolling()
        mode = .idle
        hasFinishedSession = false
        samples = []
        recordedSampleCount = 0
        lastSampleAt = nil
        consecutiveFailures = 0
        consecutiveEmptyPolls = 0
        pollCount = 0
        errorMessage = nil
        statusText = "已取消"
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Probe

    private func probe() async {
        guard let reader = reader else { return }
        var responses: [String: [UInt8]?] = [:]
        for candidate in TelemetryRegisterTable.candidates {
            responses[candidate.key] = nil
        }
        // Grouped reads: one physical read per (board, register, length),
        // one retry after a 120 ms drain delay on failure.
        for group in TelemetryRegisterProbe.readGroups() {
            if Task.isCancelled { return }
            let bytes = await readWithRetry(reader: reader,
                                            board: group.boardAddress,
                                            register: group.register,
                                            length: max(1, group.length),
                                            timeout: group.boardAddress == 0x10 ? Self.bmsProbeTimeout : Self.probeTimeout)
            for candidate in group.candidates {
                responses[candidate.key] = bytes
            }
        }
        if Task.isCancelled { return }
        let result = TelemetryRegisterProbe.filter(responses: responses)
        probeResult = result
        verifiedCandidates = TelemetryRegisterTable.candidates.filter { candidate in
            result.verified.contains { $0.field == candidate.field && $0.board == candidate.board && $0.register == candidate.register }
        }
        if result.verified.isEmpty {
            mode = .idle
            errorMessage = "未探测到任何可用遥测寄存器（车辆可能不支持这些候选地址）；未进入录制/实时模式，不写入任何寄存器。"
            statusText = "未探测到任何可用遥测寄存器（车辆可能不支持这些候选地址）；不写入任何寄存器。"
        } else {
            statusText = "已探测 \(result.verified.count) 个可用寄存器，开始只读轮询"
        }
    }

    private func readWithRetry(reader: RegisterReader,
                               board: UInt8,
                               register: UInt8,
                               length: Int,
                               timeout: TimeInterval) async -> [UInt8]? {
        for attempt in 0..<2 {
            if Task.isCancelled { return nil }
            do {
                let bytes = try await reader(board, register, length, timeout)
                if !bytes.isEmpty { return bytes }
            } catch {
                // Fall through to the drain delay and single retry.
            }
            if attempt == 0 {
                // 120 ms drain delay before retrying a failed probe read.
                try? await Task.sleep(nanoseconds: UInt64(Self.probeRetryDelay * 1_000_000_000))
                if Task.isCancelled { return nil }
            }
        }
        return nil
    }

    // MARK: - Poll

    private func pollOnce() async {
        guard let reader = reader, let probe = probeResult, !probe.verified.isEmpty else { return }
        let pollStart = Date()
        pollCount += 1
        var values: [TelemetryRegisterCandidate.Field: Double] = [:]
        // One BLE read per group (e.g. DIS 0x44 decodes five bit fields).
        for group in TelemetryRegisterProbe.readGroups(verifiedCandidates) {
            if Task.isCancelled { return }
            do {
                let bytes = try await reader(group.boardAddress,
                                             group.register,
                                             max(1, group.length),
                                             Self.pollReadTimeout)
                let decoded = TelemetryRegisterProbe.values(fromGroupBytes: bytes, group: group)
                for (field, value) in decoded {
                    values[field] = value
                }
            } catch {
                continue
            }
        }
        if Task.isCancelled { return }
        guard !values.isEmpty else {
            consecutiveEmptyPolls += 1
            consecutiveFailures += 1
            if consecutiveEmptyPolls >= Self.autoStopEmptyPollLimit {
                autoStop(reason: Self.emptyPollsAutoStopReason)
            }
            return
        }
        consecutiveEmptyPolls = 0
        consecutiveFailures = 0
        let t = max(0, pollStart.timeIntervalSince(startedAt ?? pollStart))
        var sample = TelemetryRegisterProbe.sample(t: t, values: values)
        if let point = currentGPS(t: sample.t) {
            sample.latitude = point.latitude
            sample.longitude = point.longitude
        }
        latestSample = sample
        lastSampleAt = Date()
        if mode == .recording || mode == .live {
            if samples.count < TelemetryRecording.maxSamples {
                samples.append(sample)
                recordedSampleCount = samples.count
                if samples.count % Self.checkpointSampleInterval == 0 {
                    checkpointHandler?(makeRecording(name: sessionName, vehicleSN: sessionVehicleSN))
                }
                if samples.count >= TelemetryRecording.maxSamples {
                    autoStop(reason: Self.maxSamplesAutoStopReason)
                    return
                }
            }
        }
        // Encryption counter headroom: checked every 50 polls.
        if pollCount % Self.headroomCheckPollInterval == 0, let headroomProvider = headroomProvider {
            let headroom = await headroomProvider()
            if Task.isCancelled { return }
            if headroom < Self.minimumCounterHeadroom {
                autoStop(reason: Self.headroomAutoStopReason)
            }
        }
    }

    private func currentGPS(t: Double) -> (latitude: Double, longitude: Double)? {
        gps?.position(at: t)
    }

    private func makeRecording(name: String, vehicleSN: String?) -> TelemetryRecording {
        TelemetryRecording(id: sessionID,
                           name: name,
                           createdAt: sessionStartedAt ?? Date(),
                           vehicleSN: vehicleSN,
                           durationSeconds: samples.last?.t ?? 0,
                           sampleIntervalSeconds: sampleInterval,
                           manifest: probeResult?.verified ?? [],
                           samples: samples,
                           gpsTrack: gps,
                           isSynthetic: false)
    }

    /// Auto-stop: keep samples, save a final checkpoint, notify the app.
    private func autoStop(reason: String) {
        guard mode == .recording || mode == .live || mode == .probing else { return }
        stopPolling()
        mode = .idle
        hasFinishedSession = true
        statusText = reason
        errorMessage = reason
        guard !samples.isEmpty else {
            autoStopHandler?(reason)
            return
        }
        let snapshot = makeRecording(name: sessionName, vehicleSN: sessionVehicleSN)
        checkpointHandler?(snapshot)
        autoStopHandler?(reason)
    }

    // MARK: - Discovery scan (two-pass, read-only)

    /// Pass 1: collect a baseline of every candidate board/register. When this
    /// returns with `.awaitingSecondPass`, the UI should prompt the user to
    /// shift gear / spin the wheel and call `runDiscoverySecondPass()`.
    func startDiscoveryScan(reader: @escaping RegisterReader) async {
        guard mode == .idle else {
            scanStatusText = "录制或实时副仪表进行中，无法同时扫描寄存器。"
            return
        }
        scanReader = reader
        scanBaseline = nil
        scanCancelled = false
        scanChangedRegisters = []
        scanSkippedBoards = []
        scanProgress = 0
        scanPhase = .baseline
        scanStatusText = "第一遍扫描：正在记录基线（只读）…"
        let result = await runDiscoveryPass(reader: reader, progressRange: 0...0.5)
        guard !scanCancelled, !Task.isCancelled else {
            finishDiscoveryCancelled()
            return
        }
        scanBaseline = result
        scanSkippedBoards = result.skippedBoards
        scanProgress = 0.5
        scanPhase = .awaitingSecondPass
        scanStatusText = "第一遍基线完成（\(result.readings.count) 个寄存器）。请切换档位或转动车轮后点击「第二遍扫描」。"
    }

    /// Pass 2: re-read the same map, diff against the baseline and publish
    /// the changed registers. Never writes registers.
    func runDiscoverySecondPass() async {
        guard scanPhase == .awaitingSecondPass,
              let reader = scanReader,
              let baseline = scanBaseline else { return }
        scanCancelled = false
        scanPhase = .secondPass
        scanStatusText = "第二遍扫描：正在对比变化（只读）…"
        let second = await runDiscoveryPass(reader: reader, progressRange: 0.5...1.0)
        guard !scanCancelled, !Task.isCancelled else {
            finishDiscoveryCancelled()
            return
        }
        let changed = TelemetryDiscoveryScan.changedRegisters(baseline: baseline, second: second)
        scanChangedRegisters = changed
        scanSkippedBoards = Array(Set(baseline.skippedBoards + second.skippedBoards)).sorted()
        scanProgress = 1
        scanPhase = .completed
        scanStatusText = changed.isEmpty
            ? "扫描完成：未发现变化的寄存器（结果已写入运行日志）。"
            : "扫描完成：发现 \(changed.count) 个变化寄存器（结果已写入运行日志）。"
    }

    /// Request cancellation of an in-flight scan (checked between reads).
    func cancelDiscoveryScan() {
        guard isDiscoveryScanActive else { return }
        scanCancelled = true
        if scanPhase == .awaitingSecondPass {
            finishDiscoveryCancelled()
        }
    }

    func resetDiscoveryScan() {
        guard !isDiscoveryScanActive else { return }
        scanCancelled = false
        scanReader = nil
        scanBaseline = nil
        scanChangedRegisters = []
        scanSkippedBoards = []
        scanProgress = 0
        scanPhase = .idle
        scanStatusText = ""
    }

    private func finishDiscoveryCancelled() {
        scanCancelled = false
        scanPhase = .cancelled
        scanStatusText = "扫描已取消（未写入任何寄存器）。"
    }

    private func runDiscoveryPass(reader: RegisterReader,
                                  progressRange: ClosedRange<Double>) async -> TelemetryDiscoveryScan.ScanResult {
        var readings: [TelemetryDiscoveryScan.RegisterReading] = []
        var skippedBoards: [String] = []
        let boards = TelemetryDiscoveryScan.boards
        let registers = TelemetryDiscoveryScan.registers
        let total = max(1, boards.count * registers.count)
        var completed = 0
        for board in boards {
            var consecutiveTimeouts = 0
            var skipped = false
            for register in registers {
                if scanCancelled || Task.isCancelled {
                    return TelemetryDiscoveryScan.ScanResult(readings: readings, skippedBoards: skippedBoards)
                }
                if skipped {
                    completed += 1
                    updateScanProgress(completed: completed, total: total, range: progressRange)
                    continue
                }
                var rawHex: String?
                do {
                    let bytes = try await reader(board.address,
                                                 register,
                                                 TelemetryDiscoveryScan.readLength,
                                                 Self.discoveryReadTimeout)
                    consecutiveTimeouts = 0
                    if !bytes.isEmpty {
                        rawHex = Hex.encode(bytes)
                    }
                } catch {
                    if Self.isTimeout(error) {
                        consecutiveTimeouts += 1
                        if consecutiveTimeouts >= TelemetryDiscoveryScan.maxConsecutiveTimeoutsPerBoard {
                            skipped = true
                            skippedBoards.append(board.name)
                        }
                    }
                }
                readings.append(TelemetryDiscoveryScan.RegisterReading(board: board.name,
                                                                      boardAddress: board.address,
                                                                      register: register,
                                                                      rawHex: rawHex))
                completed += 1
                updateScanProgress(completed: completed, total: total, range: progressRange)
            }
        }
        return TelemetryDiscoveryScan.ScanResult(readings: readings, skippedBoards: skippedBoards)
    }

    private func updateScanProgress(completed: Int, total: Int, range: ClosedRange<Double>) {
        let fraction = Double(completed) / Double(total)
        let value = range.lowerBound + (range.upperBound - range.lowerBound) * fraction
        let clamped = min(1, max(0, value))
        if abs(clamped - scanProgress) >= 0.002 || completed == total {
            scanProgress = clamped
        }
    }

    private static func isTimeout(_ error: Error) -> Bool {
        if case NinebotError.timeout = error { return true }
        return false
    }

    #if DEBUG
    /// DEBUG-only screenshot/preview hook (env `MIOS_UI_DEMO_TELEMETRY_DEMO`).
    /// Never used by Release/Hotspot builds; injects presentation state only.
    func applyDemoState(_ name: String) {
        let demoNow = Date()
        switch name {
        case "recording":
            mode = .recording
            statusText = "已探测 9 个可用寄存器，开始只读轮询"
            errorMessage = nil
            recordedSampleCount = 42
            lastSampleAt = demoNow.addingTimeInterval(-3)
            latestSample = TelemetrySample(t: 8.4,
                                           speedKmh: 36,
                                           gear: "D",
                                           gearCode: 3,
                                           batteryPercent: 78,
                                           charging: false,
                                           voltageV: 48.6)
            verifiedCandidates = TelemetryRegisterTable.candidates
            probeResult = TelemetryRegisterProbe.filter(
                candidates: TelemetryRegisterTable.candidates,
                responses: Dictionary(uniqueKeysWithValues: TelemetryRegisterTable.candidates.map {
                    ($0.key, $0.decode == .u32le ? [0x90, 0x9E, 0x03, 0x00] : [0x2A, 0x01])
                }))
        case "scan":
            scanPhase = .completed
            scanProgress = 1
            scanChangedRegisters = [
                TelemetryDiscoveryScan.ChangedRegister(board: "DIS", boardAddress: 1, register: 0x36,
                                                       beforeHex: "0300", afterHex: "0400"),
                TelemetryDiscoveryScan.ChangedRegister(board: "DIS", boardAddress: 1, register: 0x35,
                                                       beforeHex: "a401", afterHex: "0000"),
                TelemetryDiscoveryScan.ChangedRegister(board: "BMS", boardAddress: 0x10, register: 0x02,
                                                       beforeHex: nil, afterHex: "4c")
            ]
            scanStatusText = "扫描完成：发现 3 个变化寄存器（结果已写入运行日志）。"
        case "scan_awaiting":
            scanPhase = .awaitingSecondPass
            scanProgress = 0.5
            scanStatusText = "第一遍基线完成（768 个寄存器）。请切换档位或转动车轮后点击「第二遍扫描」。"
        default:
            break
        }
    }
    #endif
}
