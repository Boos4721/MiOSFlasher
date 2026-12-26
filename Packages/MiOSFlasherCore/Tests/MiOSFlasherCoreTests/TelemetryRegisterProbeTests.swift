import XCTest
@testable import MiOSFlasherCore

final class TelemetryRegisterProbeTests: XCTestCase {
    func testRegisterTableCoversAllRequiredFields() {
        let fields = Set(TelemetryRegisterTable.candidates.map(\.field))
        XCTAssertEqual(fields, Set(TelemetryRegisterCandidate.Field.allCases))
        XCTAssertFalse(TelemetryRegisterTable.candidates.isEmpty)
        let keys = TelemetryRegisterTable.candidates.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testProbeFiltersVerifiedRegistersAndOnlyPollsThem() {
        let candidates = [
            TelemetryRegisterCandidate(field: .speedKmh, board: "DIS", boardAddress: 1, register: 0x35, length: 2, decode: .u16le, scale: 0.1),
            TelemetryRegisterCandidate(field: .gear, board: "DIS", boardAddress: 1, register: 0x36, length: 1, decode: .gearCode),
            TelemetryRegisterCandidate(field: .batteryPercent, board: "DIS", boardAddress: 1, register: 0x37, length: 1, decode: .u8),
        ]
        let result = TelemetryRegisterProbe.filter(candidates: candidates,
                                                   responses: ["DIS53:speedKmh": [0x2A, 0x01], "DIS54:gear": nil],
                                                   probedAt: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(result.verified.map(\.field), [.speedKmh])
        XCTAssertEqual(result.verified[0].rawHex, "2a01")
        XCTAssertEqual(result.verified[0].length, 2)
        XCTAssertEqual(Set(result.missing), [.gear, .batteryPercent])
        XCTAssertEqual(result.verifiedFields, [.speedKmh])
    }

    func testProbeMarksEmptyPayloadAsMissingAndSupportsMultipleCandidatesPerField() {
        let candidates = [
            TelemetryRegisterCandidate(field: .speedKmh, board: "DIS", boardAddress: 1, register: 0x10, length: 2, decode: .u16le),
            TelemetryRegisterCandidate(field: .speedKmh, board: "DIS", boardAddress: 1, register: 0x20, length: 2, decode: .u16le),
        ]
        let result = TelemetryRegisterProbe.filter(candidates: candidates,
                                                   responses: ["DIS16:speedKmh": [], "DIS32:speedKmh": [5, 0]])
        XCTAssertEqual(result.verified.map(\.register), [0x20], "first responding candidate wins")
        XCTAssertTrue(result.missing.isEmpty, "a verified field is not listed as missing")
    }

    func testDecodeCandidates() {
        let u8 = TelemetryRegisterCandidate(field: .batteryPercent, board: "DIS", boardAddress: 1, register: 1, length: 1, decode: .u8)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: u8, bytes: [86]) ?? -1, 86, accuracy: 0.001)
        XCTAssertNil(TelemetryRegisterProbe.decode(candidate: u8, bytes: []))

        let speed = TelemetryRegisterCandidate(field: .speedKmh, board: "DIS", boardAddress: 1, register: 1, length: 2, decode: .u16le, scale: 0.1)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: speed, bytes: [0xA4, 0x01]) ?? -1, 42.0, accuracy: 0.001)
        XCTAssertNil(TelemetryRegisterProbe.decode(candidate: speed, bytes: [0xA4]))

        let temp = TelemetryRegisterCandidate(field: .motorTempC, board: "DIS", boardAddress: 1, register: 1, length: 1, decode: .u8, offset: -40)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: temp, bytes: [70]) ?? 0, 30, accuracy: 0.001)
        let signed = TelemetryRegisterCandidate(field: .motorTempC, board: "DIS", boardAddress: 1, register: 1, length: 2, decode: .i16le, offset: -40)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: signed, bytes: [0xFE, 0xFF]) ?? 0, -42, accuracy: 0.001)

        let bit = TelemetryRegisterCandidate(field: .turnLeft, board: "DIS", boardAddress: 1, register: 1, length: 1, decode: .bit, bitIndex: 1)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: bit, bytes: [0b0000_0010]) ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: bit, bytes: [0b0000_0001]) ?? -1, 0, accuracy: 0.001)

        let gear = TelemetryRegisterCandidate(field: .gear, board: "DIS", boardAddress: 1, register: 1, length: 1, decode: .gearCode)
        XCTAssertEqual(TelemetryRegisterProbe.gearName(code: TelemetryRegisterProbe.decode(candidate: gear, bytes: [3])), "D")
        XCTAssertEqual(TelemetryRegisterProbe.gearName(code: TelemetryRegisterProbe.decode(candidate: gear, bytes: [2])), "E")
        XCTAssertEqual(TelemetryRegisterProbe.gearName(code: TelemetryRegisterProbe.decode(candidate: gear, bytes: [0])), "P")
        XCTAssertNil(TelemetryRegisterProbe.gearName(code: TelemetryRegisterProbe.decode(candidate: gear, bytes: [99])))

        let u32 = TelemetryRegisterCandidate(field: .odometerKm, board: "DIS", boardAddress: 1, register: 0x40, length: 4, decode: .u32le, scale: 0.1)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: u32, bytes: LE.u32(237_200)) ?? -1, 23_720.0, accuracy: 0.001)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: u32, bytes: LE.u32(700_000)) ?? -1, 70_000.0, accuracy: 0.001)
        XCTAssertNil(TelemetryRegisterProbe.decode(candidate: u32, bytes: [0x90, 0x9E, 0x03]))
    }

    func testGearDecodeFollowsFirmwareABI() {
        let gear = TelemetryRegisterCandidate(field: .gear, board: "DIS", boardAddress: 1, register: 0x36, length: 1, decode: .gearCode)
        let names = ["P", "A", "E", "D", "S", "X1", "X2"]
        for code in 0...6 {
            let decoded = TelemetryRegisterProbe.decode(candidate: gear, bytes: [UInt8(code)])
            XCTAssertEqual(decoded ?? -1, Double(code), accuracy: 0.001, "raw gear code \(code)")
            XCTAssertEqual(TelemetryRegisterProbe.gearName(code: decoded), names[code])
        }
        for invalid in [UInt8(7), 8, 99, 255] {
            XCTAssertNil(TelemetryRegisterProbe.decode(candidate: gear, bytes: [invalid]),
                         "invalid gear code \(invalid)")
        }
        XCTAssertNil(TelemetryRegisterProbe.decode(candidate: gear, bytes: []))
        XCTAssertNil(TelemetryRegisterProbe.gearName(code: nil))
        XCTAssertNil(TelemetryRegisterProbe.gearName(code: 7))
        XCTAssertNil(TelemetryRegisterProbe.gearName(code: -1))
    }

    func testProbeRejectsShortPayloads() {
        let candidates = [
            TelemetryRegisterCandidate(field: .speedKmh, board: "DIS", boardAddress: 1, register: 0x35, length: 2, decode: .u16le, scale: 0.1),
            TelemetryRegisterCandidate(field: .gear, board: "DIS", boardAddress: 1, register: 0x36, length: 1, decode: .gearCode),
            TelemetryRegisterCandidate(field: .odometerKm, board: "DIS", boardAddress: 1, register: 0x40, length: 4, decode: .u32le, scale: 0.1),
            TelemetryRegisterCandidate(field: .charging, board: "DIS", boardAddress: 1, register: 0x44, length: 1, decode: .bit, bitIndex: 0)
        ]
        let result = TelemetryRegisterProbe.filter(candidates: candidates,
                                                   responses: [
                                                       "DIS53:speedKmh": [0x2A],
                                                       "DIS54:gear": [3],
                                                       "DIS64:odometerKm": [0x01, 0x02, 0x03],
                                                       "DIS68:charging": []
                                                   ])
        XCTAssertEqual(result.verified.map(\.field), [.gear], "short or empty payloads are missing, not verified")
        XCTAssertEqual(Set(result.missing), [.speedKmh, .odometerKm, .charging])
        XCTAssertEqual(result.verified.first?.rawHex, "03")

        let fallback = [
            TelemetryRegisterCandidate(field: .speedKmh, board: "DIS", boardAddress: 1, register: 0x10, length: 2, decode: .u16le),
            TelemetryRegisterCandidate(field: .speedKmh, board: "DIS", boardAddress: 1, register: 0x20, length: 2, decode: .u16le)
        ]
        let fallbackResult = TelemetryRegisterProbe.filter(candidates: fallback,
                                                           responses: ["DIS16:speedKmh": [0x01], "DIS32:speedKmh": [0x2A, 0x01]])
        XCTAssertEqual(fallbackResult.verified.map(\.register), [0x20])
        XCTAssertTrue(fallbackResult.missing.isEmpty)
    }

    func testBMSIsTheOnlyBatteryCandidate() {
        // build46: the DIS 0x37 heuristic fallback answered 9 on a vehicle at 89% charge; battery now comes only from th…
        let battery = TelemetryRegisterTable.candidates(for: .batteryPercent)
        XCTAssertEqual(battery.count, 1)
        XCTAssertEqual(battery.first?.board, "BMS")
        XCTAssertEqual(battery.first?.boardAddress, 0x10)
        XCTAssertEqual(battery.first?.register, 0x02)
        XCTAssertEqual(battery.first?.length, 1)
        XCTAssertEqual(battery.first?.decode, .u8)
        XCTAssertEqual(TelemetryRegisterTable.candidates.first?.field, .batteryPercent)

        let verified = TelemetryRegisterProbe.filter(candidates: battery,
                                                     responses: ["BMS2:batteryPercent": [89]])
        XCTAssertEqual(verified.verified.count, 1)
        XCTAssertEqual(verified.verified.first?.board, "BMS")
        XCTAssertEqual(verified.verified.first?.rawHex, "59")
        XCTAssertTrue(verified.missing.isEmpty)

        let noAnswer = TelemetryRegisterProbe.filter(candidates: battery,
                                                     responses: ["BMS2:batteryPercent": nil])
        XCTAssertTrue(noAnswer.verified.isEmpty)
        XCTAssertEqual(noAnswer.missing, [.batteryPercent])

        let sentinel = TelemetryRegisterProbe.filter(candidates: battery,
                                                     responses: ["BMS2:batteryPercent": [255]])
        XCTAssertTrue(sentinel.verified.isEmpty)
        XCTAssertEqual(sentinel.missing, [.batteryPercent])
        XCTAssertNil(TelemetryRegisterProbe.decode(candidate: battery[0], bytes: [255]))
        XCTAssertNil(TelemetryRegisterProbe.decode(candidate: battery[0], bytes: [101]))
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: battery[0], bytes: [100]) ?? -1, 100, accuracy: 0.001)
        XCTAssertEqual(TelemetryRegisterProbe.decode(candidate: battery[0], bytes: [0]) ?? -1, 0, accuracy: 0.001)
    }

    func testGroupedReadsShareOnePayloadForFiveBitFields() {
        let groups = TelemetryRegisterProbe.readGroups(TelemetryRegisterTable.candidates)
        let shared = groups.first { $0.boardAddress == 1 && $0.register == 0x44 && $0.length == 1 }
        XCTAssertNotNil(shared)
        XCTAssertEqual(shared?.candidates.map(\.field),
                       [.charging, .turnLeft, .turnRight, .hazard, .beamOn])
        XCTAssertEqual(groups.filter { $0.boardAddress == 1 && $0.register == 0x44 }.count, 1,
                       "DIS 0x44 is read once per poll")
        let keys = groups.map { "\($0.boardAddress):\($0.register):\($0.length)" }
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(groups.first?.boardAddress, 0x10, "BMS battery group comes first")
        XCTAssertEqual(groups.first?.register, 0x02)

        let values = TelemetryRegisterProbe.values(fromGroupBytes: [0b0000_1011], group: shared!)
        XCTAssertEqual(values[.charging], 1)
        XCTAssertEqual(values[.turnLeft], 1)
        XCTAssertEqual(values[.turnRight], 0)
        XCTAssertEqual(values[.hazard], 1)
        XCTAssertEqual(values[.beamOn], 0)
        XCTAssertEqual(values.count, 5)

        XCTAssertTrue(TelemetryRegisterProbe.values(fromGroupBytes: [], group: shared!).isEmpty)
    }


    func testSampleBuildsOnlyFromProvidedValues() {
        let sample = TelemetryRegisterProbe.sample(t: 1.5, values: [
            .speedKmh: 42,
            .gear: 3,
            .charging: 1,
            .turnLeft: 0
        ])
        XCTAssertEqual(sample.t, 1.5, accuracy: 0.001)
        XCTAssertEqual(sample.speedKmh ?? -1, 42, accuracy: 0.001)
        XCTAssertEqual(sample.gear, "D")
        XCTAssertEqual(sample.gearCode, 3)
        XCTAssertEqual(sample.charging, true)
        XCTAssertEqual(sample.turnLeft, false)
        XCTAssertNil(sample.batteryPercent)
        XCTAssertNil(sample.beamOn)

        let invalidGear = TelemetryRegisterProbe.sample(t: 2, values: [.gear: 9])
        XCTAssertNil(invalidGear.gear)
        XCTAssertNil(invalidGear.gearCode)
        let fractional = TelemetryRegisterProbe.sample(t: 3, values: [.gear: 2.4])
        XCTAssertEqual(fractional.gearCode, 2)
        XCTAssertEqual(fractional.gear, "E")
    }
}
