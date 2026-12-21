import XCTest
@testable import MiOSFlasherCore

final class TelemetryRecordingTests: XCTestCase {
    func testRegisterTableCoversAllRequiredFields() {
        let fields = Set(TelemetryRegisterTable.candidates.map(\.field))
        XCTAssertEqual(fields, Set(TelemetryRegisterCandidate.Field.allCases))
        XCTAssertFalse(TelemetryRegisterTable.candidates.isEmpty)
        // Keys unique per board+register.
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
        // 420 -> 42.0 km/h little endian: A4 01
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

        // A short first candidate falls through to the next candidate for the field.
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
        // build46: the DIS 0x37 heuristic fallback answered 9 on a vehicle
        // at 89% charge; battery now comes only from the evidence-based
        // BMS/BFG register (NinebotDebug BFGRegister.charge).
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

        // No BMS answer -> battery is missing, never invented from DIS.
        let noAnswer = TelemetryRegisterProbe.filter(candidates: battery,
                                                     responses: ["BMS2:batteryPercent": nil])
        XCTAssertTrue(noAnswer.verified.isEmpty)
        XCTAssertEqual(noAnswer.missing, [.batteryPercent])

        // BFG sentinel 255 (no-meter/swap models) is not a percentage.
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
        // Group order preserves candidate order; each (board, register, length) appears once.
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

        // A short payload decodes nothing for the group.
        XCTAssertTrue(TelemetryRegisterProbe.values(fromGroupBytes: [], group: shared!).isEmpty)
    }

    func testPollScheduleDeadlineMathAndResync() {
        let start = Date(timeIntervalSince1970: 1_000)
        var schedule = TelemetryPollSchedule(start: start, interval: 0.2)
        // First deadline is start itself -> no sleep, advance to index 1.
        XCTAssertEqual(schedule.nextSleep(now: start), 0, accuracy: 0.0001)
        XCTAssertEqual(schedule.pollIndex, 1)
        // On time for index 1: sleep until start + 0.2.
        XCTAssertEqual(schedule.nextSleep(now: start.addingTimeInterval(0.05)), 0.15, accuracy: 0.0001)
        XCTAssertEqual(schedule.pollIndex, 2)
        // Index 2 deadline is start + 0.4.
        XCTAssertEqual(schedule.nextSleep(now: start.addingTimeInterval(0.2)), 0.2, accuracy: 0.0001)
        XCTAssertEqual(schedule.pollIndex, 3)

        // Behind by exactly one interval does not resync.
        var behind = TelemetryPollSchedule(start: start, interval: 0.2, pollIndex: 1)
        XCTAssertEqual(behind.nextSleep(now: start.addingTimeInterval(0.4)), 0, accuracy: 0.0001)
        XCTAssertEqual(behind.pollIndex, 2)
        // Behind by more than one interval resyncs to ceil(elapsed / interval).
        XCTAssertEqual(behind.nextSleep(now: start.addingTimeInterval(1.0)), 0, accuracy: 0.0001)
        XCTAssertEqual(behind.pollIndex, 6, "resynced to ceil(1.0 / 0.2) = 5 then advanced")
        XCTAssertEqual(behind.nextSleep(now: start.addingTimeInterval(1.05)), 0.15, accuracy: 0.0001)
        XCTAssertEqual(behind.pollIndex, 7)

        var resync = TelemetryPollSchedule(start: start, interval: 0.5, pollIndex: 2)
        XCTAssertEqual(resync.resync(now: start.addingTimeInterval(0.9)), 2, "within one interval")
        XCTAssertEqual(resync.resync(now: start.addingTimeInterval(2.1)), 5, "ceil(2.1 / 0.5) = 5")

        var zeroInterval = TelemetryPollSchedule(start: start, interval: 0)
        XCTAssertEqual(zeroInterval.nextSleep(now: start), 0)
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

    func testRecordingEncodeDecodeRoundTripAndValidation() throws {
        let recording = SyntheticTelemetryRecording.make()
        let data = try recording.encodeJSON()
        let decoded = try TelemetryRecording.decodeJSON(data)
        XCTAssertEqual(decoded.id, recording.id)
        XCTAssertEqual(decoded.name, recording.name)
        XCTAssertEqual(decoded.samples.count, recording.samples.count)
        XCTAssertEqual(decoded.durationSeconds, 24, accuracy: 0.001)
        XCTAssertEqual(decoded.sampleIntervalSeconds, 0.2, accuracy: 0.001)
        XCTAssertEqual(decoded.vehicleSN, "SYNTHETIC00001")
        XCTAssertEqual(decoded.manifest.count, TelemetryRegisterCandidate.Field.allCases.count)
        XCTAssertTrue(decoded.isSynthetic)
        XCTAssertTrue(decoded.isValidForReplay)
        XCTAssertTrue(decoded.hasGPS)
        XCTAssertEqual(decoded.gpsTrack?.points.count, recording.samples.count)

        // Schema rejection and empty-sample rejection.
        var wrongSchema = recording
        wrongSchema.schema = 99
        XCTAssertThrowsError(try TelemetryRecording.decodeJSON(wrongSchema.encodeJSON()))
        let empty = TelemetryRecording(name: "empty", samples: [])
        XCTAssertThrowsError(try TelemetryRecording.decodeJSON(empty.encodeJSON()))
        XCTAssertFalse(empty.isValidForReplay)
    }

    func testSyntheticRecordingHasExpectedSegments() throws {
        let recording = SyntheticTelemetryRecording.make()
        XCTAssertEqual(recording.samples.count, 121, "24s at 5 Hz inclusive")
        // Accel segment: starts at 0 and ramps to 42.
        XCTAssertEqual(recording.samples.first?.speedKmh ?? -1, 0, accuracy: 0.001)
        let at8 = TelemetryReplayInterpolator.sample(in: recording, at: 8.0)!
        XCTAssertEqual(at8.speedKmh ?? -1, 42, accuracy: 0.5)
        XCTAssertEqual(at8.gear, "D")
        // Turn segments
        let at15 = TelemetryReplayInterpolator.sample(in: recording, at: 15.0)!
        XCTAssertEqual(at15.turnLeft, true)
        XCTAssertEqual(at15.turnRight, false)
        let at17 = TelemetryReplayInterpolator.sample(in: recording, at: 17.0)!
        XCTAssertEqual(at17.turnRight, true)
        XCTAssertEqual(at17.beamOn, true)
        // Charge segment
        let at24 = TelemetryReplayInterpolator.sample(in: recording, at: 24.0)!
        XCTAssertEqual(at24.gear, "P")
        XCTAssertEqual(at24.charging, true)
        XCTAssertEqual(at24.speedKmh ?? -1, 0, accuracy: 0.001)
        XCTAssertGreaterThan(at24.batteryPercent ?? 0, 85.1)
    }

    func testReplayInterpolationBetweenSamples() {
        let recording = TelemetryRecording(name: "lin", samples: [
            TelemetrySample(t: 0, speedKmh: 0, gear: "D", batteryPercent: 80, charging: false),
            TelemetrySample(t: 2, speedKmh: 40, gear: "D", batteryPercent: 84, charging: true),
            TelemetrySample(t: 4, speedKmh: 20, gear: "X1", batteryPercent: 90, charging: true)
        ])
        let mid = TelemetryReplayInterpolator.sample(in: recording, at: 1.0)!
        XCTAssertEqual(mid.speedKmh ?? -1, 20, accuracy: 0.001)
        XCTAssertEqual(mid.batteryPercent ?? -1, 82, accuracy: 0.001)
        XCTAssertEqual(mid.charging, true, "discrete flags switch at segment midpoint")
        XCTAssertEqual(TelemetryReplayInterpolator.sample(in: recording, at: -5)?.speedKmh ?? -1, 0)
        XCTAssertEqual(TelemetryReplayInterpolator.sample(in: recording, at: 99)?.speedKmh ?? -1, 20)
        let late = TelemetryReplayInterpolator.sample(in: recording, at: 3.5)!
        XCTAssertEqual(late.gear, "X1")
        XCTAssertEqual(late.speedKmh ?? -1, 25, accuracy: 0.001)

        let state = TelemetryReplayInterpolator.state(from: mid, base: .cockpitDefault)
        XCTAssertEqual(state.speedKmh, 20, accuracy: 0.001)
        XCTAssertEqual(state.batteryPercent, 82, accuracy: 0.001)
        XCTAssertEqual(state.gear, .d)
        XCTAssertTrue(state.charging)
        let beforeMid = TelemetryReplayInterpolator.sample(in: recording, at: 0.9)!
        XCTAssertEqual(beforeMid.charging, false)
    }

    func testReplayStateKeepsBaseValuesForMissingFields() {
        let sample = TelemetrySample(t: 1, speedKmh: 30)
        var base = ThemeSimulatorState.cockpitDefault
        base.gear = .x1
        base.hazard = true
        base.batteryPercent = 62
        let state = TelemetryReplayInterpolator.state(from: sample, base: base)
        XCTAssertEqual(state.speedKmh, 30, accuracy: 0.001)
        XCTAssertEqual(state.gear, .x1)
        XCTAssertTrue(state.hazard)
        XCTAssertEqual(state.batteryPercent, 62, accuracy: 0.001)
    }

    func testReplayStateKeepsManualDefaultsForClockOdoTripVoltage() {
        // A sample without odo/trip/voltage/clock must leave the manual state's
        // defaults untouched (clock 15:07, odo 23720, trip 25.5, batVoltV nil).
        let manual = ThemeSimulatorState(speedKmh: 12, gear: .a, batteryPercent: 55)
        XCTAssertEqual(manual.clockHour, 15)
        XCTAssertEqual(manual.clockMinute, 7)
        XCTAssertEqual(manual.odoKm, 23_720, accuracy: 0.001)
        XCTAssertEqual(manual.tripKm, 25.5, accuracy: 0.001)
        XCTAssertNil(manual.batVoltV)

        let mapped = TelemetryReplayInterpolator.state(from: TelemetrySample(t: 1, speedKmh: 30), base: manual)
        XCTAssertEqual(mapped.speedKmh, 30, accuracy: 0.001)
        XCTAssertEqual(mapped.clockHour, 15, "clock stays manual unless the caller sets it")
        XCTAssertEqual(mapped.clockMinute, 7)
        XCTAssertEqual(mapped.odoKm, 23_720, accuracy: 0.001)
        XCTAssertEqual(mapped.tripKm, 25.5, accuracy: 0.001)
        XCTAssertNil(mapped.batVoltV)

        // Recorded values do map through, clock still untouched by the pure mapper.
        let full = TelemetrySample(t: 2, voltageV: 50.4, odometerKm: 24_000.5, tripKm: 30.25)
        let fullState = TelemetryReplayInterpolator.state(from: full, base: manual)
        XCTAssertEqual(fullState.odoKm, 24_000.5, accuracy: 0.001)
        XCTAssertEqual(fullState.tripKm, 30.25, accuracy: 0.001)
        XCTAssertEqual(fullState.batVoltV ?? -1, 50.4, accuracy: 0.001)
        XCTAssertEqual(fullState.clockHour, 15)
        XCTAssertEqual(fullState.clockMinute, 7)
    }

    func testReplayClockSpeedScrubLoopAndStopAtEnd() {
        var clock = TelemetryReplayClock(duration: 10)
        XCTAssertEqual(clock.progress, 0)
        clock.play()
        clock.tick(dt: 1)
        XCTAssertEqual(clock.time, 1, accuracy: 0.001)
        clock.setSpeed(2)
        XCTAssertEqual(clock.speedLabel, "2x")
        clock.tick(dt: 1)
        XCTAssertEqual(clock.time, 3, accuracy: 0.001)
        clock.cycleSpeed()
        XCTAssertEqual(clock.speedMultiplier, 4)
        clock.cycleSpeed()
        XCTAssertEqual(clock.speedMultiplier, 1, "cycles 1x -> 2x -> 4x -> 1x")
        clock.setSpeed(99)
        XCTAssertEqual(clock.speedMultiplier, 1, "unsupported speed falls back to 1x")
        clock.scrub(to: 9.5)
        XCTAssertEqual(clock.progress, 0.95, accuracy: 0.001)
        clock.setSpeed(2)
        clock.tick(dt: 1) // +2 -> 11.5 loops to 1.5
        XCTAssertEqual(clock.time, 1.5, accuracy: 0.001)
        XCTAssertTrue(clock.isPlaying)
        clock.loop = false
        clock.scrub(to: 9.5)
        clock.tick(dt: 1)
        XCTAssertEqual(clock.time, 10, accuracy: 0.001)
        XCTAssertFalse(clock.isPlaying, "non-loop pauses at end")
        clock.scrub(to: 50)
        XCTAssertEqual(clock.time, 10, accuracy: 0.001)

        // Zero / negative duration stops playback instead of spinning.
        var zero = TelemetryReplayClock(duration: 0, isPlaying: true)
        XCTAssertFalse(zero.tick(dt: 1))
        XCTAssertFalse(zero.isPlaying)
        var negative = TelemetryReplayClock(duration: -5, isPlaying: true)
        XCTAssertFalse(negative.tick(dt: 0.5))
        XCTAssertFalse(negative.isPlaying)
    }

    func testGapInterpolationHoldsSampleAForTelemetryAndGPS() {
        // sampleInterval 0.2 -> gap threshold max(2.0, 1.0) = 2.0 s.
        let recording = TelemetryRecording(name: "gap", sampleIntervalSeconds: 0.2, samples: [
            TelemetrySample(t: 0, speedKmh: 10, gear: "D", gearCode: 3, batteryPercent: 80, voltageV: 48, odometerKm: 100),
            TelemetrySample(t: 10, speedKmh: 100, gear: "X1", gearCode: 5, batteryPercent: 50, voltageV: 60, odometerKm: 120)
        ])
        let held = TelemetryReplayInterpolator.sample(in: recording, at: 5.0)!
        XCTAssertEqual(held.t, 5.0, accuracy: 0.001)
        XCTAssertEqual(held.speedKmh ?? -1, 10, accuracy: 0.001, "gap holds sample a, no fake linear motion")
        XCTAssertEqual(held.gear, "D")
        XCTAssertEqual(held.gearCode, 3)
        XCTAssertEqual(held.batteryPercent ?? -1, 80, accuracy: 0.001)
        XCTAssertEqual(held.voltageV ?? -1, 48, accuracy: 0.001)
        XCTAssertEqual(held.odometerKm ?? -1, 100, accuracy: 0.001)

        // Gap threshold scales with sample interval: 0.5 s -> max(2.0, 2.5) = 2.5 s.
        let scaled = TelemetryRecording(name: "scaled", sampleIntervalSeconds: 0.5, samples: [
            TelemetrySample(t: 0, speedKmh: 10),
            TelemetrySample(t: 2.6, speedKmh: 20)
        ])
        XCTAssertEqual(TelemetryReplayInterpolator.sample(in: scaled, at: 1.3)?.speedKmh ?? -1, 10, accuracy: 0.001)
        let shortGap = TelemetryRecording(name: "short", sampleIntervalSeconds: 0.5, samples: [
            TelemetrySample(t: 0, speedKmh: 10),
            TelemetrySample(t: 2.4, speedKmh: 20)
        ])
        XCTAssertEqual(TelemetryReplayInterpolator.sample(in: shortGap, at: 1.2)?.speedKmh ?? -1, 15, accuracy: 0.001)

        // GPS gap > 10 s holds the last position instead of interpolating.
        let track = TelemetryGPSTrack(points: [
            .init(t: 0, latitude: 1, longitude: 2),
            .init(t: 20, latitude: 11, longitude: 12)
        ])
        let gapPosition = track.position(at: 10)!
        XCTAssertEqual(gapPosition.latitude, 1, accuracy: 0.001)
        XCTAssertEqual(gapPosition.longitude, 2, accuracy: 0.001)
        let normalTrack = TelemetryGPSTrack(points: [
            .init(t: 0, latitude: 0, longitude: 0),
            .init(t: 10, latitude: 10, longitude: 20)
        ])
        let normal = normalTrack.position(at: 5)!
        XCTAssertEqual(normal.latitude, 5, accuracy: 0.001)
        XCTAssertEqual(normal.longitude, 10, accuracy: 0.001)
    }

    func testSortedSamplesAPIAcceptsUnsortedSamples() {
        let recording = TelemetryRecording(name: "unsorted", samples: [
            TelemetrySample(t: 2, speedKmh: 20),
            TelemetrySample(t: 0, speedKmh: 0),
            TelemetrySample(t: 1, speedKmh: 10)
        ])
        XCTAssertEqual(recording.sortedSamples.map(\.t), [0, 1, 2])
        let mid = TelemetryReplayInterpolator.sample(sortedSamples: recording.sortedSamples, at: 1.5)!
        XCTAssertEqual(mid.speedKmh ?? -1, 15, accuracy: 0.001)
        let viaRecording = TelemetryReplayInterpolator.sample(in: recording, at: 1.5)!
        XCTAssertEqual(viaRecording.speedKmh ?? -1, 15, accuracy: 0.001)
        XCTAssertNil(TelemetryReplayInterpolator.sample(sortedSamples: [], at: 1))
    }

    func testRoundTripGearCodesSamplesJSONReplayStateMapping() throws {
        let gearCandidate = TelemetryRegisterCandidate(field: .gear, board: "DIS", boardAddress: 1, register: 0x36, length: 1, decode: .gearCode)
        let odoCandidate = TelemetryRegisterTable.candidates(for: .odometerKm).first!
        let tripCandidate = TelemetryRegisterTable.candidates(for: .tripKm).first!
        let voltageCandidate = TelemetryRegisterTable.candidates(for: .voltageV).first!
        XCTAssertEqual(odoCandidate.decode, .u32le)

        let gearCodes = [2, 4, 3, 5]
        let expectedGears: [ThemeSimulatorGear] = [.e, .s, .d, .x1]
        var samples: [TelemetrySample] = []
        for (index, code) in gearCodes.enumerated() {
            let gearValue = TelemetryRegisterProbe.decode(candidate: gearCandidate, bytes: [UInt8(code)])!
            let odoValue = TelemetryRegisterProbe.decode(candidate: odoCandidate, bytes: LE.u32(237_200))!
            let tripValue = TelemetryRegisterProbe.decode(candidate: tripCandidate, bytes: LE.u16(2_550))!
            let voltageValue = TelemetryRegisterProbe.decode(candidate: voltageCandidate, bytes: LE.u16(4_820))!
            var values: [TelemetryRegisterCandidate.Field: Double] = [
                .gear: gearValue,
                .odometerKm: odoValue,
                .tripKm: tripValue,
                .voltageV: voltageValue
            ]
            values[.speedKmh] = Double(20 + index * 10)
            samples.append(TelemetryRegisterProbe.sample(t: Double(index), values: values))
        }
        XCTAssertEqual(samples.map(\.gearCode), gearCodes)
        XCTAssertEqual(samples.map(\.gear), ["E", "S", "D", "X1"])

        let recording = TelemetryRecording(name: "roundtrip", sampleIntervalSeconds: 1.0, samples: samples)
        let data = try recording.encodeJSON()
        let jsonText = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(jsonText.contains("\n"), "encodeJSON must not pretty-print")
        let decoded = try TelemetryRecording.decodeJSON(data)
        XCTAssertEqual(decoded.samples.map(\.gearCode), gearCodes)

        for (index, expected) in expectedGears.enumerated() {
            let sample = TelemetryReplayInterpolator.sample(sortedSamples: decoded.sortedSamples, at: Double(index))!
            let state = TelemetryReplayInterpolator.state(from: sample, base: .cockpitDefault)
            XCTAssertEqual(state.gear, expected, "gear code \(gearCodes[index])")
            XCTAssertEqual(state.odoKm, 23_720, accuracy: 0.001)
            XCTAssertEqual(state.tripKm, 25.5, accuracy: 0.001)
            XCTAssertEqual(state.batVoltV ?? -1, 48.2, accuracy: 0.001)
        }

        // Legacy string gear labels still parse (N -> A, R -> R, C/F included).
        XCTAssertEqual(TelemetryReplayInterpolator.parseGear("N"), .a)
        XCTAssertEqual(TelemetryReplayInterpolator.parseGear("R"), .r)
        XCTAssertEqual(TelemetryReplayInterpolator.parseGear("C"), .c)
        XCTAssertEqual(TelemetryReplayInterpolator.parseGear("F"), .f)
        // gearCode wins over a conflicting legacy string.
        let coded = TelemetryReplayInterpolator.state(from: TelemetrySample(t: 0, gear: "P", gearCode: 4))
        XCTAssertEqual(coded.gear, .s)
        let legacy = TelemetryReplayInterpolator.state(from: TelemetrySample(t: 0, gear: "C"))
        XCTAssertEqual(legacy.gear, .c)
    }

    func testDiscoveryScanPureDiffLogic() {
        XCTAssertEqual(TelemetryDiscoveryScan.boards.map(\.name), ["DIS", "BMS", "TFT"])
        XCTAssertEqual(TelemetryDiscoveryScan.boards.map(\.address), [1, 0x10, 35])
        XCTAssertEqual(TelemetryDiscoveryScan.registers.count, 256)
        XCTAssertEqual(TelemetryDiscoveryScan.registers.first, 0)
        XCTAssertEqual(TelemetryDiscoveryScan.registers.last, 255)
        XCTAssertEqual(TelemetryDiscoveryScan.readLength, 4)

        let baseline: [TelemetryDiscoveryScan.RegisterReading] = [
            .init(board: "DIS", boardAddress: 1, register: 0x35, rawHex: "2a01"),
            .init(board: "DIS", boardAddress: 1, register: 0x36, rawHex: "0300"),
            .init(board: "DIS", boardAddress: 1, register: 0x40, rawHex: nil),
            .init(board: "BMS", boardAddress: 0x10, register: 0x02, rawHex: "4c")
        ]
        let second: [TelemetryDiscoveryScan.RegisterReading] = [
            .init(board: "DIS", boardAddress: 1, register: 0x35, rawHex: "2A01"),
            .init(board: "DIS", boardAddress: 1, register: 0x36, rawHex: "0400"),
            .init(board: "DIS", boardAddress: 1, register: 0x37, rawHex: "0100"),
            .init(board: "DIS", boardAddress: 1, register: 0x40, rawHex: "0500"),
            .init(board: "BMS", boardAddress: 0x10, register: 0x02, rawHex: "4c"),
            .init(board: "DIS", boardAddress: 1, register: 0x41, rawHex: nil)
        ]
        let changed = TelemetryDiscoveryScan.changedRegisters(baseline: baseline, second: second)
        XCTAssertEqual(changed.map(\.register), [0x36, 0x37, 0x40])
        XCTAssertEqual(changed[0].beforeHex, "0300")
        XCTAssertEqual(changed[0].afterHex, "0400")
        XCTAssertEqual(changed[0].board, "DIS")
        XCTAssertNil(changed[1].beforeHex, "newly appearing register")
        XCTAssertEqual(changed[1].afterHex, "0100")
        XCTAssertNil(changed[2].beforeHex, "baseline read failed -> appeared")
        XCTAssertEqual(changed[2].afterHex, "0500")
        XCTAssertEqual(changed.count, 3, "unchanged and unreadable registers are not reported")

        // ScanResult overload delegates to readings.
        let resultChanged = TelemetryDiscoveryScan.changedRegisters(
            baseline: TelemetryDiscoveryScan.ScanResult(readings: baseline, skippedBoards: ["TFT"]),
            second: TelemetryDiscoveryScan.ScanResult(readings: second)
        )
        XCTAssertEqual(resultChanged, changed)
    }

    func testGPSTrackInterpolationAndPolyline() {
        let track = TelemetryGPSTrack(points: [
            .init(t: 2, latitude: 10, longitude: 20),
            .init(t: 0, latitude: 0, longitude: 0),
            .init(t: 4, latitude: 20, longitude: 40)
        ])
        XCTAssertEqual(track.routePolyline.map(\.t), [0, 2, 4])
        let mid = track.position(at: 3)!
        XCTAssertEqual(mid.latitude, 15, accuracy: 0.001)
        XCTAssertEqual(mid.longitude, 30, accuracy: 0.001)
        let before = track.position(at: -1)!
        XCTAssertEqual(before.latitude, 0, accuracy: 0.001)
        let after = track.position(at: 99)!
        XCTAssertEqual(after.latitude, 20, accuracy: 0.001)
        XCTAssertNil(TelemetryGPSTrack().position(at: 1))
    }
}
