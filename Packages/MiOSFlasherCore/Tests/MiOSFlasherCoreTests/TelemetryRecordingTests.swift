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
        XCTAssertEqual(TelemetryRegisterProbe.gearName(code: TelemetryRegisterProbe.decode(candidate: gear, bytes: [2])), "R")
        XCTAssertEqual(TelemetryRegisterProbe.gearName(code: TelemetryRegisterProbe.decode(candidate: gear, bytes: [0])), "P")
        XCTAssertNil(TelemetryRegisterProbe.gearName(code: TelemetryRegisterProbe.decode(candidate: gear, bytes: [99])))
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
        XCTAssertEqual(sample.charging, true)
        XCTAssertEqual(sample.turnLeft, false)
        XCTAssertNil(sample.batteryPercent)
        XCTAssertNil(sample.beamOn)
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
