import XCTest
@testable import MiOSFlasherCore

final class TourExportCheckpointTests: XCTestCase {
    private func checkpoint(total: Int = 1000, segment: Int = 300) -> TourExportCheckpoint {
        TourExportCheckpoint(themeTitle: "demo", themeFileName: "theme.ntm",
                             themeByteCount: 123, jobsFileName: "jobs.json",
                             fps: 60, includeCaptions: false, presetName: nil,
                             totalFrames: total, segmentFrames: segment,
                             usedNativePipeline: true)
    }

    func testSegmentProgression() {
        var cp = checkpoint()
        XCTAssertEqual(cp.completedFrames, 0)
        XCTAssertEqual(cp.nextSegmentRange(), 0..<300)
        cp.commit(.init(fileName: "s0.mp4", startFrame: 0, frameCount: 300, byteCount: 10))
        XCTAssertEqual(cp.completedFrames, 300)
        XCTAssertEqual(cp.nextSegmentRange(), 300..<600)
        XCTAssertFalse(cp.isComplete)
        XCTAssertFalse(cp.isCorrupt)
    }

    func testGapIsCorruptAndStopsAtGap() {
        var cp = checkpoint()
        cp.commit(.init(fileName: "s1.mp4", startFrame: 300, frameCount: 300, byteCount: 10))
        XCTAssertEqual(cp.completedFrames, 0)
        XCTAssertTrue(cp.isCorrupt)
    }

    func testComplete() {
        var cp = checkpoint(total: 500, segment: 300)
        cp.commit(.init(fileName: "s0.mp4", startFrame: 0, frameCount: 300, byteCount: 10))
        cp.commit(.init(fileName: "s1.mp4", startFrame: 300, frameCount: 200, byteCount: 10))
        XCTAssertTrue(cp.isComplete)
        XCTAssertNil(cp.nextSegmentRange())
        XCTAssertEqual(cp.committedBytes, 20)
    }

    func testCodableRoundTrip() throws {
        var cp = checkpoint()
        cp.commit(.init(fileName: "s0.mp4", startFrame: 0, frameCount: 300, byteCount: 10))
        let data = try JSONEncoder().encode(cp)
        XCTAssertEqual(try JSONDecoder().decode(TourExportCheckpoint.self, from: data), cp)
    }
}
