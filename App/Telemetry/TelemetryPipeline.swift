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

    @Published private(set) var mode: Mode = .idle
    @Published private(set) var probeResult: TelemetryProbeResult?
    @Published private(set) var latestSample: TelemetrySample?
    @Published private(set) var verifiedCandidates: [TelemetryRegisterCandidate] = []
    @Published private(set) var statusText = "未开始"
    @Published private(set) var recordedSampleCount = 0
    @Published private(set) var errorMessage: String?

    private var reader: RegisterReader?
    private var pollTask: Task<Void, Never>?
    private var startedAt: Date?
    private var samples: [TelemetrySample] = []
    private var gps: TelemetryGPSTrack?
    private let sampleInterval: TimeInterval = 0.2

    /// Start a probe + recording session. Returns the recording when stopped.
    func start(mode: Mode,
               vehicleSN: String?,
               reader: @escaping RegisterReader,
               gpsTrack: TelemetryGPSTrack? = nil) {
        guard self.mode == .idle || self.mode == .recording || self.mode == .live else { return }
        stopPolling()
        self.reader = reader
        self.mode = .probing
        self.gps = gpsTrack
        self.samples = []
        self.recordedSampleCount = 0
        self.errorMessage = nil
        self.probeResult = nil
        self.latestSample = nil
        let targetMode = mode
        statusText = "正在探测候选遥测寄存器（只读）…"
        pollTask = Task { [weak self] in
            guard let self else { return }
            await self.probe()
            guard !Task.isCancelled, self.probeResult != nil else { return }
            self.mode = targetMode
            self.startedAt = Date()
            let interval = self.sampleInterval
            while !Task.isCancelled {
                await self.pollOnce()
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    /// Update the GPS track while recording (filled by the location recorder).
    func updateGPSTrack(_ track: TelemetryGPSTrack?) {
        gps = track
    }

    /// Stop polling and return the completed recording (nil if nothing recorded).
    @discardableResult
    func stop(name: String? = nil, vehicleSN: String? = nil) -> TelemetryRecording? {
        stopPolling()
        guard mode == .recording || mode == .live || mode == .probing else { return nil }
        mode = .idle
        statusText = "已停止"
        guard !samples.isEmpty else {
            errorMessage = "没有采集到任何采样（未探测到可用寄存器或立即停止）。"
            return nil
        }
        let duration = samples.last?.t ?? 0
        let recording = TelemetryRecording(name: name ?? "遥测录制 \(Int(Date().timeIntervalSince1970))",
                                           vehicleSN: vehicleSN,
                                           durationSeconds: duration,
                                           sampleIntervalSeconds: sampleInterval,
                                           manifest: probeResult?.verified ?? [],
                                           samples: samples,
                                           gpsTrack: gps,
                                           isSynthetic: false)
        return recording
    }

    func cancel() {
        stopPolling()
        mode = .idle
        samples = []
        recordedSampleCount = 0
        statusText = "已取消"
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func probe() async {
        guard let reader = reader else { return }
        var responses: [String: [UInt8]?] = [:]
        for candidate in TelemetryRegisterTable.candidates {
            if Task.isCancelled { return }
            let raw: [UInt8]?
            do {
                raw = try await reader(candidate.boardAddress,
                                       candidate.register,
                                       max(1, candidate.length),
                                       0.8)
            } catch {
                raw = nil
            }
            responses[candidate.key] = raw
        }
        let result = TelemetryRegisterProbe.filter(responses: responses)
        probeResult = result
        verifiedCandidates = TelemetryRegisterTable.candidates.filter { candidate in
            result.verified.contains { $0.field == candidate.field && $0.board == candidate.board && $0.register == candidate.register }
        }
        if result.verified.isEmpty {
            statusText = "未探测到任何可用遥测寄存器（车辆可能不支持这些候选地址）；不写入任何寄存器。"
        } else {
            statusText = "已探测 \(result.verified.count) 个可用寄存器，开始只读轮询"
        }
    }

    private func pollOnce() async {
        guard let reader = reader, let probe = probeResult, !probe.verified.isEmpty else { return }
        var values: [TelemetryRegisterCandidate.Field: Double] = [:]
        for candidate in verifiedCandidates {
            if Task.isCancelled { return }
            do {
                let bytes = try await reader(candidate.boardAddress,
                                             candidate.register,
                                             max(1, candidate.length),
                                             0.6)
                if let value = TelemetryRegisterProbe.decode(candidate: candidate, bytes: bytes) {
                    values[candidate.field] = value
                }
            } catch {
                continue
            }
        }
        guard !values.isEmpty else { return }
        let t = Date().timeIntervalSince(startedAt ?? Date())
        var sample = TelemetryRegisterProbe.sample(t: max(0, t), values: values)
        if let point = currentGPS(t: sample.t) {
            sample.latitude = point.latitude
            sample.longitude = point.longitude
        }
        latestSample = sample
        if mode == .recording || mode == .live {
            if samples.count < TelemetryRecording.maxSamples {
                samples.append(sample)
                recordedSampleCount = samples.count
            }
        }
    }

    private func currentGPS(t: Double) -> (latitude: Double, longitude: Double)? {
        guard let track = gps, let last = track.points.last else { return nil }
        if abs(last.t - t) < 1.5 { return (last.latitude, last.longitude) }
        return nil
    }
}
