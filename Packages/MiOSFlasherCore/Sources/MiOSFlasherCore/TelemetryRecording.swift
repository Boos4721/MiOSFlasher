import Foundation

// MARK: - Telemetry sample + register probe manifest

/// One timestamped sample in a telemetry recording. All fields are optional
/// because only registers that answered the probe are polled.
public struct TelemetrySample: Codable, Equatable, Sendable {
    /// Seconds since the start of the recording.
    public var t: Double
    public var speedKmh: Double?
    public var gear: String?
    /// Raw firmware NR_GEAR_ID (0=P/H,1=A,2=E,3=D,4=S,5=X1,6=X2); nil when unknown.
    /// Optional for backward compatibility with recordings written before this field existed.
    public var gearCode: Int?
    public var batteryPercent: Double?
    public var turnLeft: Bool?
    public var turnRight: Bool?
    public var hazard: Bool?
    public var beamOn: Bool?
    public var charging: Bool?
    public var voltageV: Double?
    public var motorTempC: Double?
    public var odometerKm: Double?
    public var tripKm: Double?
    /// GPS fix at the same timestamp (W2 road-test track), when recorded.
    public var latitude: Double?
    public var longitude: Double?

    public init(t: Double,
                speedKmh: Double? = nil,
                gear: String? = nil,
                gearCode: Int? = nil,
                batteryPercent: Double? = nil,
                turnLeft: Bool? = nil,
                turnRight: Bool? = nil,
                hazard: Bool? = nil,
                beamOn: Bool? = nil,
                charging: Bool? = nil,
                voltageV: Double? = nil,
                motorTempC: Double? = nil,
                odometerKm: Double? = nil,
                tripKm: Double? = nil,
                latitude: Double? = nil,
                longitude: Double? = nil) {
        self.t = t
        self.speedKmh = speedKmh
        self.gear = gear
        self.gearCode = gearCode
        self.batteryPercent = batteryPercent
        self.turnLeft = turnLeft
        self.turnRight = turnRight
        self.hazard = hazard
        self.beamOn = beamOn
        self.charging = charging
        self.voltageV = voltageV
        self.motorTempC = motorTempC
        self.odometerKm = odometerKm
        self.tripKm = tripKm
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A GPS fix collected alongside telemetry (W2).
public struct TelemetryGPSTrack: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public var t: Double
        public var latitude: Double
        public var longitude: Double

        public init(t: Double, latitude: Double, longitude: Double) {
            self.t = t
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public var points: [Point]

    public init(points: [Point] = []) {
        self.points = points
    }

    public var routePolyline: [Point] {
        points.sorted { $0.t < $1.t }
    }

    /// Interpolated position at recording time `t` (nil when no points).
    public func position(at time: Double) -> (latitude: Double, longitude: Double)? {
        let sorted = routePolyline
        guard let first = sorted.first else { return nil }
        if time <= first.t { return (first.latitude, first.longitude) }
        guard let last = sorted.last else { return nil }
        if time >= last.t { return (last.latitude, last.longitude) }
        for index in 1..<sorted.count {
            let a = sorted[index - 1], b = sorted[index]
            if time >= a.t && time <= b.t {
                let span = b.t - a.t
                // GPS gaps larger than 10 s hold the last known position instead
                // of fabricating a straight line across the missing segment.
                if span > 10 { return (a.latitude, a.longitude) }
                let f = span > 0 ? (time - a.t) / span : 0
                return (a.latitude + (b.latitude - a.latitude) * f,
                        a.longitude + (b.longitude - a.longitude) * f)
            }
        }
        return (last.latitude, last.longitude)
    }
}

/// Candidate register descriptor for the read-only telemetry probe.
///
/// The register map below is a **heuristic candidate table**: iOS cannot
/// guarantee which board/register each dashboard firmware exposes, so record /
/// live modes first *probe* every candidate with a plain read and then poll
/// only the registers that answered. No register is ever written in record or
/// live mode.
public struct TelemetryRegisterCandidate: Equatable, Sendable, Codable {
    public enum Field: String, Codable, Equatable, Sendable, CaseIterable {
        case speedKmh
        case gear
        case batteryPercent
        case turnLeft
        case turnRight
        case hazard
        case beamOn
        case charging
        case voltageV
        case motorTempC
        case odometerKm
        case tripKm
    }

    public enum Decode: String, Codable, Equatable, Sendable {
        case u8
        case u16le
        case i16le
        case u32le
        /// Single bit at `bitIndex` of byte 0.
        case bit
        /// Firmware NR_GEAR_ID (0=P/H,1=A,2=E,3=D,4=S,5=X1,6=X2).
        /// R is EXT198 reverse_state, not a gear id; host maps it separately.
        case gearCode

        /// Minimum payload length required to decode this type.
        public var requiredBytes: Int {
            switch self {
            case .u8, .bit, .gearCode: return 1
            case .u16le, .i16le: return 2
            case .u32le: return 4
            }
        }
    }

    public let field: Field
    public let board: String
    /// 0 = DIS board, 1 = TFT board (mirrors `NinebotFrame.boardDis/boardTft` semantics).
    public let boardAddress: UInt8
    public let register: UInt8
    public let length: Int
    public let decode: Decode
    public let scale: Double
    public let offset: Double
    public let bitIndex: Int?

    public init(field: Field,
                board: String,
                boardAddress: UInt8,
                register: UInt8,
                length: Int,
                decode: Decode,
                scale: Double = 1,
                offset: Double = 0,
                bitIndex: Int? = nil) {
        self.field = field
        self.board = board
        self.boardAddress = boardAddress
        self.register = register
        self.length = length
        self.decode = decode
        self.scale = scale
        self.offset = offset
        self.bitIndex = bitIndex
    }

    /// Probe response key: board + register + field (bit candidates share a register).
    public var key: String { "\(board)\(register):\(field.rawValue)" }

    /// Minimum response length this candidate needs to decode.
    public var requiredBytes: Int { decode.requiredBytes }
}

public enum TelemetryRegisterTable {
    /// Candidate registers probed in order. `boardAddress` matches
    /// `NinebotFrame.boardDis` (1) / `boardTft` (35); addresses are best-effort
    /// candidates — the probe result manifest is the source of truth per vehicle.
    public static let candidates: [TelemetryRegisterCandidate] = [
        // Evidence: NinebotDebug BFGRegister.charge — BMS module 0x10, register 0x02
        // returns battery percentage as u8 (values >100 are the no-meter
        // sentinel, e.g. 255, and decode to nil). This is the ONLY battery
        // candidate: the former DIS 0x37 fallback was an unverified heuristic
        // guess that answered 9 on a vehicle at 89% charge and, under
        // first-responder-wins, poisoned the health check, telemetry samples
        // and the composite-video overlay alike. Removed in build46.
        .init(field: .batteryPercent, board: "BMS", boardAddress: 0x10, register: 0x02, length: 1, decode: .u8, scale: 1),
        .init(field: .speedKmh, board: "DIS", boardAddress: 1, register: 0x35, length: 2, decode: .u16le, scale: 0.1),
        .init(field: .gear, board: "DIS", boardAddress: 1, register: 0x36, length: 1, decode: .gearCode),
        .init(field: .voltageV, board: "DIS", boardAddress: 1, register: 0x38, length: 2, decode: .u16le, scale: 0.01),
        .init(field: .motorTempC, board: "DIS", boardAddress: 1, register: 0x3A, length: 1, decode: .u8, offset: -40),
        .init(field: .odometerKm, board: "DIS", boardAddress: 1, register: 0x40, length: 4, decode: .u32le, scale: 0.1),
        .init(field: .tripKm, board: "DIS", boardAddress: 1, register: 0x42, length: 2, decode: .u16le, scale: 0.01),
        .init(field: .charging, board: "DIS", boardAddress: 1, register: 0x44, length: 1, decode: .bit, bitIndex: 0),
        .init(field: .turnLeft, board: "DIS", boardAddress: 1, register: 0x44, length: 1, decode: .bit, bitIndex: 1),
        .init(field: .turnRight, board: "DIS", boardAddress: 1, register: 0x44, length: 1, decode: .bit, bitIndex: 2),
        .init(field: .hazard, board: "DIS", boardAddress: 1, register: 0x44, length: 1, decode: .bit, bitIndex: 3),
        .init(field: .beamOn, board: "DIS", boardAddress: 1, register: 0x44, length: 1, decode: .bit, bitIndex: 4),
    ]

    public static func candidates(for field: TelemetryRegisterCandidate.Field) -> [TelemetryRegisterCandidate] {
        candidates.filter { $0.field == field }
    }
}

/// One verified register entry recorded in a recording's manifest.
public struct TelemetryRegisterManifestEntry: Codable, Equatable, Sendable {
    public let field: TelemetryRegisterCandidate.Field
    public let board: String
    public let register: UInt8
    public let length: Int
    public let rawHex: String

    public init(field: TelemetryRegisterCandidate.Field,
                board: String,
                register: UInt8,
                length: Int,
                rawHex: String) {
        self.field = field
        self.board = board
        self.register = register
        self.length = length
        self.rawHex = rawHex
    }
}

/// Result of a probe pass: which candidates answered, plus their raw payloads.
public struct TelemetryProbeResult: Equatable, Sendable, Codable {
    public let verified: [TelemetryRegisterManifestEntry]
    public let missing: [TelemetryRegisterCandidate.Field]
    public let probedAt: Date

    public init(verified: [TelemetryRegisterManifestEntry],
                missing: [TelemetryRegisterCandidate.Field],
                probedAt: Date = Date()) {
        self.verified = verified
        self.missing = missing
        self.probedAt = probedAt
    }

    public var verifiedFields: [TelemetryRegisterCandidate.Field] { verified.map(\.field) }
}

/// Pure probe filtering + sample decoding.
public enum TelemetryRegisterProbe {
    /// Filter candidate registers by which ones actually answered a read.
    public static func filter(candidates: [TelemetryRegisterCandidate] = TelemetryRegisterTable.candidates,
                              responses: [String: [UInt8]?],
                              probedAt: Date = Date()) -> TelemetryProbeResult {
        var verified: [TelemetryRegisterManifestEntry] = []
        var missing: [TelemetryRegisterCandidate.Field] = []
        var seenFields: Set<TelemetryRegisterCandidate.Field> = []
        for candidate in candidates {
            // A response shorter than the decode needs, or one that decodes
            // to no valid value (e.g. BFG charge sentinel 255, gear code out
            // of range), counts as missing, not verified.
            guard let raw = responses[candidate.key],
                  let bytes = raw,
                  bytes.count >= candidate.requiredBytes,
                  decode(candidate: candidate, bytes: bytes) != nil else {
                if !seenFields.contains(candidate.field) {
                    seenFields.insert(candidate.field)
                    missing.append(candidate.field)
                }
                continue
            }
            // A field with several candidates is verified by its first responder.
            if verified.contains(where: { $0.field == candidate.field }) { continue }
            verified.append(TelemetryRegisterManifestEntry(field: candidate.field,
                                                           board: candidate.board,
                                                           register: candidate.register,
                                                           length: candidate.length,
                                                           rawHex: Hex.encode(bytes)))
            seenFields.insert(candidate.field)
        }
        // A field listed as missing but later verified should not stay missing.
        let verifiedSet = Set(verified.map(\.field))
        missing.removeAll { verifiedSet.contains($0) }
        return TelemetryProbeResult(verified: verified, missing: missing, probedAt: probedAt)
    }

    /// Decode one candidate's raw bytes into the field value.
    public static func decode(candidate: TelemetryRegisterCandidate, bytes: [UInt8]) -> Double? {
        guard bytes.count >= candidate.requiredBytes else { return nil }
        switch candidate.decode {
        case .u8:
            // BFG charge >100 (255 on no-meter/swap models) is a sentinel,
            // not a percentage: treat as no reading instead of clamping.
            if candidate.field == .batteryPercent, bytes[0] > 100 { return nil }
            let raw = Double(bytes[0])
            return raw * candidate.scale + candidate.offset
        case .u16le:
            let raw = Double(UInt16(bytes[0]) | (UInt16(bytes[1]) << 8))
            return raw * candidate.scale + candidate.offset
        case .i16le:
            let raw = Int16(bitPattern: UInt16(bytes[0]) | (UInt16(bytes[1]) << 8))
            return Double(raw) * candidate.scale + candidate.offset
        case .u32le:
            let value = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            return Double(value) * candidate.scale + candidate.offset
        case .bit:
            let index = candidate.bitIndex ?? 0
            guard index >= 0, index < 8 else { return nil }
            return ((bytes[0] >> UInt8(index)) & 1) == 1 ? 1 : 0
        case .gearCode:
            let code = bytes[0]
            return (0...6).contains(code) ? Double(code) : nil
        }
    }

    public static func gearName(code: Double?) -> String? {
        guard let code = code else { return nil }
        switch Int(code.rounded()) {
        case 0: return "P"
        case 1: return "A"
        case 2: return "E"
        case 3: return "D"
        case 4: return "S"
        case 5: return "X1"
        case 6: return "X2"
        default: return nil
        }
    }

    /// Build a sample from verified manifest entries keyed by field.
    public static func sample(t: Double,
                              values: [TelemetryRegisterCandidate.Field: Double]) -> TelemetrySample {
        func isOn(_ field: TelemetryRegisterCandidate.Field) -> Bool? {
            guard let v = values[field] else { return nil }
            return v >= 0.5
        }
        let gearCode: Int? = values[.gear].flatMap { value in
            let rounded = Int(value.rounded())
            return (0...6).contains(rounded) ? rounded : nil
        }
        return TelemetrySample(t: t,
                               speedKmh: values[.speedKmh],
                               gear: gearName(code: values[.gear]),
                               gearCode: gearCode,
                               batteryPercent: values[.batteryPercent],
                               turnLeft: isOn(.turnLeft),
                               turnRight: isOn(.turnRight),
                               hazard: isOn(.hazard),
                               beamOn: isOn(.beamOn),
                               charging: isOn(.charging),
                               voltageV: values[.voltageV],
                               motorTempC: values[.motorTempC],
                               odometerKm: values[.odometerKm],
                               tripKm: values[.tripKm])
    }
}

/// One physical register read covering all candidates sharing
/// (boardAddress, register, length) — e.g. the five bit fields on DIS 0x44.
public struct TelemetryRegisterReadGroup: Equatable, Sendable {
    public let boardAddress: UInt8
    public let register: UInt8
    public let length: Int
    public var candidates: [TelemetryRegisterCandidate]

    public init(boardAddress: UInt8,
                register: UInt8,
                length: Int,
                candidates: [TelemetryRegisterCandidate]) {
        self.boardAddress = boardAddress
        self.register = register
        self.length = length
        self.candidates = candidates
    }
}

extension TelemetryRegisterProbe {
    /// Group candidates by physical read (boardAddress, register, length),
    /// preserving first-seen group and candidate order.
    public static func readGroups(_ candidates: [TelemetryRegisterCandidate] = TelemetryRegisterTable.candidates)
        -> [TelemetryRegisterReadGroup] {
        var groups: [TelemetryRegisterReadGroup] = []
        var indexByKey: [String: Int] = [:]
        for candidate in candidates {
            let key = "\(candidate.boardAddress):\(candidate.register):\(candidate.length)"
            if let index = indexByKey[key] {
                groups[index].candidates.append(candidate)
            } else {
                indexByKey[key] = groups.count
                groups.append(TelemetryRegisterReadGroup(boardAddress: candidate.boardAddress,
                                                         register: candidate.register,
                                                         length: candidate.length,
                                                         candidates: [candidate]))
            }
        }
        return groups
    }

    /// Decode every candidate of one group from a single read payload.
    public static func values(fromGroupBytes bytes: [UInt8],
                              group: TelemetryRegisterReadGroup)
        -> [TelemetryRegisterCandidate.Field: Double] {
        var values: [TelemetryRegisterCandidate.Field: Double] = [:]
        for candidate in group.candidates {
            if let value = decode(candidate: candidate, bytes: bytes) {
                values[candidate.field] = value
            }
        }
        return values
    }
}

/// Pure deadline scheduler for the telemetry poll loop.
/// Deadlines are `start + index * interval`; a stalled loop resyncs to the
/// next aligned deadline instead of bursting catch-up polls.
public struct TelemetryPollSchedule: Equatable, Sendable {
    public let start: Date
    public let interval: TimeInterval
    public private(set) var pollIndex: Int

    public init(start: Date, interval: TimeInterval, pollIndex: Int = 0) {
        self.start = start
        self.interval = max(0, interval)
        self.pollIndex = max(0, pollIndex)
    }

    /// Deadline for the current poll index.
    public var nextDeadline: Date {
        start.addingTimeInterval(Double(pollIndex) * interval)
    }

    /// If the loop is behind by more than one interval, resync pollIndex to
    /// ceil(elapsed / interval). Returns the (possibly resynced) poll index.
    @discardableResult
    public mutating func resync(now: Date) -> Int {
        guard interval > 0 else { return pollIndex }
        let elapsed = now.timeIntervalSince(start)
        if elapsed - Double(pollIndex) * interval > interval {
            pollIndex = max(0, Int(ceil(elapsed / interval)))
        }
        return pollIndex
    }

    /// Sleep duration until the next deadline, then advance to the following poll.
    public mutating func nextSleep(now: Date = Date()) -> TimeInterval {
        guard interval > 0 else { return 0 }
        let index = resync(now: now)
        let deadline = start.addingTimeInterval(Double(index) * interval)
        pollIndex = index + 1
        return max(0, deadline.timeIntervalSince(now))
    }
}

// MARK: - Recording + replay timeline

public struct TelemetryRecording: Codable, Identifiable, Equatable, Sendable {
    public static let schema = 1
    public static let maxSamples = 108_000

    public var schema: Int
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var vehicleSN: String?
    public var durationSeconds: Double
    public var sampleIntervalSeconds: Double
    public var manifest: [TelemetryRegisterManifestEntry]
    public var samples: [TelemetrySample]
    public var gpsTrack: TelemetryGPSTrack?
    /// True for the bundled synthetic sample so the UI can label it honestly.
    public var isSynthetic: Bool

    public init(id: UUID = UUID(),
                name: String,
                createdAt: Date = Date(),
                vehicleSN: String? = nil,
                durationSeconds: Double? = nil,
                sampleIntervalSeconds: Double = 0.2,
                manifest: [TelemetryRegisterManifestEntry] = [],
                samples: [TelemetrySample] = [],
                gpsTrack: TelemetryGPSTrack? = nil,
                isSynthetic: Bool = false) {
        self.schema = TelemetryRecording.schema
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.vehicleSN = vehicleSN
        self.sampleIntervalSeconds = sampleIntervalSeconds
        self.manifest = manifest
        self.samples = samples
        self.durationSeconds = durationSeconds ?? (samples.last?.t ?? 0)
        self.gpsTrack = gpsTrack
        self.isSynthetic = isSynthetic
    }

    public var verifiedFields: [TelemetryRegisterCandidate.Field] { manifest.map(\.field) }
    /// Samples ordered by timestamp for replay interpolation.
    public var sortedSamples: [TelemetrySample] { samples.sorted { $0.t < $1.t } }
    public var hasSpeed: Bool { verifiedFields.contains(.speedKmh) || samples.contains { $0.speedKmh != nil } }
    public var hasGPS: Bool { !(gpsTrack?.points.isEmpty ?? true) }

    public var isValidForReplay: Bool {
        schema == TelemetryRecording.schema && !samples.isEmpty
    }

    public func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decodeJSON(_ data: Data) throws -> TelemetryRecording {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let recording = try decoder.decode(TelemetryRecording.self, from: data)
        guard recording.schema == TelemetryRecording.schema else {
            throw NinebotError.validation("不支持的录制 schema: \(recording.schema)")
        }
        guard !recording.samples.isEmpty else {
            throw NinebotError.validation("录制文件不包含任何采样")
        }
        return recording
    }
}

/// Pure replay playback state: time cursor, speed multiplier (1x/2x/4x), loop.
public struct TelemetryReplayClock: Equatable, Sendable {
    public static let speedOptions: [Double] = [1, 2, 4]

    public let duration: Double
    public private(set) var time: Double
    public private(set) var speedMultiplier: Double
    public private(set) var isPlaying: Bool
    public var loop: Bool

    public init(duration: Double,
                time: Double = 0,
                speedMultiplier: Double = 1,
                isPlaying: Bool = false,
                loop: Bool = true) {
        self.duration = max(0, duration)
        self.time = Swift.min(Swift.max(0, time), Swift.max(0, duration))
        self.speedMultiplier = TelemetryReplayClock.speedOptions.contains(speedMultiplier) ? speedMultiplier : 1
        self.isPlaying = isPlaying
        self.loop = loop
    }

    public var progress: Double {
        duration > 0 ? Swift.min(1, Swift.max(0, time / duration)) : 0
    }

    public mutating func play() { isPlaying = true }
    public mutating func pause() { isPlaying = false }
    public mutating func togglePlay() { isPlaying.toggle() }

    public mutating func setSpeed(_ multiplier: Double) {
        speedMultiplier = TelemetryReplayClock.speedOptions.contains(multiplier) ? multiplier : 1
    }

    public mutating func cycleSpeed() {
        let options = TelemetryReplayClock.speedOptions
        let index = options.firstIndex(of: speedMultiplier) ?? 0
        speedMultiplier = options[(index + 1) % options.count]
    }

    public mutating func scrub(to newTime: Double) {
        time = Swift.min(Swift.max(0, newTime), duration)
    }

    /// Advance by wall-clock `dt`. Returns true while still playing; when the
    /// end is reached without loop, playback pauses at the end.
    @discardableResult
    public mutating func tick(dt: Double) -> Bool {
        guard duration > 0 else {
            isPlaying = false
            return false
        }
        guard isPlaying, dt.isFinite, dt > 0 else { return isPlaying }
        time += dt * speedMultiplier
        if time >= duration {
            if loop {
                time = time.truncatingRemainder(dividingBy: duration)
            } else {
                time = duration
                isPlaying = false
            }
        }
        return isPlaying
    }

    public var speedLabel: String {
        String(format: "%.0fx", speedMultiplier)
    }
}

/// Pure interpolation of a recording into simulator states.
public enum TelemetryReplayInterpolator {
    /// Interpolate the sample at recording time `t` (linear between samples).
    public static func sample(in recording: TelemetryRecording, at time: Double) -> TelemetrySample? {
        sample(sortedSamples: recording.sortedSamples,
               at: time,
               sampleIntervalSeconds: recording.sampleIntervalSeconds)
    }

    /// Interpolate over pre-sorted samples. Segments longer than
    /// `max(2.0, 5 * sampleIntervalSeconds)` hold sample `a` (step) instead of
    /// inventing linear motion across a recording gap.
    public static func sample(sortedSamples sorted: [TelemetrySample],
                              at time: Double,
                              sampleIntervalSeconds: Double = 0.2) -> TelemetrySample? {
        guard let first = sorted.first else { return nil }
        if time <= first.t { return first }
        guard let last = sorted.last else { return first }
        if time >= last.t { return last }
        // Binary search for the segment containing `time`.
        var lo = 0, hi = sorted.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if sorted[mid].t <= time { lo = mid } else { hi = mid }
        }
        let a = sorted[lo], b = sorted[hi]
        let span = b.t - a.t
        if span > max(2.0, 5 * sampleIntervalSeconds) {
            var held = a
            held.t = time
            return held
        }
        let f = span > 0 ? (time - a.t) / span : 0
        return TelemetrySample(
            t: time,
            speedKmh: lerp(a.speedKmh, b.speedKmh, f),
            gear: f < 0.5 ? a.gear : b.gear,
            gearCode: f < 0.5 ? a.gearCode : b.gearCode,
            batteryPercent: lerp(a.batteryPercent, b.batteryPercent, f),
            turnLeft: f < 0.5 ? (a.turnLeft ?? b.turnLeft) : (b.turnLeft ?? a.turnLeft),
            turnRight: f < 0.5 ? (a.turnRight ?? b.turnRight) : (b.turnRight ?? a.turnRight),
            hazard: f < 0.5 ? (a.hazard ?? b.hazard) : (b.hazard ?? a.hazard),
            beamOn: f < 0.5 ? (a.beamOn ?? b.beamOn) : (b.beamOn ?? a.beamOn),
            charging: f < 0.5 ? (a.charging ?? b.charging) : (b.charging ?? a.charging),
            voltageV: lerp(a.voltageV, b.voltageV, f),
            motorTempC: lerp(a.motorTempC, b.motorTempC, f),
            odometerKm: lerp(a.odometerKm, b.odometerKm, f),
            tripKm: lerp(a.tripKm, b.tripKm, f),
            latitude: lerp(a.latitude, b.latitude, f),
            longitude: lerp(a.longitude, b.longitude, f)
        )
    }

    private static func lerp(_ a: Double?, _ b: Double?, _ f: Double) -> Double? {
        switch (a, b) {
        case let (a?, b?): return a + (b - a) * f
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    /// Map a replayed sample onto the simulator state. Fields without recorded
    /// values keep the caller's base state so manual controls do not jump.
    public static func state(from sample: TelemetrySample,
                             base: ThemeSimulatorState = .cockpitDefault) -> ThemeSimulatorState {
        var state = base
        if let speed = sample.speedKmh { state.speedKmh = Swift.max(0, speed) }
        // Prefer the numeric firmware gear code; fall back to the string label
        // (legacy recordings: N -> A, R -> R, plus C/F labels).
        if let code = sample.gearCode, let gear = gear(forCode: code) {
            state.gear = gear
        } else if let gear = sample.gear, let parsed = parseGear(gear) {
            state.gear = parsed
        }
        if let battery = sample.batteryPercent { state.batteryPercent = Swift.min(100, Swift.max(0, battery)) }
        if let charging = sample.charging { state.charging = charging }
        if let turnLeft = sample.turnLeft { state.turnLeft = turnLeft }
        if let turnRight = sample.turnRight { state.turnRight = turnRight }
        if let hazard = sample.hazard { state.hazard = hazard }
        if let beamOn = sample.beamOn { state.beamOn = beamOn }
        if let odometer = sample.odometerKm { state.odoKm = odometer }
        if let trip = sample.tripKm { state.tripKm = trip }
        if let voltage = sample.voltageV { state.batVoltV = voltage }
        return state
    }

    /// Firmware NR_GEAR_ID -> simulator gear (0=P,1=A,2=E,3=D,4=S,5=X1,6=X2).
    public static func gear(forCode code: Int) -> ThemeSimulatorGear? {
        switch code {
        case 0: return .p
        case 1: return .a
        case 2: return .e
        case 3: return .d
        case 4: return .s
        case 5: return .x1
        case 6: return .x2
        default: return nil
        }
    }

    public static func parseGear(_ text: String) -> ThemeSimulatorGear? {
        switch text.uppercased() {
        case "P": return .p
        case "R": return .r
        case "H": return .h
        case "A": return .a
        case "E": return .e
        case "C": return .c
        case "D": return .d
        case "F": return .f
        case "S": return .s
        case "X1": return .x1
        case "X2": return .x2
        case "N": return .a
        default: return nil
        }
    }
}

// MARK: - Synthetic sample recording (bundled so replay works without a vehicle)

public enum SyntheticTelemetryRecording {
    public static let fileName = "sample_recording"

    public static func make(id: UUID = UUID(),
                            name: String = "合成示例 · 起步/巡航/转向/充电",
                            createdAt: Date = Date(timeIntervalSince1970: 1_766_000_000)) -> TelemetryRecording {
        // 24 seconds at 5 Hz: accel 0-8s (0->42), cruise 8-14s (42), turn L/R 14-18s,
        // charge 18-24s (speed 0, battery rising). GPS track follows the same timeline.
        let interval = 0.2
        let duration = 24.0
        var samples: [TelemetrySample] = []
        var gpsPoints: [TelemetryGPSTrack.Point] = []
        let total = Int(duration / interval)
        let baseLat = 22.5431, baseLon = 114.0579
        for i in 0...total {
            let t = Double(i) * interval
            var s = TelemetrySample(t: t)
            if t < 8 {
                let f = t / 8.0
                s.speedKmh = 42 * f
                s.gear = "D"
                s.batteryPercent = 86 - 0.4 * f
                s.charging = false
                s.turnLeft = false
                s.turnRight = false
                s.hazard = false
                s.beamOn = false
                s.voltageV = 48.2 + 0.128 * 86 - 0.02 * f
                s.motorTempC = 28 + 6 * f
                s.odometerKm = 23720 + 0.06 * f
                s.tripKm = 0.06 * f
            } else if t < 14 {
                let f = (t - 8) / 6.0
                s.speedKmh = 42
                s.gear = "D"
                s.batteryPercent = 85.6 - 0.3 * f
                s.charging = false
                s.beamOn = false
                s.voltageV = 48.0
                s.motorTempC = 34
                s.odometerKm = 23720.06 + 0.5 * f
                s.tripKm = 0.06 + 0.5 * f
            } else if t < 18 {
                let f = (t - 14) / 4.0
                s.speedKmh = 24
                s.gear = "X1"
                s.batteryPercent = 85.3 - 0.2 * f
                s.charging = false
                s.turnLeft = t >= 14 && t < 16
                s.turnRight = t >= 16 && t < 18
                s.hazard = false
                s.beamOn = true
                s.voltageV = 47.9
                s.motorTempC = 38 + 4 * f
                s.odometerKm = 23720.56 + 0.2 * f
                s.tripKm = 0.56 + 0.2 * f
            } else {
                let f = (t - 18) / 6.0
                s.speedKmh = 0
                s.gear = "P"
                s.batteryPercent = 85.1 + 2.4 * f
                s.charging = true
                s.turnLeft = false
                s.turnRight = false
                s.hazard = false
                s.beamOn = false
                s.voltageV = 48.8 + 0.5 * f
                s.motorTempC = 42 - 3 * f
                s.odometerKm = 23720.76
                s.tripKm = 0.76
            }
            // GPS: straight east during accel/cruise, slight turn on signal segment.
            let along = min(t, 18) * 0.000018
            let lateral = (t >= 14 && t < 18) ? 0.00003 * sin((t - 14) / 4.0 * .pi) : 0
            s.latitude = baseLat + lateral
            s.longitude = baseLon + along
            samples.append(s)
            gpsPoints.append(TelemetryGPSTrack.Point(t: t, latitude: baseLat + lateral, longitude: baseLon + along))
        }
        let manifest = TelemetryRegisterCandidate.Field.allCases.map { field in
            TelemetryRegisterManifestEntry(field: field,
                                           board: "SYNTH",
                                           register: 0,
                                           length: 0,
                                           rawHex: "synthetic")
        }
        return TelemetryRecording(id: id,
                                  name: name,
                                  createdAt: createdAt,
                                  vehicleSN: "SYNTHETIC00001",
                                  durationSeconds: duration,
                                  sampleIntervalSeconds: interval,
                                  manifest: manifest,
                                  samples: samples,
                                  gpsTrack: TelemetryGPSTrack(points: gpsPoints),
                                  isSynthetic: true)
    }
}
