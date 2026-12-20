import XCTest
@testable import MiOSFlasherCore

final class MusicPlaybackClockTests: XCTestCase {
    func testPausedClockDoesNotAdvance() {
        var clock = MusicPlaybackClock(duration: 238, progress: 92, isPlaying: false)
        XCTAssertEqual(clock.tick(dt: 1.0), 92, accuracy: 0.001)
        XCTAssertEqual(clock.ratio, 92.0 / 238.0, accuracy: 0.0001)
        XCTAssertEqual(clock.timeLabel, "1:32")
    }

    func testPlayingClockAdvancesInRealTime() {
        var clock = MusicPlaybackClock(duration: 238, progress: 10, isPlaying: true)
        clock.tick(dt: 0.5)
        XCTAssertEqual(clock.progress, 10.5, accuracy: 0.001)
        for _ in 0..<20 { clock.tick(dt: 0.5) }
        XCTAssertEqual(clock.progress, 20.5, accuracy: 0.001)
        XCTAssertTrue(clock.isPlaying)
        // Invalid deltas are ignored.
        clock.tick(dt: 0)
        clock.tick(dt: -1)
        clock.tick(dt: .nan)
        XCTAssertEqual(clock.progress, 20.5, accuracy: 0.001)
    }

    func testReachesEndStopsOrLoops() {
        var stop = MusicPlaybackClock(duration: 100, progress: 99, isPlaying: true, loops: false)
        stop.tick(dt: 5)
        XCTAssertEqual(stop.progress, 100, accuracy: 0.001)
        XCTAssertFalse(stop.isPlaying, "non-loop stops at end")
        XCTAssertEqual(stop.ratio, 1, accuracy: 0.0001)

        var loop = MusicPlaybackClock(duration: 100, progress: 99, isPlaying: true, loops: true)
        loop.tick(dt: 5)
        XCTAssertEqual(loop.progress, 4, accuracy: 0.001)
        XCTAssertTrue(loop.isPlaying)
    }

    func testSeekPlayPauseAndClamp() {
        var clock = MusicPlaybackClock(duration: 200, progress: 50, isPlaying: false)
        clock.seek(to: 120)
        XCTAssertEqual(clock.progress, 120, accuracy: 0.001)
        clock.seek(to: 999)
        XCTAssertEqual(clock.progress, 200, accuracy: 0.001)
        clock.seek(to: -5)
        XCTAssertEqual(clock.progress, 0, accuracy: 0.001)
        clock.setPlaying(true)
        XCTAssertTrue(clock.isPlaying)
        clock.toggle()
        XCTAssertFalse(clock.isPlaying)
        XCTAssertEqual(clock.timeLabel, "0:00")
    }

    func testBridgeMusicTelemetryMatchesClockProgress() {
        var state = ThemeSimulatorState.cockpitDefault
        var clock = MusicPlaybackClock(duration: ThemeSimulatorBridge.musicDurationSeconds,
                                       progress: state.musicProgressSeconds,
                                       isPlaying: true)
        clock.tick(dt: 3.0)
        state.musicProgressSeconds = clock.progress
        state.musicPlaying = clock.isPlaying
        let telemetry = ThemeSimulatorBridge.telemetry(for: state)
        XCTAssertEqual(telemetry.musicProg, clock.progress, accuracy: 0.001)
        XCTAssertEqual(telemetry.musicDur, ThemeSimulatorBridge.musicDurationSeconds)
        XCTAssertEqual(telemetry.musicRatio, clock.ratio, accuracy: 0.0001)
        XCTAssertEqual(telemetry.musicPlay, 1)
    }
}
