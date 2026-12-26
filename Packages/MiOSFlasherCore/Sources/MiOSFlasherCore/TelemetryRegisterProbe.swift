import Foundation

// MARK: - Register probe sample + candidate table (read-only vehicle status)

/// One read-only register sample for the vehicle-status page.
public struct TelemetrySample: Codable, Equatable, Sendable {
    public var t: Double
    public var speedKmh: Double?
    public var gear: String?
    /// Raw firmware NR_GEAR_ID (0=P/H,1=A,2=E,3=D,4=S,5=X1,6=X2); nil when unknown.Optional for backward compatibilit…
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
                tripKm: Double? = nil) {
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
    }
}

/// Candidate register descriptor for the read-only telemetry probe.The register map below is a **heuristic candid…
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
        /// Firmware NR_GEAR_ID (0=P/H,1=A,2=E,3=D,4=S,5=X1,6=X2).R is EXT198 reverse_state, not a gear id; host maps it s…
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
    /// Candidate registers probed in order.
    public static let candidates: [TelemetryRegisterCandidate] = [
        // Evidence: NinebotDebug BFGRegister.charge — BMS module 0x10, register 0x02 returns battery percentage as u8 (v…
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

/// One verified register entry from a probe pass.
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
            // A response shorter than the decode needs, or one that decodes to no valid value (e.g.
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
            if verified.contains(where: { $0.field == candidate.field }) { continue }
            verified.append(TelemetryRegisterManifestEntry(field: candidate.field,
                                                           board: candidate.board,
                                                           register: candidate.register,
                                                           length: candidate.length,
                                                           rawHex: Hex.encode(bytes)))
            seenFields.insert(candidate.field)
        }
        let verifiedSet = Set(verified.map(\.field))
        missing.removeAll { verifiedSet.contains($0) }
        return TelemetryProbeResult(verified: verified, missing: missing, probedAt: probedAt)
    }

    /// Decode one candidate's raw bytes into the field value.
    public static func decode(candidate: TelemetryRegisterCandidate, bytes: [UInt8]) -> Double? {
        guard bytes.count >= candidate.requiredBytes else { return nil }
        switch candidate.decode {
        case .u8:
            // BFG charge >100 (255 on no-meter/swap models) is a sentinel,not a percentage: treat as no reading instead of c…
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

/// One physical register read covering all candidates sharing (boardAddress, register, length) — e.g.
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
    /// Group candidates by physical read (boardAddress, register, length),preserving first-seen group and candidate o…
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
