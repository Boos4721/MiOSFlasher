import Foundation

/// Pure model for the read-only telemetry discovery scan: sweep candidate
/// boards/registers with plain reads and diff two passes to find registers
/// whose bytes change (e.g. after shifting gear or spinning a wheel).
/// The scan never writes any register.
public enum TelemetryDiscoveryScan {
    public struct Board: Equatable, Sendable {
        public let name: String
        public let address: UInt8

        public init(name: String, address: UInt8) {
            self.name = name
            self.address = address
        }
    }

    /// One register read result. `rawHex` is nil when the read failed/timed out.
    public struct RegisterReading: Codable, Equatable, Sendable {
        public let board: String
        public let boardAddress: UInt8
        public let register: UInt8
        public let rawHex: String?

        public init(board: String, boardAddress: UInt8, register: UInt8, rawHex: String?) {
            self.board = board
            self.boardAddress = boardAddress
            self.register = register
            self.rawHex = rawHex
        }
    }

    public struct ScanResult: Codable, Equatable, Sendable {
        public let readings: [RegisterReading]
        /// Boards whose remaining registers were skipped after consecutive timeouts.
        public let skippedBoards: [String]

        public init(readings: [RegisterReading], skippedBoards: [String] = []) {
            self.readings = readings
            self.skippedBoards = skippedBoards
        }
    }

    public struct ChangedRegister: Codable, Equatable, Sendable {
        public let board: String
        public let boardAddress: UInt8
        public let register: UInt8
        public let beforeHex: String?
        public let afterHex: String

        public init(board: String,
                    boardAddress: UInt8,
                    register: UInt8,
                    beforeHex: String?,
                    afterHex: String) {
            self.board = board
            self.boardAddress = boardAddress
            self.register = register
            self.beforeHex = beforeHex
            self.afterHex = afterHex
        }
    }

    public static let boards: [Board] = [
        Board(name: "DIS", address: 1),
        Board(name: "BMS", address: 0x10),
        Board(name: "TFT", address: 35)
    ]

    public static let registers: [UInt8] = (0...255).map { UInt8($0) }
    public static let readLength = 4
    public static let maxConsecutiveTimeoutsPerBoard = 48

    /// Entries present in `second` whose bytes differ from `baseline` or that
    /// appeared (baseline had no readable bytes). Unreadable second entries
    /// are ignored.
    public static func changedRegisters(baseline: [RegisterReading],
                                        second: [RegisterReading]) -> [ChangedRegister] {
        var baselineByAddress: [String: String] = [:]
        for reading in baseline {
            guard let hex = reading.rawHex, !hex.isEmpty else { continue }
            baselineByAddress["\(reading.boardAddress):\(reading.register)"] = hex.lowercased()
        }
        var seen: Set<String> = []
        var changed: [ChangedRegister] = []
        for reading in second {
            guard let after = reading.rawHex, !after.isEmpty else { continue }
            let key = "\(reading.boardAddress):\(reading.register)"
            guard seen.insert(key).inserted else { continue }
            let afterHex = after.lowercased()
            let beforeHex = baselineByAddress[key]
            guard beforeHex != afterHex else { continue }
            changed.append(ChangedRegister(board: reading.board,
                                           boardAddress: reading.boardAddress,
                                           register: reading.register,
                                           beforeHex: beforeHex,
                                           afterHex: afterHex))
        }
        return changed
    }

    public static func changedRegisters(baseline: ScanResult,
                                        second: ScanResult) -> [ChangedRegister] {
        changedRegisters(baseline: baseline.readings, second: second.readings)
    }
}
